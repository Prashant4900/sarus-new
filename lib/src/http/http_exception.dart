import 'dart:io' show HttpHeaders, HttpStatus;

import 'package:relic/relic.dart' hide Response;
import 'package:sarus/src/http/response.dart';

/// Base exception for HTTP error responses handled automatically by Sarus.
class HttpException implements Exception {
  /// Creates an [HttpException] with [statusCode], [message], optional
  /// [details], and optional response [headers].
  const new(
    this.statusCode,
    this.message, {
    this.details,
    this.headers = const {},
  });

  /// HTTP status code returned to the client.
  final int statusCode;

  /// Human-readable error message.
  final String message;

  /// Optional extra error details included in JSON responses.
  final Object? details;

  /// Optional HTTP headers included on the generated error response.
  final Map<String, Object> headers;

  /// Converts this exception into a JSON [Response].
  Response toResponse() {
    return Response.json(
      {'error': message, if (details != null) 'details': details},
      statusCode: statusCode,
      headers: Headers.fromMap({
        for (final entry in headers.entries)
          entry.key: [entry.value.toString()],
      }),
    );
  }

  @override
  String toString() => 'HttpException($statusCode): $message';
}

/// `400 Bad Request` HTTP exception.
class BadRequestException extends HttpException {
  /// Creates a [BadRequestException].
  const new([String message = 'Bad Request', Object? details])
    : super(HttpStatus.badRequest, message, details: details);
}

/// `401 Unauthorized` HTTP exception.
class UnauthorizedException extends HttpException {
  /// Creates an [UnauthorizedException].
  const new([String message = 'Unauthorized', Object? details])
    : super(HttpStatus.unauthorized, message, details: details);
}

/// `403 Forbidden` HTTP exception.
class ForbiddenException extends HttpException {
  /// Creates a [ForbiddenException].
  const new([String message = 'Forbidden', Object? details])
    : super(HttpStatus.forbidden, message, details: details);
}

/// `404 Not Found` HTTP exception.
class NotFoundException extends HttpException {
  /// Creates a [NotFoundException].
  const new([String message = 'Not Found', Object? details])
    : super(HttpStatus.notFound, message, details: details);
}

/// `405 Method Not Allowed` HTTP exception.
class MethodNotAllowedException extends HttpException {
  /// Creates a [MethodNotAllowedException], optionally specifying
  /// [allowedMethods] for the RFC 9110 `Allow` response header.
  const new([
    String message = 'Method Not Allowed',
    Object? details,
    List<String> allowedMethods = const [],
  ]) : _allowedMethods = allowedMethods,
       super(HttpStatus.methodNotAllowed, message, details: details);

  final List<String> _allowedMethods;

  @override
  Map<String, Object> get headers => _allowedMethods.isEmpty
      ? super.headers
      : {HttpHeaders.allowHeader: _allowedMethods.join(', ')};
}

/// `409 Conflict` HTTP exception.
class ConflictException extends HttpException {
  /// Creates a [ConflictException].
  const new([String message = 'Conflict', Object? details])
    : super(HttpStatus.conflict, message, details: details);
}

/// `413 Payload Too Large` HTTP exception.
class PayloadTooLargeException extends HttpException {
  /// Creates a [PayloadTooLargeException].
  const new([String message = 'Payload Too Large', Object? details])
    : super(HttpStatus.requestEntityTooLarge, message, details: details);
}

/// `422 Unprocessable Entity` HTTP exception.
class UnprocessableEntityException extends HttpException {
  /// Creates an [UnprocessableEntityException].
  const new([String message = 'Unprocessable Entity', Object? details])
    : super(HttpStatus.unprocessableEntity, message, details: details);
}

/// `429 Too Many Requests` HTTP exception.
class TooManyRequestsException extends HttpException {
  /// Creates a [TooManyRequestsException], optionally setting `Retry-After`
  /// via [retryAfter].
  const new([
    String message = 'Too Many Requests',
    Object? details,
    this.retryAfter,
  ]) : super(HttpStatus.tooManyRequests, message, details: details);

  /// Optional wait duration emitted in the `Retry-After` header (in seconds).
  final Duration? retryAfter;

  @override
  Map<String, Object> get headers {
    final retry = retryAfter;
    if (retry == null) {
      return super.headers;
    }
    final seconds = retry.isNegative
        ? 0
        : (retry.inMicroseconds / Duration.microsecondsPerSecond).ceil();
    return {HttpHeaders.retryAfterHeader: '$seconds'};
  }
}

/// `500 Internal Server Error` HTTP exception.
class InternalServerErrorException extends HttpException {
  /// Creates an [InternalServerErrorException].
  const new([String message = 'Internal Server Error', Object? details])
    : super(HttpStatus.internalServerError, message, details: details);
}

/// `503 Service Unavailable` HTTP exception.
class ServiceUnavailableException extends HttpException {
  /// Creates a [ServiceUnavailableException].
  const new([String message = 'Service Unavailable', Object? details])
    : super(HttpStatus.serviceUnavailable, message, details: details);
}
