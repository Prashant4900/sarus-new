import 'dart:io';

import 'package:sarus_cli/sarus_cli.dart';
import 'package:test/test.dart';
import 'package:yaml/yaml.dart';

Future<void> _createSampleProject(
  Directory dir, {
  String serverSource = '''
import 'dart:io';

Future<void> main() async {
  final port = int.parse(Platform.environment['PORT'] ?? '8080');
  final server = await HttpServer.bind(InternetAddress.anyIPv4, port);
  await for (final request in server) {
    request.response
      ..statusCode = HttpStatus.ok
      ..write(request.uri.path == '/health' ? 'ok' : 'built');
    await request.response.close();
  }
}
''',
}) async {
  await File('${dir.path}/pubspec.yaml').writeAsString('''
name: sample_api
environment:
  sdk: ^3.14.3
''');
  await File('${dir.path}/pubspec.lock').writeAsString('''
packages: {}
sdks:
  dart: ">=3.14.3 <4.0.0"
''');
  final entry = File('${dir.path}/bin/server.dart');
  await entry.parent.create(recursive: true);
  await entry.writeAsString(serverSource);

  final libFile = File('${dir.path}/lib/main.dart');
  await libFile.parent.create(recursive: true);
  await libFile.writeAsString('String greeting() => "hello";\n');

  await File('${dir.path}/.env').writeAsString('SECRET=super-secret\n');
  await File('${dir.path}/.env.prod').writeAsString('SECRET=prod-secret\n');
  await File('${dir.path}/.env.example').writeAsString('PORT=8080\n');

  final testFile = File('${dir.path}/test/sample_test.dart');
  await testFile.parent.create(recursive: true);
  await testFile.writeAsString('void main() {}\n');

  final pkgConfig = File('${dir.path}/.dart_tool/package_config.json');
  await pkgConfig.parent.create(recursive: true);
  await pkgConfig.writeAsString(
    '{"configVersion":2,"packages":['
    '{"name":"sample_api","rootUri":"../","packageUri":"lib/","languageVersion":"3.14"}'
    '],"generated":"2026-01-01T00:00:00Z"}',
  );
}

