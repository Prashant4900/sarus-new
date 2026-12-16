import 'package:args/command_runner.dart';
import 'package:sarus_cli/src/env_generator.dart';

/// Dummy `serve` command for starting the Sarus HTTP server.
class ServeCommand extends Command<int> {
  /// Creates a [ServeCommand] writing output to [stdoutSink].
  new({required StringSink stdoutSink}) : _stdout = stdoutSink {
    argParser
      ..addOption(
        'port',
        abbr: 'p',
        defaultsTo: '8080',
        help: 'Port to bind the server to.',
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
  String get name => 'serve';

  @override
  String get description => 'Run the Sarus HTTP server (dummy).';

  @override
  Future<int> run() async {
    final directory = argResults?.option('directory') ?? '.';
    final envResult = await EnvGenerator.generateIfConfigured(directory);
    if (envResult.changedFiles.isNotEmpty) {
      _stdout.writeln('Generated ${envResult.changedFiles.join(', ')}.');
    }

    final port = argResults?.option('port') ?? '8080';
    _stdout.writeln('[dummy] Would start Sarus server on port $port.');
    return 0;
  }
}
