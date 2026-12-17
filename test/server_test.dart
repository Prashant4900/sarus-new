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

void main() {
  group('SarusServer', () {
    test('serves default routes and shuts down cleanly', () async {
      final server = SarusServer(port: 0);
      expect(server.isRunning, isFalse);

      await server.start();
      expect(server.isRunning, isTrue);
      expect(server.port, greaterThan(0));

      final (rootStatus, rootBody) = await _get(server.port, '/');
      expect(rootStatus, HttpStatus.ok);
      expect(rootBody, 'Hello from Sarus!');

      final (healthStatus, healthBody) = await _get(server.port, '/health');
      expect(healthStatus, HttpStatus.ok);
      expect(jsonDecode(healthBody), {'status': 'ok'});

      final (missingStatus, missingBody) = await _get(server.port, '/missing');
      expect(missingStatus, HttpStatus.notFound);
      expect(jsonDecode(missingBody), {'error': 'Not Found'});

      await server.stop();
      expect(server.isRunning, isFalse);
    });

    test('supports custom handler and isolates unhandled errors', () async {
      final errorLogs = StringBuffer();
      final server = SarusServer(
        port: 0,
        logger: SarusLogger(includeTimestamp: false, stderrSink: errorLogs),
        handler: (request) async {
          if (request.uri.path == '/boom') {
            throw StateError('boom');
          }
          request.response
            ..statusCode = HttpStatus.ok
            ..write('custom:${request.uri.path}');
          await request.response.close();
        },
      );

      await server.start();
      addTearDown(server.stop);

      final (boomStatus, boomBody) = await _get(server.port, '/boom');
      expect(boomStatus, HttpStatus.internalServerError);
      expect(jsonDecode(boomBody), {'error': 'Internal Server Error'});
      expect(
        errorLogs.toString(),
        contains('Unhandled error handling GET /boom'),
      );

      final (okStatus, okBody) = await _get(server.port, '/ping');
      expect(okStatus, HttpStatus.ok);
      expect(okBody, 'custom:/ping');
    });
  });
}
