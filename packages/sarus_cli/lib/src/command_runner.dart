import 'dart:io';

import 'package:args/args.dart';
import 'package:args/command_runner.dart';
import 'package:sarus_cli/src/commands/build_command.dart';
import 'package:sarus_cli/src/commands/create_command.dart';
import 'package:sarus_cli/src/commands/dev_command.dart';
import 'package:sarus_cli/src/commands/gen_env_command.dart';
import 'package:sarus_cli/src/commands/module_command.dart';
import 'package:sarus_cli/src/version.dart';

/// Top-level command runner for the `sarus` CLI.
class SarusCommandRunner extends CommandRunner<int> {
  /// Creates a [SarusCommandRunner] writing output to [stdoutSink] and
  /// [stderrSink].
  new({StringSink? stdoutSink, StringSink? stderrSink})
    : _stdout = stdoutSink ?? stdout,
      _stderr = stderrSink ?? stderr,
      super(
        'sarus',
        'Command-line interface for the Sarus backend framework.',
      ) {
    argParser
      ..addFlag('version', negatable: false, help: 'Print the CLI version.')
      ..addFlag(
        'verbose',
        abbr: 'v',
        negatable: false,
        help: 'Show additional command output.',
      );

    addCommand(CreateCommand(stdoutSink: _stdout));
    addCommand(DevCommand(stdoutSink: _stdout, stderrSink: _stderr));
    addCommand(BuildCommand(stdoutSink: _stdout, stderrSink: _stderr));
    addCommand(GenEnvCommand(stdoutSink: _stdout));
    addCommand(ModuleCommand(stdoutSink: _stdout));
  }

  final StringSink _stdout;
  final StringSink _stderr;

  @override
  void printUsage() {
    _stdout.writeln(usage);
  }

  @override
  Future<int> run(Iterable<String> args) async {
    try {
      final topLevelResults = parse(args);
      return await runCommand(topLevelResults) ?? 0;
    } on UsageException catch (error) {
      _stderr
        ..writeln(error.message)
        ..writeln()
        ..writeln(error.usage);
      return 64;
    }
  }

  @override
  Future<int?> runCommand(ArgResults topLevelResults) async {
    if (topLevelResults.flag('version')) {
      _stdout.writeln('sarus version: $cliVersion');
      if (topLevelResults.flag('verbose')) {
        _stdout.writeln('Dart SDK: ${Platform.version}');
      }
      return 0;
    }

    return await super.runCommand(topLevelResults);
  }
}
