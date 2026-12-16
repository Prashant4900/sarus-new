import 'package:args/command_runner.dart';
import 'package:sarus_cli/src/commands/gen_env_command.dart';

/// Parent `gen` command grouping code generation subcommands.
class GenCommand extends Command<int> {
  /// Creates a [GenCommand] writing output to [stdoutSink].
  new({required StringSink stdoutSink}) {
    addSubcommand(GenEnvCommand(stdoutSink: stdoutSink));
  }

  @override
  String get name => 'gen';

  @override
  String get description => 'Generate project files from configuration.';
}
