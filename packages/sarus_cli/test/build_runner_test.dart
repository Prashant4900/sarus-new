import 'dart:io';

import 'package:sarus_cli/sarus_cli.dart';
import 'package:test/test.dart';

Future<void> _createSampleProject(
  Directory dir, {
  bool withPackageConfig = true,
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

  if (withPackageConfig) {
    final pkgConfig = File('${dir.path}/.dart_tool/package_config.json');
    await pkgConfig.parent.create(recursive: true);
    await pkgConfig.writeAsString(
      '{"configVersion":2,"packages":['
      '{"name":"sample_api","rootUri":"../","packageUri":"lib/","languageVersion":"3.14"}'
      '],"generated":"2026-01-01T00:00:00Z"}',
    );
  }
}

void main() {
  group('Docker templates', () {
    test('generates precompiled runtime Dockerfile and .dockerignore', () {
      final dockerfile = buildPrecompiledDockerfile(port: 9090);
      expect(dockerfile, contains('FROM debian:bookworm-slim'));
      expect(dockerfile, isNot(contains('FROM dart:stable')));
      expect(
        dockerfile,
        contains('COPY --chown=sarus:sarus server /app/server'),
      );
      expect(dockerfile, contains('ENV APP_ENV=production'));
      expect(dockerfile, contains('HOST=0.0.0.0'));
      expect(dockerfile, contains('PORT=9090'));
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

    test('generates multi-stage Dockerfile for --no-precompiled builds', () {
      final dockerfile = buildSourceDockerfile(target: 'bin/api.dart');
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
      expect(dockerfile, contains('CMD ["/app/server"]'));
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
    staging: .env.staging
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

        await BuildRunner(
          workingDirectory: tempDir.path,
          precompiled: false,
          stdoutSink: StringBuffer(),
          stderrSink: StringBuffer(),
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
        expect(prodSarusYaml, contains('default: production'));
        expect(prodSarusYaml, isNot(contains('flavors:')));
        expect(prodSarusYaml, isNot(contains('.env.staging')));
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
    test('builds compile exe arguments targeting Linux in build/', () {
      final runner = BuildRunner(
        target: 'bin/api.dart',
        output: 'dist',
        targetArch: 'x64',
      );

      expect(runner.buildCompileArgs(), [
        'compile',
        'exe',
        'bin/api.dart',
        '-o',
        'server',
        '--verbosity=warning',
        '--target-os=linux',
        '--target-arch=x64',
        '-DSARUS_PRODUCTION=true',
      ]);
    });

    test('precompiled mode builds binary and Docker files in build/', () async {
      final tempDir = await Directory.systemTemp.createTemp('sarus_pre_');
      addTearDown(() => tempDir.delete(recursive: true));
      await _createSampleProject(tempDir, withPackageConfig: false);

      // Create stale file from an earlier build to verify clean reset.
      final staleFile = File('${tempDir.path}/build/stale.txt');
      await staleFile.create(recursive: true);
      await staleFile.writeAsString('stale');

      final invocations = <String>[];
      final stdoutBuffer = StringBuffer();
      final stderrBuffer = StringBuffer();

      final result = await BuildRunner(
        workingDirectory: tempDir.path,
        targetArch: 'arm64',
        stdoutSink: stdoutBuffer,
        stderrSink: stderrBuffer,
        dartExecutable: 'dart',
        processRunner: (executable, args, {workingDirectory, environment}) {
          invocations.add('$executable ${args.join(' ')}');
          if (args.length >= 2 && args[0] == 'compile' && args[1] == 'exe') {
            File('$workingDirectory/server')
                .writeAsBytesSync(List<int>.filled(2048, 0));
          }
          return Future.syncValue(ProcessResult(0, 0, '', ''));
        },
      ).run();

      const expectedCompile =
          'dart compile exe bin/server.dart -o server '
          '--verbosity=warning --target-os=linux --target-arch=arm64 '
          '-DSARUS_PRODUCTION=true';
      expect(invocations, ['dart pub get', expectedCompile]);

      expect(result.precompiled, isTrue);
      expect(result.packageName, 'sample_api');
      expect(result.binaryPath, 'build/server');
      expect(result.binarySizeBytes, 2048);
      expect(result.copiedFiles, isEmpty);

      expect(staleFile.existsSync(), isFalse);
      expect(File('${tempDir.path}/build/server').existsSync(), isTrue);
      expect(File('${tempDir.path}/build/Dockerfile').existsSync(), isTrue);
      expect(Directory('${tempDir.path}/build/bin').existsSync(), isFalse);
      expect(Directory('${tempDir.path}/build/lib').existsSync(), isFalse);
      expect(File('${tempDir.path}/build/pubspec.yaml').existsSync(), isFalse);
      expect(
        File('${tempDir.path}/build/Dockerfile').readAsStringSync(),
        contains('COPY --chown=sarus:sarus server /app/server'),
      );
      expect(File('${tempDir.path}/build/.dockerignore').existsSync(), isTrue);
      expect(File('${tempDir.path}/Dockerfile').existsSync(), isFalse);
      expect(File('${tempDir.path}/.dockerignore').existsSync(), isFalse);

      final output = stdoutBuffer.toString();
      expect(output, contains('2.0 KB'));
      expect(output, contains('docker build -t sample_api build'));
      expect(stderrBuffer.toString(), isEmpty);
    });

    test(
      'non-precompiled mode copies sources to build/ without compiling',
      () async {
        final tempDir = await Directory.systemTemp.createTemp('sarus_src_');
        addTearDown(() => tempDir.delete(recursive: true));
        await _createSampleProject(tempDir);

        var invokedProcess = false;
        final stdoutBuffer = StringBuffer();
        final stderrBuffer = StringBuffer();

        final result = await BuildRunner(
          workingDirectory: tempDir.path,
          precompiled: false,
          stdoutSink: stdoutBuffer,
          stderrSink: stderrBuffer,
          processRunner: (_, _, {workingDirectory, environment}) {
            invokedProcess = true;
            return Future.syncValue(ProcessResult(0, 0, '', ''));
          },
        ).run();

        expect(invokedProcess, isFalse);
        expect(result.precompiled, isFalse);
        expect(result.binaryPath, isNull);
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

        expect(File('${tempDir.path}/build/server').existsSync(), isFalse);
        expect(
          File('${tempDir.path}/build/bin/server.dart').existsSync(),
          isTrue,
        );
        expect(
          File('${tempDir.path}/build/lib/main.dart').existsSync(),
          isTrue,
        );
        expect(File('${tempDir.path}/build/pubspec.yaml').existsSync(), isTrue);
        expect(File('${tempDir.path}/build/.env.example').existsSync(), isTrue);
        expect(File('${tempDir.path}/build/.env').existsSync(), isFalse);
        expect(File('${tempDir.path}/build/.env.prod').existsSync(), isFalse);
        expect(Directory('${tempDir.path}/build/test').existsSync(), isFalse);
        expect(
          Directory('${tempDir.path}/build/.dart_tool').existsSync(),
          isFalse,
        );
        expect(
          File('${tempDir.path}/build/Dockerfile').readAsStringSync(),
          contains('FROM dart:stable AS build'),
        );
        expect(
          File('${tempDir.path}/build/.dockerignore').existsSync(),
          isTrue,
        );
        expect(File('${tempDir.path}/Dockerfile').existsSync(), isFalse);
        expect(
          stdoutBuffer.toString(),
          contains('docker build -t sample_api build'),
        );
        expect(stderrBuffer.toString(), isEmpty);
      },
    );

    test('validates project root, output path, and compile errors', () async {
      final tempDir = await Directory.systemTemp.createTemp('sarus_err_');
      addTearDown(() => tempDir.delete(recursive: true));
      await _createSampleProject(tempDir);

      await expectLater(
        BuildRunner(
          workingDirectory: tempDir.path,
          output: '.',
          stdoutSink: StringBuffer(),
          stderrSink: StringBuffer(),
        ).run,
        throwsA(
          isA<BuildException>()
              .having((e) => e.exitCode, 'exitCode', 64)
              .having((e) => e.message, 'message', contains('project root')),
        ),
      );

      await expectLater(
        BuildRunner(
          workingDirectory: tempDir.path,
          stdoutSink: StringBuffer(),
          stderrSink: StringBuffer(),
          processRunner: (_, _, {workingDirectory, environment}) async {
            return ProcessResult(0, 2, '', 'Compile error');
          },
        ).run,
        throwsA(
          isA<BuildException>()
              .having((e) => e.exitCode, 'exitCode', 2)
              .having(
                (e) => e.message,
                'message',
                contains('Compilation failed'),
              ),
        ),
      );
    });

    test('compiles a Docker-compatible Linux ELF binary end-to-end', () async {
      final tempDir = await Directory.systemTemp.createTemp('sarus_e2e_');
      addTearDown(() => tempDir.delete(recursive: true));
      await _createSampleProject(tempDir);

      final stdoutBuffer = StringBuffer();
      final stderrBuffer = StringBuffer();
      final runner = SarusCommandRunner(
        stdoutSink: stdoutBuffer,
        stderrSink: stderrBuffer,
      );

      final exitCode = await runner.run(['build', '-d', tempDir.path]);
      expect(exitCode, 0);
      expect(stderrBuffer.toString(), isEmpty);

      final binary = File('${tempDir.path}/build/server');
      expect(binary.existsSync(), isTrue);
      final header = await binary.openRead(0, 4).first;
      // Linux ELF magic bytes: 0x7F 'E' 'L' 'F'
      expect(header, [0x7f, 0x45, 0x4c, 0x46]);

      expect(File('${tempDir.path}/build/Dockerfile').existsSync(), isTrue);
      expect(File('${tempDir.path}/build/.dockerignore').existsSync(), isTrue);
      expect(Directory('${tempDir.path}/build/bin').existsSync(), isFalse);
      expect(Directory('${tempDir.path}/build/lib').existsSync(), isFalse);
      expect(
        Directory('${tempDir.path}/build/.dart_tool').existsSync(),
        isFalse,
      );
      expect(File('${tempDir.path}/build/pubspec.yaml').existsSync(), isFalse);
    }, timeout: const Timeout(Duration(minutes: 2)));
  });
}
