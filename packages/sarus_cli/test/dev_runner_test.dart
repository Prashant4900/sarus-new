import 'dart:async';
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

Future<String> _pollHttpGet(
  int port, {
  required bool Function(String body) until,
  Duration timeout = const Duration(seconds: 15),
}) async {
  final deadline = DateTime.now().add(timeout);
  final client = HttpClient()..findProxy = (_) => 'DIRECT';

  try {
    while (DateTime.now().isBefore(deadline)) {
      try {
        final request = await client.get('127.0.0.1', port, '/');
        final response = await request.close();
        final body = await utf8.decodeStream(response);
        if (response.statusCode == HttpStatus.ok && until(body)) {
          return body;
        }
      } on SocketException {
        // Server is restarting; retry until deadline.
      } on HttpException {
        // Server closed connection during restart; retry.
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    throw TimeoutException('Timed out waiting for response on port $port.');
  } finally {
    client.close(force: true);
  }
}

void main() {
  group('shouldTriggerRestart', () {
    test('matches Dart, sarus.yaml, pubspec.yaml, and .env files', () {
      expect(shouldTriggerRestart('lib/main.dart'), isTrue);
      expect(shouldTriggerRestart('bin/server.dart'), isTrue);
      expect(shouldTriggerRestart('sarus.yaml'), isTrue);
      expect(shouldTriggerRestart('pubspec.yaml'), isTrue);
      expect(shouldTriggerRestart('.env'), isTrue);
      expect(shouldTriggerRestart('.env.staging'), isTrue);
      expect(shouldTriggerRestart('assets/data/users.json'), isTrue);
      expect(
        shouldTriggerRestart(
          'lib/temp.tmp',
          destination: 'lib/auth/router.dart',
        ),
        isTrue,
      );
    });

    test('ignores tooling dirs, .env.example, and non-watched files', () {
      expect(shouldTriggerRestart('.dart_tool/package_config.json'), isFalse);
      expect(shouldTriggerRestart('.dart_tool/generated.dart'), isFalse);
      expect(shouldTriggerRestart('.git/index'), isFalse);
      expect(shouldTriggerRestart('build/output.dart'), isFalse);
      expect(shouldTriggerRestart('.env.example'), isFalse);
      expect(shouldTriggerRestart('README.md'), isFalse);
      expect(shouldTriggerRestart('pubspec.lock'), isFalse);
    });
  });

  group('DevRunner', () {
    test(
      'restarts on file change, resets state, and recovers from errors',
      () async {
        final tempDir = await Directory.systemTemp.createTemp('sarus_dev_');
        addTearDown(() async {
          if (tempDir.existsSync()) {
            await tempDir.delete(recursive: true);
          }
        });

        await File('${tempDir.path}/pubspec.yaml').writeAsString('''
name: dev_smoke
environment:
  sdk: ^3.14.3

sarus:
  env:
    variables:
      PORT:
        type: int
        default: 8080
''');

        final serverFile = File('${tempDir.path}/server.dart');
        await serverFile.writeAsString(r'''
import 'dart:async';
import 'dart:io';

var counter = 0;

Future<void> main() async {
  final port = int.parse(Platform.environment['PORT']!);
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
  ProcessSignal.sigint.watch().listen((_) async {
    await server.close(force: true);
    exit(0);
  });
  await for (final request in server) {
    counter++;
    request.response
      ..statusCode = HttpStatus.ok
      ..write('v1:$counter');
    await request.response.close();
  }
}
''');

        final port = await _reserveEphemeralPort();
        final logs = StringBuffer();
        var restartCount = 0;

        final runner = DevRunner(
          workingDirectory: tempDir.path,
          target: 'server.dart',
          port: port,
          debounceDuration: const Duration(milliseconds: 100),
          onRestart: () => restartCount++,
          stdoutSink: logs,
          stderrSink: logs,
        );

        await runner.start();
        addTearDown(runner.stop);

        expect(runner.isRunning, isTrue);
        expect(
          File('${tempDir.path}/${EnvGenerator.generatedDartPath}')
              .existsSync(),
          isTrue,
        );
        expect(
          await _pollHttpGet(port, until: (body) => body == 'v1:1'),
          'v1:1',
        );
        expect(
          await _pollHttpGet(port, until: (body) => body == 'v1:2'),
          'v1:2',
        );

        // Save broken code first: DevRunner must stay alive and recover on fix.
        await serverFile.writeAsString('broken dart syntax {{{');
        final errorDeadline = DateTime.now().add(const Duration(seconds: 10));
        while (!logs.toString().contains('Waiting for file changes...') &&
            DateTime.now().isBefore(errorDeadline)) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
        expect(logs.toString(), contains('Waiting for file changes...'));
        expect(runner.isRunning, isTrue);

        // Fix code: server restarts and resets counter back to 1.
        await serverFile.writeAsString(r'''
import 'dart:async';
import 'dart:io';

var counter = 0;

Future<void> main() async {
  final port = int.parse(Platform.environment['PORT']!);
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
  ProcessSignal.sigint.watch().listen((_) async {
    await server.close(force: true);
    exit(0);
  });
  await for (final request in server) {
    counter++;
    request.response
      ..statusCode = HttpStatus.ok
      ..write('v2:$counter');
    await request.response.close();
  }
}
''');

        expect(
          await _pollHttpGet(port, until: (body) => body.startsWith('v2:')),
          'v2:1',
        );
        expect(restartCount, greaterThanOrEqualTo(3));

        await runner.stop();
        expect(runner.isRunning, isFalse);
      },
    );
  });
}
