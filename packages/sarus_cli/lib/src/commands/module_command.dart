import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:path/path.dart' as p;
import 'package:sarus_cli/src/templates/module_template.dart';
import 'package:sarus_cli/src/templates/project_template.dart';

/// Scaffolds a feature module (`lib/<name>/router.dart`, `controller.dart`,
/// and optional `endpoint.dart` / `middleware.dart`).
class ModuleCommand extends Command<int> {
  /// Creates a [ModuleCommand] writing output to [stdoutSink].
  new({required StringSink stdoutSink}) : _stdout = stdoutSink {
    argParser
      ..addOption(
        'directory',
        abbr: 'd',
        defaultsTo: '.',
        help: 'Project root directory.',
      )
      ..addOption(
        'prefix',
        abbr: 'p',
        help: 'Optional router prefix (defaults to /<name>).',
      )
      ..addFlag(
        'endpoint',
        negatable: false,
        help: 'Include a sample SarusEndpoint file.',
      )
      ..addFlag(
        'middleware',
        negatable: false,
        help: 'Include a sample Relic MiddlewareObject file.',
      );
  }

  final StringSink _stdout;

  @override
  String get name => 'module';

  @override
  String get description =>
      'Create a self-contained feature module under lib/<name>/.';

  @override
  String get invocation => '${runner?.executableName ?? 'sarus'} module <name>';

  @override
  Future<int> run() async {
    final rest = argResults?.rest ?? const <String>[];
    if (rest.isEmpty) {
      usageException('Missing required module name.');
    }

    final moduleName = rest.first;
    if (!isValidPackageName(moduleName)) {
      usageException(
        'Invalid module name "$moduleName". '
        'Use lowercase letters, digits, and underscores (e.g. users).',
      );
    }

    final directory = argResults?.option('directory') ?? '.';
    final prefix = argResults?.option('prefix') ?? '/$moduleName';
    final includeEndpoint = argResults?.flag('endpoint') ?? false;
    final includeMiddleware = argResults?.flag('middleware') ?? false;

    final moduleDir = Directory(p.join(directory, 'lib', moduleName));
    if (moduleDir.existsSync() && moduleDir.listSync().isNotEmpty) {
      usageException(
        'Module directory "lib/$moduleName" already exists and is not empty.',
      );
    }

    final files = buildModuleTemplate(
      name: moduleName,
      prefix: prefix,
      includeEndpoint: includeEndpoint,
      includeMiddleware: includeMiddleware,
    );

    for (final entry in files.entries) {
      final file = File(p.join(moduleDir.path, entry.key));
      await file.parent.create(recursive: true);
      await file.writeAsString(entry.value);
    }

    final pascal = toPascalCase(moduleName);
    _stdout
      ..writeln('Created module "$moduleName" in lib/$moduleName.')
      ..writeln()
      ..writeln('Mount ${pascal}Router() in lib/main.dart:')
      ..writeln("  import '$moduleName/router.dart';");
    return 0;
  }
}
