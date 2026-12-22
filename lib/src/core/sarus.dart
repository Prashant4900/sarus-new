import 'dart:async';
import 'dart:io';

import 'package:sarus/src/config/server_port.dart';
import 'package:sarus/src/core/application.dart';

/// Entrypoint runner for starting a [SarusApplication].
abstract final class Sarus {
  /// Parses a `PORT` environment value (`0..65535`), returning `null` when
  /// [rawPort] is absent or blank.
  ///
  /// Throws a [FormatException] with an actionable message for invalid values.
  static int? parsePort(String? rawPort) => parseServerPort(rawPort);

  /// Starts [application] using its configured host and port, and shuts down
  /// gracefully on `SIGINT` or `SIGTERM`.
  static Future<void> start(SarusApplication application) async {
    final shutdownCompleter = Completer<void>();

    void onSignal(ProcessSignal _) {
      if (!shutdownCompleter.isCompleted) {
        shutdownCompleter.complete();
      }
    }

    final sigintSub = ProcessSignal.sigint.watch().listen(onSignal);
    StreamSubscription<ProcessSignal>? sigtermSub;
    try {
      if (!Platform.isWindows) {
        sigtermSub = ProcessSignal.sigterm.watch().listen(onSignal);
      }
      final server = await application.start();
      try {
        application.logger(
          'Sarus server listening on '
          '${application.host}:${server.port}',
        );
        await shutdownCompleter.future;
      } finally {
        await application.stop();
        application.logger('Sarus server stopped.');
      }
    } finally {
      await sigintSub.cancel();
      await sigtermSub?.cancel();
    }
  }
}
