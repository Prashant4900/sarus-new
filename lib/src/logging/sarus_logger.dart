import 'dart:convert';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:meta/meta.dart';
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

/// Immutable structured log entry passed to a [LogFormatter].
@immutable
final class LogRecord {
  /// Creates a [LogRecord].
  const new({
    required this.level,
    required this.message,
    required this.timestamp,
    this.error,
    this.stackTrace,
  });

  /// Severity level of the entry.
  final LogLevel level;

  /// Log message text.
  final String message;

  /// Timestamp captured when the entry was logged.
  final DateTime timestamp;

  /// Optional error object associated with this entry.
  final Object? error;

  /// Optional stack trace associated with this entry.
  final StackTrace? stackTrace;
}

/// Formats a [LogRecord] into a single string written to the logger sink.
typedef LogFormatter = String Function(LogRecord record);

/// Lightweight structured logger for Sarus applications and request activity.
class SarusLogger {
  /// Creates a [SarusLogger] filtering messages below [minLevel].
  ///
  /// Set [json] to `true` to emit single-line JSON objects (respecting
  /// [includeTimestamp] for the UTC ISO-8601 `timestamp` field), or supply
  /// `formatter` to override both plain-text and JSON formatting.
  const new({
    this.minLevel = LogLevel.info,
    this.includeTimestamp = true,
    this.json = false,
    this._formatter,
    this._stdoutSink,
    this._stderrSink,
  });

  /// Minimum severity level emitted by this logger.
  final LogLevel minLevel;

  /// Whether formatted log lines include a timestamp (`timestamp` in JSON
  /// mode).
  final bool includeTimestamp;

  /// Whether to emit single-line JSON log entries instead of plain text.
  final bool json;

  final LogFormatter? _formatter;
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

    final timestamp = clock.now();
    final sink = level == LogLevel.error
        ? (_stderrSink ?? stderr)
        : (_stdoutSink ?? stdout);
    final formatter = _formatter;
    if (formatter != null) {
      sink.writeln(
        formatter(
          LogRecord(
            level: level,
            message: message,
            timestamp: timestamp,
            error: error,
            stackTrace: stackTrace,
          ),
        ),
      );
      return;
    }

    if (json) {
      sink.writeln(
        jsonEncode({
          if (includeTimestamp)
            'timestamp': timestamp.toUtc().toIso8601String(),
          'level': level.label,
          'message': message,
          if (error != null) 'error': '$error',
          if (stackTrace != null)
            'stackTrace': '${Trace.from(stackTrace).terse}',
        }),
      );
      return;
    }

    final prefix = includeTimestamp
        ? '[${_formatTimestamp(timestamp)}] [${level.label}]'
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
