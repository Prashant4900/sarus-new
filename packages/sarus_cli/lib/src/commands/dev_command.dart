import 'dart:async';
import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:path/path.dart' as p;
import 'package:sarus_cli/src/dev/dev_runner.dart';

/// Runs the Sarus server in development mode with hot restart on file changes.
class DevCommand extends Command<int> {
  /// Creates a [DevCommand] writing output to [stdoutSink].
  new({required StringSink stdoutSink, StringSink? stderrSink})
    : _stdout = stdoutSink,
      _stderr = stderrSink ?? stderr {
    argParser
      ..addOption(
        'port',
        abbr: 'p',
        help: 'Port override passed to the server via PORT.',
      )
      ..addOption(
        'target',
        abbr: 't',
        defaultsTo: 'bin/server.dart',
        help: 'Server entrypoint to run and watch.',
      )
      ..addOption(
        'directory',
        abbr: 'd',
        defaultsTo: '.',
        help: 'Project directory containing pubspec.yaml.',
      )
      ..addOption(
        'flavor',
        abbr: 'f',
        help: 'Environment flavor passed via APP_ENV.',
      )
      ..addOption(
        'debounce',
        defaultsTo: '250',
        help: 'Debounce delay in milliseconds before restarting.',
      );
  }

  final StringSink _stdout;
  final StringSink _stderr;

  @override
  String get name => 'dev';

  @override
  String get description =>
      'Run the server in development mode with hot restart.';

  @override
  Future<int> run() async {
    final rawPort = argResults?.option('port');
    int? port;
    if (rawPort != null) {
      port = int.tryParse(rawPort);
      if (port == null || port < 0 || port > 65535) {
        usageException('Invalid port "$rawPort". Expected 0..65535.');
      }
    }

    final rawDebounce = argResults?.option('debounce') ?? '250';
    final debounceMs = int.tryParse(rawDebounce);
    if (debounceMs == null || debounceMs < 0) {
      usageException('Invalid debounce "$rawDebounce". Expected >= 0 ms.');
    }

    final directory = argResults?.option('directory') ?? '.';
    final target = argResults?.option('target') ?? 'bin/server.dart';
    final flavor = argResults?.option('flavor');

    if (!Directory(directory).existsSync()) {
      usageException('Project directory "$directory" does not exist.');
    }
    if (!File(p.join(directory, target)).existsSync()) {
      usageException('Server entrypoint "$target" not found in "$directory".');
    }

    final runner = DevRunner(
      workingDirectory: directory,
      target: target,
      port: port,
      flavor: flavor,
      debounceDuration: Duration(milliseconds: debounceMs),
      stdoutSink: _stdout,
      stderrSink: _stderr,
    );

    await runner.start();

    final shutdownCompleter = Completer<void>();
    void onSignal(ProcessSignal _) {
      if (!shutdownCompleter.isCompleted) {
        shutdownCompleter.complete();
      }
    }

    final sigintSub = ProcessSignal.sigint.watch().listen(onSignal);
    StreamSubscription<ProcessSignal>? sigtermSub;
    if (!Platform.isWindows) {
      sigtermSub = ProcessSignal.sigterm.watch().listen(onSignal);
    }

    await shutdownCompleter.future;

    await sigintSub.cancel();
    await sigtermSub?.cancel();
    await runner.stop();
    return 0;
  }
}
