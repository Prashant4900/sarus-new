import 'dart:async';
import 'dart:convert';
import 'dart:io' show HttpStatus;
import 'dart:math';

import 'package:meta/meta.dart';
import 'package:relic/relic.dart';
import 'package:sarus/src/config/cors_config.dart';
import 'package:sarus/src/exceptions/http_exception.dart';

/// Middleware that applies [CorsConfig] headers to outgoing responses and
/// optionally answers `OPTIONS` preflight requests with `204 No Content`.
class CorsMiddleware extends MiddlewareObject {
  /// Creates a [CorsMiddleware] backed by [config].
  const new(this.config, {this.handlePreflight = true});

  /// CORS policy applied to responses.
  final CorsConfig config;

  /// Whether `OPTIONS` requests short-circuit before the downstream handler.
  final bool handlePreflight;

  @override
  Handler call(Handler next) => (request) async {
    if (handlePreflight && request.method == Method.options) {
      return config.applyToResponse(request, Response.noContent());
    }
    final response = await next(request);
    return response is Response
        ? config.applyToResponse(request, response)
        : response;
  };
}

/// Typed request-scoped correlation identifier stored by [RequestIdMiddleware].
@immutable
final class RequestId {
  /// Creates a [RequestId] wrapping [value].
  const new(this.value);

  /// Correlation ID string.
  final String value;

  @override
  String toString() => value;
}

/// Request-scoped correlation identifier.
final requestId = ContextProperty<RequestId>();

/// Middleware that propagates or generates a request correlation ID header
/// (`X-Request-Id` by default), exposes it via `requestId.get(request)`, and
/// echoes it on the outgoing response. Generated IDs are opaque URL-safe
/// strings containing 128 bits of randomness.
class RequestIdMiddleware extends MiddlewareObject {
  /// Creates a [RequestIdMiddleware].
  const new({
    this.headerName = 'X-Request-Id',
    this.maxLength = 128,
    this._generator,
  });

  /// Header name read from requests and written to responses.
  final String headerName;

  /// Maximum accepted length for client-supplied request IDs.
  final int maxLength;

  final String Function()? _generator;

  static final _random = Random.secure();

  static String _generateId() => base64Url
      .encode(List<int>.generate(16, (_) => _random.nextInt(256)))
      .replaceAll('=', '');

  @override
  Handler call(Handler next) => (request) async {
    final incoming = request.headers[headerName]?.firstOrNull?.trim();
    final id =
        (incoming != null &&
            incoming.isNotEmpty &&
            incoming.length <= maxLength)
        ? incoming
        : (_generator ?? _generateId)();

    requestId[request] = RequestId(id);
    final response = await next(request);
    return response is Response
        ? response.copyWith(
            headers: response.headers.transform(
              (headers) => headers[headerName] = [id],
            ),
          )
        : response;
  };
}

/// Middleware that attaches common HTTP security headers to responses without
/// overwriting headers explicitly set by downstream handlers.
class SecurityHeadersMiddleware extends MiddlewareObject {
  /// Creates a [SecurityHeadersMiddleware] with OWASP-friendly defaults.
  const new({
    this.contentTypeOptions = 'nosniff',
    this.frameOptions = 'DENY',
    this.referrerPolicy = 'strict-origin-when-cross-origin',
    this.xssProtection = '0',
    this.hstsMaxAge,
    this.hstsIncludeSubDomains = true,
    this.contentSecurityPolicy,
    this.permissionsPolicy,
  });

  /// `X-Content-Type-Options` header value (`null` omits it).
  final String? contentTypeOptions;

  /// `X-Frame-Options` header value (`null` omits it).
  final String? frameOptions;

  /// `Referrer-Policy` header value (`null` omits it).
  final String? referrerPolicy;

  /// `X-XSS-Protection` header value (`null` omits it; defaults to `'0'`).
  final String? xssProtection;

  /// Optional `Strict-Transport-Security` max-age duration.
  final Duration? hstsMaxAge;

