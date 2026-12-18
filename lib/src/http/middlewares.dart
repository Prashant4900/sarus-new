import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:sarus/src/config/cors_config.dart';
import 'package:sarus/src/http/http_exception.dart';
import 'package:sarus/src/http/middleware.dart';
import 'package:sarus/src/http/request.dart';
import 'package:sarus/src/http/response.dart';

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

  static final Random _random = Random.secure();

  @override
  Future<Response> handle(Request request, NextHandler next) async {
    final incoming = request.header(headerName)?.trim();
    final id =
        (incoming != null &&
            incoming.isNotEmpty &&
            incoming.length <= maxLength)
        ? incoming
        : (_generator ?? _generateId)();

    request.set<RequestId>(RequestId(id));
    final response = await next(request);
    return response.copyWith(headers: {headerName: id});
  }

  static String _generateId() {
    final buffer = StringBuffer();
    for (var i = 0; i < 16; i++) {
      buffer.write(_random.nextInt(256).toRadixString(16).padLeft(2, '0'));
    }
    return buffer.toString();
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

    final updates = <String, Object?>{};
    defaults.forEach((key, value) {
      if (!response.headers.containsKey(key)) {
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
    final contentLength = request.raw.contentLength;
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
