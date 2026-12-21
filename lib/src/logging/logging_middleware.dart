import 'dart:async';

import 'package:clock/clock.dart';
import 'package:relic/relic.dart';
import 'package:sarus/src/http/http_exception.dart';
import 'package:sarus/src/http/middleware.dart';
import 'package:sarus/src/logging/sarus_logger.dart';

/// Logs request method, path, response status or upgrade result, and latency.
class LoggingMiddleware extends SarusMiddleware {
  /// Creates a [LoggingMiddleware] writing activity logs to [logger].
  const new({SarusLogger? logger}) : logger = logger ?? const SarusLogger();

  /// Logger used to record request activity.
  final SarusLogger logger;

  @override
  Future<Result> handle(Request request, NextHandler next) async {
    final stopwatch = clock.stopwatch()..start();
    final target = request.url.hasQuery
        ? '${request.url.path}?${request.url.query}'
        : request.url.path;

    try {
      final response = await next(request);
      stopwatch.stop();
      if (response is Response) {
        _logOutcome(
          request.method.value,
          target,
          response.statusCode,
          stopwatch.elapsedMilliseconds,
        );
      } else {
        // The native server validates upgrades and owns the raw response.
        // Middleware only knows which result the application returned.
        final outcome = response is WebSocketUpgrade
            ? 'websocket upgrade'
            : 'hijack';
        logger.info(
          '${request.method.value} $target -> $outcome '
          '(${stopwatch.elapsedMilliseconds}ms)',
        );
      }
      return response;
    } on HttpException catch (error) {
      stopwatch.stop();
      _logOutcome(
        request.method.value,
        target,
        error.statusCode,
        stopwatch.elapsedMilliseconds,
      );
      rethrow;
    } on Object catch (error) {
      final status = switch (error) {
        HeaderException() => 400,
        FormException(:final statusCode) => statusCode,
        MaxBodySizeExceeded() => 413,
        _ => 500,
      };
      stopwatch.stop();
      _logOutcome(
        request.method.value,
        target,
        status,
        stopwatch.elapsedMilliseconds,
      );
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
