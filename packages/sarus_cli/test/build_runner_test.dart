import 'dart:convert';
import 'dart:io';

import 'package:sarus_cli/sarus_cli.dart';
import 'package:test/test.dart';

Future<int> _reserveEphemeralPort() async {
  final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final port = socket.port;
  await socket.close();
  return port;
}

Future<void> _createMinimalProject(
  Directory dir, {
  bool withPackageConfig = true,
  String serverSource = '''
import 'dart:io';

Future<void> main() async {
  final port = int.parse(Platform.environment['PORT'] ?? '8080');
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
  await for (final request in server) {
    if (request.uri.path == '/health') {
      request.response
        ..statusCode = HttpStatus.ok
        ..write('ok');
    } else {
      request.response
        ..statusCode = HttpStatus.ok
        ..write('built');
    }
    await request.response.close();
  }
}
''',
}) async {
  await File('${dir.path}/pubspec.yaml').writeAsString('''
name: build_smoke
environment:
  sdk: ^3.14.3
''');
  final entry = File('${dir.path}/bin/server.dart');
  await entry.parent.create(recursive: true);
  await entry.writeAsString(serverSource);

  if (withPackageConfig) {
    final pkgConfig = File('${dir.path}/.dart_tool/package_config.json');
    await pkgConfig.parent.create(recursive: true);
    await pkgConfig.writeAsString(
      '{"configVersion":2,"packages":[],"generated":"2026-01-01T00:00:00Z"}',
    );
  }
}

