import 'package:args/command_runner.dart';

/// Dummy `build` command for compiling a production server artifact.
class BuildCommand extends Command<int> {
  /// Creates a [BuildCommand] writing output to [stdoutSink].
  new({required StringSink stdoutSink}) : _stdout = stdoutSink {
    argParser.addOption(
      'output',
      abbr: 'o',
      defaultsTo: 'build/server',
      help: 'Output path for the compiled executable.',
    );
  }

  final StringSink _stdout;

  @override
  String get name => 'build';

  @override
  String get description => 'Build the server for production (dummy).';

  @override
  Future<int> run() async {
    final output = argResults?.option('output') ?? 'build/server';
    _stdout.writeln('[dummy] Would build production server to "$output".');
    return 0;
  }
}
