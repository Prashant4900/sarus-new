import 'package:args/command_runner.dart';

/// Dummy `create` command for scaffolding a new Sarus project.
class CreateCommand extends Command<int> {
  /// Creates a [CreateCommand] writing output to [stdoutSink].
  new({required StringSink stdoutSink}) : _stdout = stdoutSink {
    argParser.addOption(
      'output',
      abbr: 'o',
      help: 'Directory where the new project should be created.',
    );
  }

  final StringSink _stdout;

  @override
  String get name => 'create';

  @override
  String get description => 'Create a new Sarus project (dummy).';

  @override
  String get invocation => '${runner?.executableName ?? 'sarus'} create <name>';

  @override
  Future<int> run() async {
    final rest = argResults?.rest ?? const <String>[];
    if (rest.isEmpty) {
      usageException('Missing required project name.');
    }

    final projectName = rest.first;
    final output = argResults?.option('output') ?? projectName;
    _stdout.writeln(
      '[dummy] Would create Sarus project "$projectName" at "$output".',
    );
    return 0;
  }
}
