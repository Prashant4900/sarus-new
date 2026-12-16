import 'package:args/command_runner.dart';

/// Dummy `serve` command for starting the Sarus HTTP server.
class ServeCommand extends Command<int> {
  /// Creates a [ServeCommand] writing output to [stdoutSink].
  new({required StringSink stdoutSink}) : _stdout = stdoutSink {
    argParser.addOption(
      'port',
      abbr: 'p',
      defaultsTo: '8080',
      help: 'Port to bind the server to.',
    );
  }

  final StringSink _stdout;

  @override
  String get name => 'serve';

  @override
  String get description => 'Run the Sarus HTTP server (dummy).';

  @override
  Future<int> run() async {
    final port = argResults?.option('port') ?? '8080';
    _stdout.writeln('[dummy] Would start Sarus server on port $port.');
    return 0;
  }
}