void main() {
  group('Docker templates', () {
    test('generates multi-stage Dockerfile and .dockerignore', () {
      final dockerfile = buildSourceDockerfile(
        target: 'bin/api.dart',
        port: 9090,
      );
      expect(dockerfile, contains('FROM dart:stable AS build'));
      expect(
        dockerfile,
        contains(
          'dart compile exe -DSARUS_PRODUCTION=true bin/api.dart -o /app/server',
        ),
      );
      expect(
        dockerfile,
        contains(
          'COPY --from=build --chown=sarus:sarus /app/server /app/server',
        ),
      );
      expect(dockerfile, contains('FROM debian:bookworm-slim'));
      expect(
        dockerfile,
        contains(
          'COPY --from=build --chown=sarus:sarus /app/assets /app/assets',
        ),
      );
      expect(dockerfile, contains('ENV APP_ENV=production'));
      expect(dockerfile, contains('HOST=0.0.0.0'));
      expect(dockerfile, contains('PORT=9090'));
      expect(dockerfile, contains('EXPOSE 9090'));
      expect(dockerfile, contains('USER sarus'));
      expect(dockerfile, contains('HEALTHCHECK'));
      expect(dockerfile, contains('/health'));
      expect(dockerfile, contains('CMD ["/app/server"]'));

      final ignore = buildDockerignore();
      expect(ignore, contains('.dart_tool/'));
      expect(ignore, contains('.env'));
      expect(ignore, contains('!.env.example'));
      expect(ignore, contains('Dockerfile'));
    });

    test(
      'emits sarus.yaml env variables and defaults into build/Dockerfile',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'sarus_docker_env_',
        );
        addTearDown(() => tempDir.delete(recursive: true));
        await _createSampleProject(tempDir);

        await File('${tempDir.path}/sarus.yaml').writeAsString('''
env:
  default: development
  flavors:
    development: .env
    staging: staging.custom
    production: .env.prod
  variables:
    APP_ENV:
      type: string
      default: development
    HOST:
      type: string
      default: 0.0.0.0
    PORT:
      type: int
      default: 3000
    CORS_ORIGINS:
      type: list
      default:
        - "*"
    JWT_SECRET:
      type: string
      required: true
      secret: true
      default: dev-secret-should-not-leak
    OPTIONAL_NOTE:
      type: string
''');

        await File('${tempDir.path}/staging.custom')
            .writeAsString('SECRET=custom');
        await BuildRunner(
          workingDirectory: tempDir.path,
          stdoutSink: StringBuffer(),
        ).run();

        final dockerfile = File('${tempDir.path}/build/Dockerfile')
            .readAsStringSync();
        expect(dockerfile, contains('EXPOSE 3000'));
        expect(
          dockerfile,
          contains(
            'ENV APP_ENV=production \\\n'
            '    HOST=0.0.0.0 \\\n'
            '    PORT=3000 \\\n'
            '    CORS_ORIGINS="*" \\\n'
            '    JWT_SECRET="" \\\n'
            '    OPTIONAL_NOTE=""',
          ),
        );
        expect(dockerfile, isNot(contains('dev-secret-should-not-leak')));

        // Source config stays in development while build/ is stripped for prod.
        expect(
          File('${tempDir.path}/sarus.yaml').readAsStringSync(),
          contains('flavors:'),
        );
        final prodSarusYaml = File('${tempDir.path}/build/sarus.yaml')
            .readAsStringSync();
        final prodEnv = (loadYaml(prodSarusYaml) as YamlMap)['env'] as YamlMap;
        final variables = prodEnv['variables'] as YamlMap;
        expect(prodEnv['default'], 'production');
        expect((variables['CORS_ORIGINS'] as YamlMap)['default'], ['*']);
        expect((variables['PORT'] as YamlMap)['default'], 3000);
        expect(prodSarusYaml, isNot(contains('flavors:')));
        expect(prodSarusYaml, isNot(contains('staging.custom')));
        expect(
          File('${tempDir.path}/build/staging.custom').existsSync(),
          isFalse,
        );
        expect(
          File('${tempDir.path}/build/lib/gen/env.g.dart').readAsStringSync(),
          allOf(
            contains("static const String defaultFlavor = 'production';"),
            contains('static const Map<String, String> flavors = {};'),
          ),
        );
        expect(
          File('${tempDir.path}/build/.env.example').readAsStringSync(),
          contains('APP_ENV=production'),
        );
      },
    );
  });

  group('BuildRunner', () {
    test('stages nested local dependencies with portable manifests', () async {
      final temp = await Directory.systemTemp.createTemp('sarus_paths_');
      addTearDown(() => temp.delete(recursive: true));
      final app = await Directory('${temp.path}/app').create();
      await _createSampleProject(app);
      await File('${app.path}/pubspec.yaml').writeAsString('''
name: sample_api
environment:
  sdk: ^3.14.3
dependencies:
  local_api:
    path: ../local_api
''');
      for (final name in ['local_api', 'local_data']) {
        final dir = await Directory('${temp.path}/$name/lib')
            .create(recursive: true);
        await File('${dir.path}/$name.dart').writeAsString('library;');
        await File('${dir.parent.path}/.env').writeAsString('SECRET=hidden');
        await File('${dir.parent.path}/pubspec.yaml').writeAsString('''
name: $name
environment:
  sdk: ^3.14.3
resolution: workspace
${name == 'local_api' ? 'dependencies:\n  local_data:\n    path: ../local_data' : ''}
''');
      }
      final result = await BuildRunner(
        workingDirectory: app.path,
        stdoutSink: StringBuffer(),
      ).run();
      final build = '${app.path}/build';
      final api = '$build/.sarus_packages/local_api';
      final rootManifest =
          loadYaml(File('$build/pubspec.yaml').readAsStringSync()) as YamlMap;
      final apiManifest = File('$api/pubspec.yaml').readAsStringSync();
      expect(rootManifest.toString(), contains('.sarus_packages/local_api'));
      expect(apiManifest, contains('../local_data'));
      expect(apiManifest, isNot(contains('resolution')));
      expect(File('$api/.env').existsSync(), isFalse);
      expect(
        result.copiedFiles,
        contains('.sarus_packages/local_data/lib/local_data.dart'),
      );
      expect(
        File('${app.path}/pubspec.yaml').readAsStringSync(),
        contains('../local_api'),
      );
    });

    test('copies sources to build/ and emits Docker files cleanly', () async {
      final tempDir = await Directory.systemTemp.createTemp('sarus_src_');
      addTearDown(() => tempDir.delete(recursive: true));
      await _createSampleProject(tempDir);
      await Directory('${tempDir.path}/assets/public').create(recursive: true);
      await File('${tempDir.path}/assets/public/demo.txt')
          .writeAsString('asset');
      await File('${tempDir.path}/pubspec_overrides.yaml')
          .writeAsString('dependency_overrides: {}');

      // Create stale file from an earlier build to verify clean reset.
      final staleFile = File('${tempDir.path}/build/stale.txt');
      await staleFile.create(recursive: true);
      await staleFile.writeAsString('stale');

      final stdoutBuffer = StringBuffer();
      final result = await BuildRunner(
        workingDirectory: tempDir.path,
        stdoutSink: stdoutBuffer,
      ).run();

      expect(result.packageName, 'sample_api');
      expect(
        result.copiedFiles,
        containsAll([
          'pubspec.yaml',
          'pubspec.lock',
          'bin/server.dart',
          'lib/main.dart',
          '.env.example',
        ]),
      );

      expect(staleFile.existsSync(), isFalse);
      expect(File('${tempDir.path}/build/server').existsSync(), isFalse);
      expect(
        File('${tempDir.path}/build/bin/server.dart').existsSync(),
        isTrue,
      );
      expect(File('${tempDir.path}/build/lib/main.dart').existsSync(), isTrue);
      expect(File('${tempDir.path}/build/pubspec.yaml').existsSync(), isTrue);
      expect(File('${tempDir.path}/build/.env.example').existsSync(), isTrue);
      expect(File('${tempDir.path}/build/.env').existsSync(), isFalse);
      expect(File('${tempDir.path}/build/.env.prod').existsSync(), isFalse);
      expect(
        File('${tempDir.path}/build/assets/public/demo.txt').readAsStringSync(),
        'asset',
      );
      expect(
        File('${tempDir.path}/build/pubspec_overrides.yaml').existsSync(),
        isFalse,
      );
      expect(Directory('${tempDir.path}/build/test').existsSync(), isFalse);
      expect(
        Directory('${tempDir.path}/build/.dart_tool').existsSync(),
        isFalse,
      );
      expect(
        File('${tempDir.path}/build/Dockerfile').readAsStringSync(),
        contains('FROM dart:stable AS build'),
      );
      expect(File('${tempDir.path}/build/.dockerignore').existsSync(), isTrue);
      expect(File('${tempDir.path}/Dockerfile').existsSync(), isFalse);
      expect(
        stdoutBuffer.toString(),
        contains('docker build -t sample_api build'),
      );
    });

    test('validates project root and output path', () async {
      final tempDir = await Directory.systemTemp.createTemp('sarus_err_');
      addTearDown(() => tempDir.delete(recursive: true));
      await _createSampleProject(tempDir);

      await expectLater(
        BuildRunner(
          workingDirectory: tempDir.path,
          output: '.',
          stdoutSink: StringBuffer(),
        ).run,
        throwsA(
          isA<BuildException>()
              .having((e) => e.exitCode, 'exitCode', 64)
              .having((e) => e.message, 'message', contains('project root')),
        ),
      );
    });
  });
}