void main() {
  group('Docker templates', () {
    test('generates multi-stage production Dockerfile and .dockerignore', () {
      final dockerfile = buildDockerfile(target: 'bin/api.dart', port: 9090);
      expect(dockerfile, contains('FROM dart:stable AS build'));
      expect(
        dockerfile,
        contains('dart compile exe bin/api.dart -o /app/build/server'),
      );
      expect(dockerfile, contains('FROM debian:bookworm-slim'));
      expect(dockerfile, contains('USER sarus'));
      expect(dockerfile, contains('ENV APP_ENV=production'));
      expect(dockerfile, contains('HOST=0.0.0.0'));
      expect(dockerfile, contains('PORT=9090'));
      expect(dockerfile, contains('HEALTHCHECK'));
      expect(dockerfile, contains('/health'));
      expect(dockerfile, contains('CMD ["/app/server"]'));

      final ignore = buildDockerignore();
      expect(ignore, contains('.dart_tool/'));
      expect(ignore, contains('.env'));
      expect(ignore, contains('!.env.example'));
      expect(ignore, contains('build/'));
      expect(ignore, contains('.git/'));
    });
  });

  group('BuildRunner', () {
    test('builds compile exe and docker build arguments accurately', () {
      final runner = BuildRunner(
        target: 'bin/api.dart',
        output: 'dist/api',
        targetOs: 'linux',
        targetArch: 'x64',
        verbosity: 'info',
        debugInfoPath: 'dist/api.debug',
        defines: const ['ENV=prod', 'LOG_JSON=true'],
      );

      expect(runner.buildCompileArgs(), [
        'compile',
        'exe',
        'bin/api.dart',
        '-o',
        'dist/api',
        '--verbosity=info',
        '--target-os=linux',
        '--target-arch=x64',
        '--save-debugging-info=dist/api.debug',
        '-DENV=prod',
        '-DLOG_JSON=true',
      ]);

      expect(runner.buildDockerBuildArgs('sarus-api:v1'), [
        'build',
        '--platform',
        'linux/amd64',
        '-t',
        'sarus-api:v1',
        '.',
      ]);
    });

    test(
      'auto-runs pub get when missing, runs analyze, and creates Docker files',
      () async {
        final tempDir = await Directory.systemTemp.createTemp('sarus_build_');
        addTearDown(() => tempDir.delete(recursive: true));
        await _createMinimalProject(tempDir, withPackageConfig: false);

        final invocations = <(String, List<String>)>[];
        final stdoutBuffer = StringBuffer();
        final stderrBuffer = StringBuffer();

        final runner = BuildRunner(
          workingDirectory: tempDir.path,
          targetOs: 'linux',
          targetArch: 'arm64',
          analyze: true,
          docker: true,
          imageTag: 'my-app:latest',
          stdoutSink: stdoutBuffer,
          stderrSink: stderrBuffer,
          dartExecutable: 'dart',
          processRunner: (executable, args, {workingDirectory, environment}) {
            invocations.add((executable, args));
            if (args.length >= 2 && args[0] == 'compile' && args[1] == 'exe') {
              File('$workingDirectory/build/server')
                  .writeAsBytesSync(List<int>.filled(2048, 0));
            }
            return Future.syncValue(ProcessResult(0, 0, '', ''));
          },
        );

        final result = await runner.run();

        const expectedCompile =
            'dart compile exe bin/server.dart -o build/server '
            '--verbosity=warning --target-os=linux --target-arch=arm64';
        expect(
          invocations.map((entry) => '${entry.$1} ${entry.$2.join(' ')}'),
          [
            'dart pub get',
            'dart analyze --fatal-infos',
            expectedCompile,
            'docker build --platform linux/arm64 -t my-app:latest .',
          ],
        );

        expect(result.outputPath, 'build/server');
        expect(result.binarySizeBytes, 2048);
        expect(
          result.generatedDockerFiles,
          unorderedEquals(['Dockerfile', '.dockerignore']),
        );
        expect(result.imageTag, 'my-app:latest');
        expect(File('${tempDir.path}/Dockerfile').existsSync(), isTrue);
        expect(File('${tempDir.path}/.dockerignore').existsSync(), isTrue);
        expect(stdoutBuffer.toString(), contains('2.0 KB'));
        expect(stderrBuffer.toString(), isEmpty);

        // Second run without --force preserves existing Docker files.
        stdoutBuffer.clear();
        await File('${tempDir.path}/Dockerfile').writeAsString('CUSTOM');
        final second = await BuildRunner(
          workingDirectory: tempDir.path,
          docker: true,
          runPubGet: false,
          stdoutSink: stdoutBuffer,
          stderrSink: stderrBuffer,
          dartExecutable: 'dart',
          processRunner: (_, _, {workingDirectory, environment}) async {
            return ProcessResult(0, 0, '', '');
          },
        ).run();
        expect(second.generatedDockerFiles, isEmpty);
        expect(File('${tempDir.path}/Dockerfile').readAsStringSync(), 'CUSTOM');
        expect(
          stdoutBuffer.toString(),
          contains('Keeping existing Dockerfile, .dockerignore'),
        );
      },
    );

    test(
      'propagates compile failures and missing docker CLI cleanly',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'sarus_build_err_',
        );
        addTearDown(() => tempDir.delete(recursive: true));
        await _createMinimalProject(tempDir);

        final compileFailRunner = BuildRunner(
          workingDirectory: tempDir.path,
          stdoutSink: StringBuffer(),
          stderrSink: StringBuffer(),
          processRunner: (_, _, {workingDirectory, environment}) async {
            return ProcessResult(0, 2, '', 'Compile error');
          },
        );
        await expectLater(
          compileFailRunner.run,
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

        final missingDockerRunner = BuildRunner(
          workingDirectory: tempDir.path,
          imageTag: 'app:latest',
          stdoutSink: StringBuffer(),
          stderrSink: StringBuffer(),
          processRunner:
              (executable, _, {workingDirectory, environment}) async {
                if (executable == 'docker') {
                  throw const ProcessException('docker', [
                    'build',
                  ], 'No such file');
                }
                return ProcessResult(0, 0, '', '');
              },
        );
        await expectLater(
          missingDockerRunner.run,
          throwsA(
            isA<BuildException>().having(
              (e) => e.message,
              'message',
              contains('Unable to run "docker"'),
            ),
          ),
        );
      },
    );

    test(
      'compiles and runs an executable end-to-end with BuildCommand',
      () async {
        final tempDir = await Directory.systemTemp.createTemp('sarus_e2e_');
        addTearDown(() => tempDir.delete(recursive: true));
        await _createMinimalProject(tempDir);

        final stdoutBuffer = StringBuffer();
        final stderrBuffer = StringBuffer();
        final runner = SarusCommandRunner(
          stdoutSink: stdoutBuffer,
          stderrSink: stderrBuffer,
        );

        final exitCode = await runner.run([
          'build',
          '-d',
          tempDir.path,
          '-o',
          'dist/app',
          '--docker',
          '--no-pub',
        ]);
        expect(exitCode, 0);
        expect(stderrBuffer.toString(), isEmpty);

        final binary = File('${tempDir.path}/dist/app');
        expect(binary.existsSync(), isTrue);
        expect(File('${tempDir.path}/Dockerfile').existsSync(), isTrue);
        expect(File('${tempDir.path}/.dockerignore').existsSync(), isTrue);

        final port = await _reserveEphemeralPort();
        final process = await Process.start(
          binary.path,
          const [],
          environment: {'PORT': '$port'},
        );
        addTearDown(() => process.kill(ProcessSignal.sigkill));

        final client = HttpClient()..findProxy = (_) => 'DIRECT';
        addTearDown(() => client.close(force: true));

        String? healthBody;
        final deadline = DateTime.now().add(const Duration(seconds: 5));
        while (DateTime.now().isBefore(deadline)) {
          try {
            final req = await client.get('127.0.0.1', port, '/health');
            final res = await req.close();
            healthBody = await utf8.decodeStream(res);
            if (res.statusCode == HttpStatus.ok) {
              break;
            }
          } on SocketException {
            await Future<void>.delayed(const Duration(milliseconds: 50));
          }
        }
        expect(healthBody, 'ok');
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );
  });
}
