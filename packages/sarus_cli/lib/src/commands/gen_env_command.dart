import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:path/path.dart' as p;
import 'package:sarus_cli/src/env_generator.dart';

/// Generates `lib/gen/env.g.dart` and `.env.example` from `sarus.yaml`.
class GenEnvCommand extends Command<int> {
  /// Creates a [GenEnvCommand] writing output to [stdoutSink].
  new({required StringSink stdoutSink}) : _stdout = stdoutSink {
    argParser.addOption(
      'directory',
      abbr: 'd',
      defaultsTo: '.',
      help: 'Project directory containing sarus.yaml.',
    );
  }

  final StringSink _stdout;

  @override
  String get name => 'gen-env';

  @override
  String get description =>
      'Generate allowlisted env configuration from sarus.yaml.';

  @override
  Future<int> run() async {
    final directory = argResults?.option('directory') ?? '.';
    final result = await EnvGenerator.generateIfConfigured(directory);

    if (!result.configured) {
      final configPath = directory == '.'
          ? EnvGenerator.configFilePath
          : p.join(directory, EnvGenerator.configFilePath);
      if (!File(configPath).existsSync()) {
        _stdout.writeln(
          'No "$configPath" found. '
          'Add sarus.yaml with an "env:" section or pass -d <dir> '
          '(for example, "sarus gen-env -d example").',
        );
      } else {
        _stdout.writeln(
          'No "env" configuration found in "$configPath". '
          'Add an "env:" section or pass -d <dir> '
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
