import 'dart:io';

import 'package:sarus/src/http/response.dart';

/// Base exception for HTTP error responses handled automatically by Sarus.
class HttpException implements Exception {
  /// Creates an [HttpException] with [statusCode], [message], and optional
  /// [details].
  const new(this.statusCode, this.message, {this.details});

  /// HTTP status code returned to the client.
  final int statusCode;

  /// Human-readable error message.
  final String message;

  /// Optional extra error details included in JSON responses.
  final Object? details;

  /// Converts this exception into a JSON [Response].
  Response toResponse() {
    return Response.json({
      'error': message,
      if (details != null) 'details': details,
    }, statusCode: statusCode);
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
  /// Creates a [MethodNotAllowedException].
  const new([String message = 'Method Not Allowed', Object? details])
    : super(HttpStatus.methodNotAllowed, message, details: details);
}

/// `409 Conflict` HTTP exception.
class ConflictException extends HttpException {
  /// Creates a [ConflictException].
  const new([String message = 'Conflict', Object? details])
    : super(HttpStatus.conflict, message, details: details);
}
