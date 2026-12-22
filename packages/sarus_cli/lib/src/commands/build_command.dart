import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:sarus_cli/src/build/build_exception.dart';
import 'package:sarus_cli/src/build/build_runner.dart';

/// Creates a Docker-ready production build bundle inside `build/`.
class BuildCommand extends Command<int> {
  /// Creates a [BuildCommand] writing output to [stdoutSink] and [stderrSink].
  new({required StringSink stdoutSink, StringSink? stderrSink})
    : _stdout = stdoutSink,
      _stderr = stderrSink ?? stderr {
    argParser
      ..addOption(
        'output',
        abbr: 'o',
        defaultsTo: 'build',
        help: 'Output directory for the Docker build bundle.',
      )
      ..addOption(
        'target',
        abbr: 't',
        defaultsTo: 'bin/server.dart',
        help: 'Server entrypoint to build.',
      )
      ..addOption(
        'directory',
        abbr: 'd',
        defaultsTo: '.',
        help: 'Project directory containing pubspec.yaml.',
      );
  }

  final StringSink _stdout;
  final StringSink _stderr;

  @override
  String get name => 'build';

  @override
  String get description =>
      'Create a Docker-ready production bundle inside build/.';

  @override
  Future<int> run() async {
    final results = argResults;
    final directory = results?.option('directory') ?? '.';
    final target = results?.option('target') ?? 'bin/server.dart';
    final output = results?.option('output') ?? 'build';

    final runner = BuildRunner(
      workingDirectory: directory,
      target: target,
      output: output,
      stdoutSink: _stdout,
    );

    try {
      await runner.run();
      return 0;
    } on BuildException catch (error) {
      if (error.exitCode == 64) {
        usageException(error.message);
      }
      _stderr.writeln('[sarus] ${error.message}');
      return error.exitCode;
    }
  }
}
