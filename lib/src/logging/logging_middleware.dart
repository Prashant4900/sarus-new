import 'dart:async';

import 'package:clock/clock.dart';
import 'package:sarus/src/http/http_exception.dart';
import 'package:sarus/src/http/middleware.dart';
import 'package:sarus/src/http/request.dart';
import 'package:sarus/src/http/response.dart';
import 'package:sarus/src/logging/sarus_logger.dart';

/// Middleware that logs HTTP request method, path, status code, and latency.
class LoggingMiddleware extends SarusMiddleware {
  /// Creates a [LoggingMiddleware] writing activity logs to [logger].
  const new({SarusLogger? logger}) : logger = logger ?? const SarusLogger();

  /// Logger used to record request activity.
  final SarusLogger logger;

  @override
  Future<Response> handle(Request request, NextHandler next) async {
    final stopwatch = clock.stopwatch()..start();
    final target = request.uri.hasQuery
        ? '${request.uri.path}?${request.uri.query}'
        : request.uri.path;

    try {
      final response = await next(request);
      stopwatch.stop();
      _logOutcome(
        request.method,
        target,
        response.statusCode,
        stopwatch.elapsedMilliseconds,
      );
      return response;
    } on HttpException catch (error) {
      stopwatch.stop();
      _logOutcome(
        request.method,
        target,
        error.statusCode,
        stopwatch.elapsedMilliseconds,
      );
      rethrow;
    } on Object {
      stopwatch.stop();
      _logOutcome(request.method, target, 500, stopwatch.elapsedMilliseconds);
      rethrow;
    }
  }

  void _logOutcome(String method, String target, int statusCode, int ms) {
    final level = switch (statusCode) {
      >= 500 => LogLevel.error,
      >= 400 => LogLevel.warn,
      _ => LogLevel.info,
    };
    logger.log(level, '$method $target -> $statusCode (${ms}ms)');
  }
}
