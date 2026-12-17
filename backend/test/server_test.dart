import 'dart:convert';
import 'dart:io';

import 'package:backend/config/app_config.dart';
import 'package:backend/gen/env.g.dart';
import 'package:backend/main.dart';
import 'package:test/test.dart';

Future<(int, String, HttpHeaders)> _request(
  String method,
  int port,
  String path,
) async {
  final client = HttpClient()..findProxy = (_) => 'DIRECT';
  try {
    final request = await client.open(method, '127.0.0.1', port, path);
    final response = await request.close();
    final body = await utf8.decodeStream(response);
    return (response.statusCode, body, response.headers);
  } finally {
    client.close(force: true);
  }
}

void main() {
  group('backend server', () {
    test('responds to /, /health, CORS preflight, and 404', () async {
      final app = App(
        config: AppConfig(env: AppEnv.fromMap({'APP_ENV': 'test'})),
      );
      await app.start(host: InternetAddress.loopbackIPv4, port: 0);
      addTearDown(app.stop);

      final (rootStatus, rootBody, rootHeaders) = await _request(
        'GET',
        app.boundPort,
        '/',
      );
      expect(rootStatus, HttpStatus.ok);
      expect(rootHeaders.value('Access-Control-Allow-Origin'), '*');
      expect(jsonDecode(rootBody), {
        'message': 'Hello from Sarus!',
        'env': 'test',
      });

      final (healthStatus, healthBody, _) = await _request(
        'GET',
        app.boundPort,
        '/health',
      );
      expect(healthStatus, HttpStatus.ok);
      expect(jsonDecode(healthBody), {'status': 'ok'});

      final (optionsStatus, _, optionsHeaders) = await _request(
        'OPTIONS',
        app.boundPort,
        '/',
      );
      expect(optionsStatus, HttpStatus.noContent);
      expect(optionsHeaders.value('Access-Control-Allow-Origin'), '*');

      final (missingStatus, missingBody, _) = await _request(
        'GET',
        app.boundPort,
        '/missing',
      );
      expect(missingStatus, HttpStatus.notFound);
      expect(jsonDecode(missingBody), {'error': 'Not Found'});
    });
  });
}
