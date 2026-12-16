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
      expect(output, contains('gen'));
      expect(output, contains('serve'));
    });

    test('runs dummy create command and validates missing name', () async {
      final failCode = await runner.run(['create']);
      expect(failCode, 64);
      expect(
        stderrBuffer.toString(),
        contains('Missing required project name.'),
      );

      stdoutBuffer.clear();
      stderrBuffer.clear();

      final okCode = await runner.run(['create', 'my_app']);
      expect(okCode, 0);
      expect(
        stdoutBuffer.toString(),
        contains('[dummy] Would create Sarus project "my_app" at "my_app".'),
      );
    });

    test('runs dummy dev, build, and serve commands', () async {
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

      stdoutBuffer.clear();
      expect(await runner.run(['serve', '--port', '9090']), 0);
      expect(
        stdoutBuffer.toString(),
        contains('[dummy] Would start Sarus server on port 9090.'),
      );
    });

    test('returns exit code 64 for unknown commands', () async {
      final code = await runner.run(['unknown']);
      expect(code, 64);
      expect(stderrBuffer.toString(), contains('Could not find a command'));
    });
  });
}
