import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:sarus_cli/src/build_runner.dart';

/// Builds a Sarus application into a production binary and optional Docker
/// deployment artifacts.
class BuildCommand extends Command<int> {
  /// Creates a [BuildCommand] writing output to [stdoutSink] and [stderrSink].
  new({
    required StringSink stdoutSink,
    StringSink? stderrSink,
    this._processRunner,
  }) : _stdout = stdoutSink,
       _stderr = stderrSink ?? stderr {
    argParser
      ..addOption(
        'output',
        abbr: 'o',
        defaultsTo: 'build/server',
        help: 'Output path for the compiled executable.',
      )
      ..addOption(
        'target',
        abbr: 't',
        defaultsTo: 'bin/server.dart',
        help: 'Server entrypoint to compile.',
      )
      ..addOption(
        'directory',
        abbr: 'd',
        defaultsTo: '.',
        help: 'Project directory containing pubspec.yaml.',
      )
      ..addOption(
        'target-os',
        allowed: BuildRunner.supportedTargetOses.toList()..sort(),
        help: 'Cross-compile for a specific target operating system.',
      )
      ..addOption(
        'target-arch',
        allowed: BuildRunner.supportedTargetArchs.toList()..sort(),
        help: 'Cross-compile for a specific CPU architecture.',
      )
      ..addOption(
        'verbosity',
        defaultsTo: 'warning',
        allowed: BuildRunner.supportedVerbosities.toList()..sort(),
        help: 'Compiler output verbosity level.',
      )
      ..addMultiOption(
        'define',
        abbr: 'D',
        help: 'Define a compile-time environment declaration (key=value).',
      )
      ..addOption(
        'debug-info',
        abbr: 'S',
        help: 'Strip debugging symbols to a separate file.',
      )
      ..addFlag(
        'pub',
        defaultsTo: null,
        help:
            'Run "dart pub get" before building '
            '(auto when package_config.json is missing).',
      )
      ..addFlag(
        'analyze',
        negatable: false,
        help: 'Run "dart analyze --fatal-infos" before compiling.',
      )
      ..addFlag(
        'docker',
        negatable: false,
        help: 'Generate production Dockerfile and .dockerignore.',
      )
      ..addOption(
        'image',
        help: 'Build a Docker image tagged <name[:tag]> using docker build.',
      )
      ..addFlag(
        'force',
        negatable: false,
        help: 'Overwrite existing Dockerfile and .dockerignore.',
      );
  }

  final StringSink _stdout;
  final StringSink _stderr;
  final BuildProcessRunner? _processRunner;

  @override
  String get name => 'build';

  @override
  String get description =>
      'Compile the server into a production binary and optional Docker image.';

  @override
  Future<int> run() async {
    final results = argResults;
    final directory = results?.option('directory') ?? '.';
    final target = results?.option('target') ?? 'bin/server.dart';
    final output = results?.option('output') ?? 'build/server';
    final targetOs = results?.option('target-os');
    final targetArch = results?.option('target-arch');
    final verbosity = results?.option('verbosity') ?? 'warning';
    final defines = results?.multiOption('define') ?? const <String>[];
    final debugInfo = results?.option('debug-info');
    final runPubGet = results?.wasParsed('pub') ?? false
        ? results!.flag('pub')
        : null;
    final analyze = results?.flag('analyze') ?? false;
    final docker = results?.flag('docker') ?? false;
    final imageTag = results?.option('image');
    final force = results?.flag('force') ?? false;

    for (final define in defines) {
      if (!define.contains('=') || define.startsWith('=')) {
        usageException(
          'Invalid define "$define". Expected <key=value> format.',
        );
      }
    }

    final runner = BuildRunner(
      workingDirectory: directory,
      target: target,
      output: output,
      targetOs: targetOs,
      targetArch: targetArch,
      verbosity: verbosity,
      defines: defines,
      debugInfoPath: debugInfo,
      runPubGet: runPubGet,
      analyze: analyze,
      docker: docker,
      imageTag: imageTag,
      force: force,
      stdoutSink: _stdout,
      stderrSink: _stderr,
      processRunner: _processRunner,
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
