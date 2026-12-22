import 'dart:async';
import 'dart:io' show HttpStatus;

import 'package:relic/relic.dart';
import 'package:sarus/src/exceptions/http_exception.dart';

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