  /// Whether HSTS includes `; includeSubDomains`.
  final bool hstsIncludeSubDomains;

  /// Optional `Content-Security-Policy` header value.
  final String? contentSecurityPolicy;

  /// Optional `Permissions-Policy` header value.
  final String? permissionsPolicy;

  @override
  Handler call(Handler next) => createMiddleware(onResponse: _apply)(next);

  Response _apply(Response response) {
    final defaults = <String, String>{
      'X-Content-Type-Options': ?contentTypeOptions,
      'X-Frame-Options': ?frameOptions,
      'Referrer-Policy': ?referrerPolicy,
      'X-XSS-Protection': ?xssProtection,
      if (hstsMaxAge != null)
        'Strict-Transport-Security': Headers.strictTransportSecurity
            .encode(
              StrictTransportSecurityHeader(
                maxAge: hstsMaxAge!.inSeconds,
                includeSubDomains: hstsIncludeSubDomains,
              ),
            )
            .single,
      'Content-Security-Policy': ?contentSecurityPolicy,
      'Permissions-Policy': ?permissionsPolicy,
    };

    final existing = response.headers;
    final updates = <String, String>{};
    defaults.forEach((key, value) {
      if (existing[key] == null) {
        updates[key] = value;
      }
    });

    return updates.isEmpty
        ? response
        : response.copyWith(
            headers: response.headers.transform((headers) {
              updates.forEach((key, value) => headers[key] = [value]);
            }),
          );
  }
}

/// Middleware that returns `504 Gateway Timeout` (or a custom [statusCode])
/// when downstream handling exceeds [timeout]. The underlying handler may
/// continue running after the deadline.
class TimeoutMiddleware extends MiddlewareObject {
  /// Creates a [TimeoutMiddleware] with [timeout] and optional [statusCode].
  new(this.timeout, {this.statusCode = HttpStatus.gatewayTimeout}) {
    if (timeout.isNegative) {
      throw ArgumentError.value(timeout, 'timeout', 'Must be non-negative.');
    }
  }

  /// Maximum time allowed for downstream processing.
  final Duration timeout;

  /// HTTP status code thrown on timeout (defaults to `504`).
  final int statusCode;

  @override
  Handler call(Handler next) =>
      (request) => Future<Result>.sync(() => next(request)).timeout(
        timeout,
        onTimeout: () {
          final message = statusCode == HttpStatus.serviceUnavailable
              ? 'Service Unavailable'
              : 'Gateway Timeout';
          throw HttpException(statusCode, message);
        },
      );
}

/// Outcome returned by a [RateLimitStore] for a single rate-limit check.
@immutable
final class RateLimitDecision {
  /// Creates a [RateLimitDecision].
  const new({
    required this.allowed,
    required this.remaining,
    required this.resetAt,
    this.retryAfter,
  });

  /// Whether the request is permitted under the current quota.
  final bool allowed;

  /// Remaining requests allowed in the current window.
  final int remaining;

  /// Timestamp when the current rate-limit window resets.
  final DateTime resetAt;

  /// Duration to wait before retrying when [allowed] is `false`.
  final Duration? retryAfter;
}

/// Storage backend interface for [RateLimitMiddleware].
///
/// Implement this interface to share rate-limit state across multiple server
/// instances (for example, using Redis or a database).
abstract class RateLimitStore {
  /// Records one request for [key] and returns whether it fits within
  /// [maxRequests] per [window].
  FutureOr<RateLimitDecision> consume(
    String key, {
    required int maxRequests,
    required Duration window,
  });
}

final class _RateLimitBucket {
  new({required this.count, required this.resetAt});

  int count;
  DateTime resetAt;
}

/// Default single-process fixed-window [RateLimitStore] backed by an in-memory
/// map.
class InMemoryRateLimitStore implements RateLimitStore {
  /// Creates an empty [InMemoryRateLimitStore]. Supply `now` to control time
  /// in tests.
  new({this._now = DateTime.now});

