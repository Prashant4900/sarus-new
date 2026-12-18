import 'dart:io';

import 'package:clock/clock.dart';
import 'package:stack_trace/stack_trace.dart';

/// Severity levels for [SarusLogger].
enum LogLevel {
  /// Fine-grained diagnostic output.
  debug('DEBUG'),

  /// Normal operational activity and request logs.
  info('INFO'),

  /// Client errors (4xx) or recoverable warnings.
  warn('WARN'),

  /// Server errors (5xx) and unhandled exceptions.
  error('ERROR');

  new(this.label);

  /// Uppercase label written to log lines.
  final String label;
}

/// Lightweight structured logger for Sarus applications and request activity.
class SarusLogger {
  /// Creates a [SarusLogger] filtering messages below [minLevel].
  const new({
    this.minLevel = LogLevel.info,
    this.includeTimestamp = true,
    this._stdoutSink,
    this._stderrSink,
  });

  /// Minimum severity level emitted by this logger.
  final LogLevel minLevel;

  /// Whether formatted log lines include a local timestamp prefix.
  final bool includeTimestamp;

  final StringSink? _stdoutSink;
  final StringSink? _stderrSink;

  /// Logs a message at [level], optionally including [error] and [stackTrace].
  void log(
    LogLevel level,
    String message, [
    Object? error,
    StackTrace? stackTrace,
  ]) {
    if (level.index < minLevel.index) {
      return;
    }

    final sink = level == LogLevel.error
        ? (_stderrSink ?? stderr)
        : (_stdoutSink ?? stdout);
    final prefix = includeTimestamp
        ? '[${_formatTimestamp(clock.now())}] [${level.label}]'
        : '[${level.label}]';

    sink.writeln('$prefix $message');
    if (error != null) {
      sink.writeln(error);
    }
    if (stackTrace != null) {
      sink.writeln(Trace.from(stackTrace).terse);
    }
  }

  /// Logs a [LogLevel.debug] message.
  void debug(String message) => log(LogLevel.debug, message);

  /// Logs a [LogLevel.info] message.
  void info(String message) => log(LogLevel.info, message);

  /// Logs a [LogLevel.warn] message.
  void warn(String message) => log(LogLevel.warn, message);

  /// Logs a [LogLevel.error] message with optional [error] and [stackTrace].
  void error(String message, [Object? error, StackTrace? stackTrace]) =>
      log(LogLevel.error, message, error, stackTrace);

  static String _formatTimestamp(DateTime dt) {
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    final ss = dt.second.toString().padLeft(2, '0');
    return '$y-$m-$d $hh:$mm:$ss';
  }
}
