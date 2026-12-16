import 'dart:convert';
import 'dart:io';

import 'package:example/main.dart';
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

void main() {
  group('example server', () {
    test('responds to /, /health, and 404 fallback', () async {
      final server = SarusServer(port: 0, handler: handleRequest);
      await server.start();
      addTearDown(server.stop);

      final (rootStatus, rootBody) = await _get(server.port, '/');
      expect(rootStatus, HttpStatus.ok);
      expect(jsonDecode(rootBody), {'message': 'Hello from Sarus!'});

      final (healthStatus, healthBody) = await _get(server.port, '/health');
      expect(healthStatus, HttpStatus.ok);
      expect(jsonDecode(healthBody), {'status': 'ok'});

      final (missingStatus, missingBody) = await _get(server.port, '/missing');
      expect(missingStatus, HttpStatus.notFound);
      expect(jsonDecode(missingBody), {'error': 'Not Found'});
    });
  });
}
