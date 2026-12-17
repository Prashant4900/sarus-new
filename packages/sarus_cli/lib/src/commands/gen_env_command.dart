import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:sarus_cli/src/env_generator.dart';

/// Generates `lib/gen/env.g.dart` and `.env.example` from `pubspec.yaml`.
class GenEnvCommand extends Command<int> {
  /// Creates a [GenEnvCommand] writing output to [stdoutSink].
  new({required StringSink stdoutSink}) : _stdout = stdoutSink {
    argParser.addOption(
      'directory',
      abbr: 'd',
      defaultsTo: '.',
      help: 'Project directory containing pubspec.yaml.',
    );
  }

  final StringSink _stdout;

  @override
  String get name => 'gen-env';

  @override
  String get description =>
      'Generate allowlisted env configuration from pubspec.yaml.';

  @override
  Future<int> run() async {
    final directory = argResults?.option('directory') ?? '.';
    final result = await EnvGenerator.generateIfConfigured(directory);

    if (!result.configured) {
      final pubspecPath = directory == '.'
          ? 'pubspec.yaml'
          : '$directory/pubspec.yaml';
      if (!File(pubspecPath).existsSync()) {
        _stdout.writeln(
          'No "$pubspecPath" found. '
          'Run inside a Sarus project or pass -d <dir>.',
        );
      } else {
        _stdout.writeln(
          'No "sarus.env" configuration found in "$pubspecPath". '
          'Add a "sarus: env:" section or pass -d <dir> '
          '(for example, "sarus gen-env -d example").',
        );
      }
      return 0;
    }

    if (result.changedFiles.isEmpty) {
      _stdout.writeln(
        'Env files up to date (${result.variableCount} variables).',
      );
    } else {
      _stdout.writeln(
        'Generated ${result.changedFiles.join(', ')} '
        '(${result.variableCount} variables).',
      );
    }
    return 0;
  }
}
