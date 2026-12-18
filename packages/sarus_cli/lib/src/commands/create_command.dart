import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:path/path.dart' as p;
import 'package:sarus_cli/src/env_generator.dart';
import 'package:sarus_cli/src/templates/project_template.dart';

/// Scaffolds a simple starter Sarus backend project.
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
  String get description => 'Create a new Sarus project.';

  @override
  String get invocation => '${runner?.executableName ?? 'sarus'} create <name>';

  @override
  Future<int> run() async {
    final rest = argResults?.rest ?? const <String>[];
    if (rest.isEmpty) {
      usageException('Missing required project name.');
    }

    final projectName = rest.first;
    if (!isValidPackageName(projectName)) {
      usageException(
        'Invalid project name "$projectName". '
        'Use lowercase letters, digits, and underscores (e.g. my_app).',
      );
    }

    final output = argResults?.option('output') ?? projectName;
    final targetDir = Directory(output);
    if (targetDir.existsSync() && targetDir.listSync().isNotEmpty) {
      usageException(
        'Target directory "$output" already exists and is not empty.',
      );
    }

    final files = buildProjectTemplate(projectName);
    for (final entry in files.entries) {
      final file = File(p.join(targetDir.path, entry.key));
      await file.parent.create(recursive: true);
      await file.writeAsString(entry.value);
    }

    await EnvGenerator.generateIfConfigured(targetDir.path);
    final location = output == projectName ? './$output' : output;

    _stdout
      ..writeln('Created Sarus project "$projectName" in $location.')
      ..writeln()
      ..writeln('Next steps:')
      ..writeln('  cd $output')
      ..writeln('  dart pub get')
      ..writeln('  sarus dev');
    return 0;
  }
}
