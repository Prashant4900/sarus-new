import 'dart:io';

import 'package:sarus_cli/sarus_cli.dart';
import 'package:test/test.dart';

void main() {
  group('SarusCommandRunner', () {
    late StringBuffer stdoutBuffer;
    late StringBuffer stderrBuffer;
    late SarusCommandRunner runner;

    setUp(() {
      stdoutBuffer = StringBuffer();
      stderrBuffer = StringBuffer();
      runner = SarusCommandRunner(
        stdoutSink: stdoutBuffer,
        stderrSink: stderrBuffer,
      );
    });

    test('prints CLI version matching pubspec.yaml', () async {
      final pubspec = File('pubspec.yaml').readAsStringSync();
      final match = RegExp(
        r'^version:\s*(\S+)',
        multiLine: true,
      ).firstMatch(pubspec);
      expect(match, isNotNull);
      final pubspecVersion = match!.group(1)!;
      expect(cliVersion, pubspecVersion);

      final code = await runner.run(['--version']);
      expect(code, 0);
      expect(stdoutBuffer.toString().trim(), 'sarus version: $pubspecVersion');
      expect(stderrBuffer.toString(), isEmpty);
    });

    test('prints Dart SDK info with --version --verbose', () async {
      final code = await runner.run(['--version', '--verbose']);
      expect(code, 0);
      final output = stdoutBuffer.toString();
      expect(output, contains('sarus version: $cliVersion'));
      expect(output, contains('Dart SDK:'));
    });

    test('lists available commands on --help', () async {
      final code = await runner.run(['--help']);
      expect(code, 0);
      final output = stdoutBuffer.toString();
      expect(output, contains('create'));
      expect(output, contains('dev'));
      expect(output, contains('build'));
      expect(output, contains('gen-env'));
      expect(output, contains('module'));
      expect(runner.commands.containsKey('serve'), isFalse);
    });

    test(
      'scaffolds simple starter project and validates create inputs',
      () async {
        final missingCode = await runner.run(['create']);
        expect(missingCode, 64);
        expect(
          stderrBuffer.toString(),
          contains('Missing required project name.'),
        );

        stderrBuffer.clear();
        final invalidCode = await runner.run(['create', 'My-App']);
        expect(invalidCode, 64);
        expect(stderrBuffer.toString(), contains('Invalid project name'));

        final tempDir = await Directory.systemTemp.createTemp('sarus_create_');
        addTearDown(() async {
          if (tempDir.existsSync()) {
            await tempDir.delete(recursive: true);
          }
        });

        final outputDir = '${tempDir.path}/my_app';
        stdoutBuffer.clear();
        stderrBuffer.clear();

        final okCode = await runner.run(['create', 'my_app', '-o', outputDir]);
        expect(okCode, 0);
        expect(
          stdoutBuffer.toString(),
          contains('Created Sarus project "my_app" at "$outputDir".'),
        );
        expect(File('$outputDir/pubspec.yaml').existsSync(), isTrue);
        expect(
          File('$outputDir/pubspec.yaml').readAsStringSync(),
          contains('sdk: ^${detectSdkVersion()}'),
        );
        expect(File('$outputDir/analysis_options.yaml').existsSync(), isTrue);
        expect(File('$outputDir/bin/server.dart').existsSync(), isTrue);
        expect(File('$outputDir/lib/main.dart').existsSync(), isTrue);
        expect(
          File('$outputDir/lib/config/app_config.dart').existsSync(),
          isTrue,
        );
        expect(File('$outputDir/lib/gen/env.g.dart').existsSync(), isTrue);
        expect(File('$outputDir/.env.example').existsSync(), isTrue);
        expect(File('$outputDir/test/server_test.dart').existsSync(), isTrue);
        expect(Directory('$outputDir/lib/auth').existsSync(), isFalse);
        expect(
          File('$outputDir/bin/server.dart').readAsStringSync(),
          contains("import 'package:my_app/main.dart';"),
        );
        expect(
          File('$outputDir/lib/main.dart').readAsStringSync(),
          contains("'message': 'Hello from Sarus!'"),
        );

        stderrBuffer.clear();
        final existsCode = await runner.run([
          'create',
          'my_app',
          '-o',
          outputDir,
        ]);
        expect(existsCode, 64);
        expect(stderrBuffer.toString(), contains('already exists'));
      },
    );

    test('detects system Dart SDK version for project template', () {
      expect(detectSdkVersion('3.15.2 (stable) on "linux_x64"'), '3.15.2');
      expect(detectSdkVersion('unexpected'), '3.14.3');

      final files = buildProjectTemplate('custom_app', sdkVersion: '3.16.0');
      expect(files['pubspec.yaml'], contains('sdk: ^3.16.0'));
    });

    test('runs dummy dev and build commands', () async {
      expect(await runner.run(['dev', '--port', '3000']), 0);
      expect(
        stdoutBuffer.toString(),
        contains(
          '[dummy] Would start Sarus dev server for "bin/server.dart" '
          'on port 3000.',
        ),
      );

      stdoutBuffer.clear();
      expect(await runner.run(['build', '--output', 'dist/app']), 0);
      expect(
        stdoutBuffer.toString(),
        contains('[dummy] Would build production server to "dist/app".'),
      );
    });

    test('returns exit code 64 for unknown commands', () async {
      final code = await runner.run(['unknown']);
      expect(code, 64);
      expect(stderrBuffer.toString(), contains('Could not find a command'));
    });
  });
}