  final DateTime Function() _now;
  final Map<String, _RateLimitBucket> _buckets = {};
  DateTime? _nextCleanup;

  @override
  RateLimitDecision consume(
    String key, {
    required int maxRequests,
    required Duration window,
  }) {
    final now = _now();
    final nextCleanup = _nextCleanup;
    if (nextCleanup == null || !now.isBefore(nextCleanup)) {
      _buckets.removeWhere((_, bucket) => !now.isBefore(bucket.resetAt));
      _nextCleanup = now.add(window);
    }

    final existing = _buckets[key];
    if (existing == null || !now.isBefore(existing.resetAt)) {
      final resetAt = now.add(window);
      _buckets[key] = _RateLimitBucket(count: 1, resetAt: resetAt);
      return RateLimitDecision(
        allowed: true,
        remaining: max(0, maxRequests - 1),
        resetAt: resetAt,
      );
    }

    if (existing.count < maxRequests) {
      existing.count++;
      return RateLimitDecision(
        allowed: true,
        remaining: maxRequests - existing.count,
        resetAt: existing.resetAt,
      );
    }

    final retryAfter = existing.resetAt.difference(now);
    return RateLimitDecision(
      allowed: false,
      remaining: 0,
      resetAt: existing.resetAt,
      retryAfter: retryAfter.isNegative ? Duration.zero : retryAfter,
    );
  }
}

/// Middleware that limits requests per key within a [window], emitting
/// `X-RateLimit-*` headers on allowed responses and throwing
/// [TooManyRequestsException] (`429`) with `Retry-After` when exceeded.
class RateLimitMiddleware extends MiddlewareObject {
  /// Creates a [RateLimitMiddleware] allowing up to [maxRequests] per
  /// [window] for each key extracted by [keyExtractor].
  new({
    required this.maxRequests,
    required this.window,
    String Function(Request request)? keyExtractor,
    RateLimitStore? store,
    this.message = 'Too Many Requests',
  }) : keyExtractor = keyExtractor ?? _defaultKeyExtractor,
       store = store ?? InMemoryRateLimitStore() {
    if (maxRequests <= 0) {
      throw ArgumentError.value(maxRequests, 'maxRequests', 'Must be > 0.');
    }
    if (window <= Duration.zero) {
      throw ArgumentError.value(window, 'window', 'Must be > Duration.zero.');
    }
  }

  /// Maximum requests allowed per [window] for a single key.
  final int maxRequests;

  /// Length of the rate-limit window.
  final Duration window;

  /// Extracts the bucket key for an incoming [Request] (defaults to client IP
  /// address or `'unknown'`).
  final String Function(Request request) keyExtractor;

  /// Store tracking request counts across calls (defaults to
  /// [InMemoryRateLimitStore]).
  final RateLimitStore store;

  /// Error message returned in `429 Too Many Requests` responses.
  final String message;

  static String _defaultKeyExtractor(Request request) =>
      identical(request.connectionInfo, ConnectionInfo.empty)
      ? 'unknown'
      : request.connectionInfo.remote.address.toString();

  @override
  Handler call(Handler next) => (request) async {
    final key = keyExtractor(request);
    final decision = await store.consume(
      key,
      maxRequests: maxRequests,
      window: window,
    );
    if (!decision.allowed) {
      throw TooManyRequestsException(message, null, decision.retryAfter);
    }

    final resetEpochSeconds =
        (decision.resetAt.toUtc().millisecondsSinceEpoch / 1000).ceil();
    final response = await next(request);
    if (response is! Response) return response;
    return response.copyWith(
      headers: response.headers.transform((headers) {
        headers['X-RateLimit-Limit'] = ['$maxRequests'];
        headers['X-RateLimit-Remaining'] = ['${decision.remaining}'];
        headers['X-RateLimit-Reset'] = ['$resetEpochSeconds'];
      }),
    );
  };
}
