import 'dart:convert';
import 'dart:io';

import 'package:sarus/sarus.dart';
import 'package:test/test.dart';

Future<(int, String)> _get(int port, String path) async {
  final client = HttpClient()..findProxy = (_) => 'DIRECT';
  try {
    final request = await client.get('127.0.0.1', port, path);
    final response = await request.close();
    final body = await utf8.decodeStream(response);
    return (response.statusCode, body);
  } finally {
    client.close(force: true);
  }
}

class _DefaultApp extends SarusApplication;

class _CustomApp extends SarusApplication {
  bool setupCalled = false;

  @override
  Future<void> setup() async {
    setupCalled = true;
  }

  @override
  Future<void> handleRequest(HttpRequest request) async {
    request.response
      ..statusCode = HttpStatus.ok
      ..write('custom:${request.uri.path}');
    await request.response.close();
  }
}

void main() {
  group('SarusApplication', () {
    test('serves default routes and stops cleanly', () async {
      final app = _DefaultApp();
      expect(app.isRunning, isFalse);

      final server = await app.start(
        host: InternetAddress.loopbackIPv4,
        port: 0,
      );
      expect(app.isRunning, isTrue);
      expect(app.boundPort, server.port);

      final (rootStatus, rootBody) = await _get(app.boundPort, '/');
      expect(rootStatus, HttpStatus.ok);
      expect(rootBody, 'Hello from Sarus!');

      final (healthStatus, healthBody) = await _get(app.boundPort, '/health');
      expect(healthStatus, HttpStatus.ok);
      expect(jsonDecode(healthBody), {'status': 'ok'});

      await app.stop();
      expect(app.isRunning, isFalse);
    });

    test('runs setup, custom handler, and prevents double start', () async {
      final app = _CustomApp();
      await app.start(host: InternetAddress.loopbackIPv4, port: 0);
      addTearDown(app.stop);

      expect(app.setupCalled, isTrue);
      await expectLater(() => app.start(port: 0), throwsStateError);

      final (status, body) = await _get(app.boundPort, '/hello');
      expect(status, HttpStatus.ok);
      expect(body, 'custom:/hello');
    });
  });
}
