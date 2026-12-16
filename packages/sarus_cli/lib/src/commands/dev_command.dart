import 'package:args/command_runner.dart';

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
    final port = argResults?.option('port') ?? '8080';
    final target = argResults?.option('target') ?? 'bin/server.dart';
    _stdout.writeln(
      '[dummy] Would start Sarus dev server for "$target" on port $port.',
    );
    return 0;
  }
}
