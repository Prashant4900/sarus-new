import 'dart:io';

import 'package:sarus_cli/sarus_cli.dart';
import 'package:test/test.dart';

void main() {
  group('EnvGenerator', () {
    test(
      'skips when neither sarus.yaml nor pubspec.yaml configures env',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'sarus_gen_skip_',
        );
        addTearDown(() => tempDir.delete(recursive: true));

        await File('${tempDir.path}/pubspec.yaml').writeAsString('''
name: plain_app
environment:
  sdk: ^3.14.3
''');

        final result = await EnvGenerator.generateIfConfigured(tempDir.path);
        expect(result.configured, isFalse);
        expect(result.changedFiles, isEmpty);
        expect(
          File('${tempDir.path}/${EnvGenerator.generatedDartPath}')
              .existsSync(),
          isFalse,
        );

        final stdoutBuffer = StringBuffer();
        final runner = SarusCommandRunner(
          stdoutSink: stdoutBuffer,
          stderrSink: StringBuffer(),
        );
        expect(await runner.run(['env', '-d', tempDir.path]), 0);
        expect(
          stdoutBuffer.toString(),
          contains('No "${tempDir.path}/sarus.yaml" found.'),
        );
        expect(stdoutBuffer.toString(), contains('sarus env -d example'));
      },
    );

    test('generates env.g.dart and .env.example from sarus.yaml', () async {
      final tempDir = await Directory.systemTemp.createTemp('sarus_gen_');
      addTearDown(() => tempDir.delete(recursive: true));

      await File('${tempDir.path}/pubspec.yaml').writeAsString('''
name: demo_app
environment:
  sdk: ^3.14.3
''');
      await File('${tempDir.path}/sarus.yaml').writeAsString('''
env:
  default: staging
  flavors:
    development: .env
    staging: staging.custom
    production: .env.prod
  variables:
    APP_ENV:
      type: string
      default: staging
    PORT:
      type: int
      default: 8080
    DEBUG:
      type: bool
      default: false
    CORS_ORIGINS:
      type: list
      default:
        - '*'
    API_KEY:
      type: string
      required: true
      secret: true
    OPTIONAL_NOTE:
      type: string
''');

      final stdoutBuffer = StringBuffer();
      final stderrBuffer = StringBuffer();
      final runner = SarusCommandRunner(
        stdoutSink: stdoutBuffer,
        stderrSink: stderrBuffer,
      );

      expect(await runner.run(['env', '-d', tempDir.path]), 0);
      expect(stderrBuffer.toString(), isEmpty);
      expect(
        stdoutBuffer.toString(),
        contains('Generated lib/gen/env.g.dart, .env.example'),
      );

      final dartFile = File(
        '${tempDir.path}/${EnvGenerator.generatedDartPath}',
      );
      expect(dartFile.existsSync(), isTrue);
      final dartContent = dartFile.readAsStringSync();
      expect(
        dartContent,
        contains("static const String defaultFlavor = 'staging';"),
      );
      expect(dartContent, contains("'staging': 'staging.custom'"));
      expect(
        dartContent,
        contains("flavors.isEmpty ? '.env' : flavors[selectedFlavor]"),
      );
      expect(
        dartContent,
        contains('String get appEnv => _env.get(_appEnvField);'),
      );
      expect(dartContent, contains('int get port => _env.get(_portField);'));
      expect(dartContent, contains('bool get debug => _env.get(_debugField);'));
      expect(
        dartContent,
        contains(
          'List<String> get corsOrigins => _env.get(_corsOriginsField);',
        ),
      );
      expect(
        dartContent,
        contains('String get apiKey => _env.get(_apiKeyField);'),
      );
      expect(
        dartContent,
        contains(
          'String? get optionalNote => _env.optional(_optionalNoteField);',
        ),
      );
      expect(dartContent, contains('isRequired: true, isSecret: true'));

      final exampleFile = File(
        '${tempDir.path}/${EnvGenerator.exampleEnvPath}',
      );
      expect(exampleFile.existsSync(), isTrue);
      final exampleContent = exampleFile.readAsStringSync();
      expect(exampleContent, contains('APP_ENV=staging'));
      expect(exampleContent, contains('PORT=8080'));
      expect(exampleContent, contains('DEBUG=false'));
      expect(exampleContent, contains('CORS_ORIGINS=*'));
      expect(exampleContent, contains('API_KEY='));
      expect(exampleContent, contains('OPTIONAL_NOTE='));

      // Second run is idempotent and writes no files.
      stdoutBuffer.clear();
      expect(await runner.run(['env', '-d', tempDir.path]), 0);
      expect(stdoutBuffer.toString(), contains('Env files up to date'));
    });

    test('loads legacy pubspec env config with the default file', () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'sarus_pubspec_env_',
      );
      addTearDown(() => tempDir.delete(recursive: true));
      await File('${tempDir.path}/pubspec.yaml').writeAsString('''
name: demo_app
sarus:
  env:
    variables:
      PORT:
        type: int
        default: 3000
''');
      final result = await EnvGenerator.generateIfConfigured(tempDir.path);
      expect(result.configured, isTrue);
      expect(result.envFiles, ['.env']);
      expect(result.defaultPort, 3000);
      final bindings = File('${tempDir.path}/${EnvGenerator.generatedDartPath}')
          .readAsStringSync();
      expect(
        bindings,
        contains('static const Map<String, String> flavors = {};'),
      );
      expect(bindings, contains('pubspec.yaml (sarus.env)'));
    });

    test('build syncs env when configured', () async {
      final tempDir = await Directory.systemTemp.createTemp('sarus_hooks_');
      addTearDown(() => tempDir.delete(recursive: true));

      await File('${tempDir.path}/pubspec.yaml').writeAsString('''
name: hook_app
environment:
  sdk: ^3.14.3
''');
      await File('${tempDir.path}/sarus.yaml').writeAsString('''
env:
  variables:
    PORT:
      type: int
      default: 8080
''');
      await File('${tempDir.path}/bin/server.dart').create(recursive: true);

      final stdoutBuffer = StringBuffer();
      final buildRunner = BuildRunner(
        workingDirectory: tempDir.path,
        stdoutSink: stdoutBuffer,
      );

      final result = await buildRunner.run();
      expect(
        result.generatedEnvFiles,
        unorderedEquals(['lib/gen/env.g.dart', '.env.example']),
      );
      expect(
        stdoutBuffer.toString(),
        contains('[sarus] Synced env files: lib/gen/env.g.dart, .env.example.'),
      );
      expect(
        File('${tempDir.path}/${EnvGenerator.generatedDartPath}').existsSync(),
        isTrue,
      );
    });
  });
}
