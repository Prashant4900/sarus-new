import 'package:args/command_runner.dart';
import 'package:sarus_cli/src/env_generator.dart';

/// Dummy `dev` command for running the server with development hot restart.
class DevCommand extends Command<int> {
  /// Creates a [DevCommand] writing output to [stdoutSink].
  new({required StringSink stdoutSink}) : _stdout = stdoutSink {
    argParser
      ..addOption(
        'port',
        abbr: 'p',
        defaultsTo: '8080',
        help: 'Port to bind the development server to.',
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
      );
  }

  final StringSink _stdout;

  @override
  String get name => 'dev';

  @override
  String get description =>
      'Run the server in development mode with hot restart (dummy).';

  @override
  Future<int> run() async {
    final directory = argResults?.option('directory') ?? '.';
    final envResult = await EnvGenerator.generateIfConfigured(directory);
    if (envResult.changedFiles.isNotEmpty) {
      _stdout.writeln('Generated ${envResult.changedFiles.join(', ')}.');
    }

    final port = argResults?.option('port') ?? '8080';
    final target = argResults?.option('target') ?? 'bin/server.dart';
    _stdout.writeln(
      '[dummy] Would start Sarus dev server for "$target" on port $port.',
    );
    return 0;
  }
}
