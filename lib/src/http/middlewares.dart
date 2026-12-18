import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:clock/clock.dart';
import 'package:meta/meta.dart';
import 'package:sarus/src/config/cors_config.dart';
import 'package:sarus/src/http/http_exception.dart';
import 'package:sarus/src/http/middleware.dart';
import 'package:sarus/src/http/request.dart';
import 'package:sarus/src/http/response.dart';
import 'package:uuid/uuid.dart';

/// Middleware that applies [CorsConfig] headers to outgoing responses and
/// optionally answers `OPTIONS` preflight requests with `204 No Content`.
class CorsMiddleware extends SarusMiddleware {
  /// Creates a [CorsMiddleware] backed by [config].
  const new(this.config, {this.handlePreflight = true});

  /// CORS policy applied to responses.
  final CorsConfig config;

  /// Whether unmatched `OPTIONS` requests short-circuit with `204 No Content`.
  final bool handlePreflight;

  @override
  Future<Response> handle(Request request, NextHandler next) async {
    if (handlePreflight && request.method == 'OPTIONS') {
      return config.applyToResponse(request, const Response.empty());
    }
    final response = await next(request);
    return config.applyToResponse(request, response);
  }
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

/// Middleware that propagates or generates a request correlation ID header
/// (`X-Request-Id` by default), exposes it via `request.get<RequestId>()`, and
/// echoes it on the outgoing response.
class RequestIdMiddleware extends SarusMiddleware {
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

  static const Uuid _uuid = Uuid();

  @override
  Future<Response> handle(Request request, NextHandler next) async {
    final incoming = request.header(headerName)?.trim();
    final id =
        (incoming != null &&
            incoming.isNotEmpty &&
            incoming.length <= maxLength)
        ? incoming
        : (_generator ?? _uuid.v4)();

    request.set<RequestId>(RequestId(id));
    final response = await next(request);
    return response.copyWith(headers: {headerName: id});
  }
}

/// Middleware that attaches common HTTP security headers to responses without
/// overwriting headers explicitly set by downstream handlers.
class SecurityHeadersMiddleware extends SarusMiddleware {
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
  Future<Response> handle(Request request, NextHandler next) async {
    final response = await next(request);
    final defaults = <String, String>{
      'X-Content-Type-Options': ?contentTypeOptions,
      'X-Frame-Options': ?frameOptions,
      'Referrer-Policy': ?referrerPolicy,
      'X-XSS-Protection': ?xssProtection,
      if (hstsMaxAge != null)
        'Strict-Transport-Security':
            'max-age=${hstsMaxAge!.inSeconds}'
            '${hstsIncludeSubDomains ? '; includeSubDomains' : ''}',
      'Content-Security-Policy': ?contentSecurityPolicy,
      'Permissions-Policy': ?permissionsPolicy,
    };

    final existing = response.headersAll;
    final updates = <String, Object?>{};
    defaults.forEach((key, value) {
      if (!existing.containsKey(key)) {
        updates[key] = value;
      }
    });

    return updates.isEmpty ? response : response.copyWith(headers: updates);
  }
}

/// Middleware that enforces a maximum request body size in bytes, returning
/// `413 Payload Too Large` when exceeded.
class BodyLimitMiddleware extends SarusMiddleware {
  /// Creates a [BodyLimitMiddleware] capping request bodies at [maxBytes].
  new(this.maxBytes) {
    if (maxBytes < 0) {
      throw ArgumentError.value(maxBytes, 'maxBytes', 'Must be >= 0.');
    }
  }

  /// Maximum allowed body size in bytes.
  final int maxBytes;

  @override
  FutureOr<Response> handle(Request request, NextHandler next) {
    final contentLength = request.contentLength;
    if (contentLength > maxBytes) {
      throw PayloadTooLargeException(
        'Request body exceeds maximum size of $maxBytes bytes.',
      );
    }

    final currentLimit = request.maxBodyBytes;
    final effectiveLimit = currentLimit == null
        ? maxBytes
        : min(currentLimit, maxBytes);
    return next(request.copyWith(maxBodyBytes: effectiveLimit));
  }
}

/// Middleware that aborts downstream handling after [timeout], returning
/// `504 Gateway Timeout` (or custom [statusCode] such as `503`).
class TimeoutMiddleware extends SarusMiddleware {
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
  Future<Response> handle(Request request, NextHandler next) {
    return Future<Response>.sync(() => next(request)).timeout(
      timeout,
      onTimeout: () {
        final message = statusCode == HttpStatus.serviceUnavailable
            ? 'Service Unavailable'
            : 'Gateway Timeout';
        throw HttpException(statusCode, message);
      },
    );
  }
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
/// map and `package:clock` for deterministic testing.
class InMemoryRateLimitStore implements RateLimitStore {
  /// Creates an empty [InMemoryRateLimitStore].
  new();

  final Map<String, _RateLimitBucket> _buckets = {};
  DateTime? _nextCleanup;

  @override
  RateLimitDecision consume(
    String key, {
    required int maxRequests,
    required Duration window,
  }) {
    final now = clock.now();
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
class RateLimitMiddleware extends SarusMiddleware {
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
      request.connectionInfo?.remoteAddress.address ?? 'unknown';

  @override
  Future<Response> handle(Request request, NextHandler next) async {
    final key = keyExtractor(request);
    final decision = await store.consume(
      key,
      maxRequests: maxRequests,
      window: window,
    );
    if (!decision.allowed) {
      final retryAfter = decision.retryAfter;
      final normalizedRetryAfter = retryAfter == null
          ? null
          : Duration(
              seconds: retryAfter.isNegative
                  ? 0
                  : (retryAfter.inMicroseconds / Duration.microsecondsPerSecond)
                        .ceil(),
            );
      throw TooManyRequestsException(message, null, normalizedRetryAfter);
    }

    final resetEpochSeconds =
        (decision.resetAt.toUtc().millisecondsSinceEpoch / 1000).ceil();
    final response = await next(request);
    return response.copyWith(
      headers: {
        'X-RateLimit-Limit': '$maxRequests',
        'X-RateLimit-Remaining': '${decision.remaining}',
        'X-RateLimit-Reset': '$resetEpochSeconds',
      },
    );
  }
}
