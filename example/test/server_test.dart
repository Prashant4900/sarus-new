import 'dart:convert';
import 'dart:io';

import 'package:example/config/app_config.dart';
import 'package:example/gen/env.g.dart';
import 'package:example/main.dart';
import 'package:sarus/sarus.dart';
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
  group('AppConfig', () {
    test('uses AppEnv defaults without hardcoded values', () {
      final config = AppConfig(env: AppEnv.fromMap({}));
      expect(config.env.appEnv, 'development');
      expect(config.host, '0.0.0.0');
      expect(config.port, 8080);
      expect(config.cors.allowedOrigins, ['*']);
      expect(config.isProduction, isFalse);
    });

    test('loads only allowlisted fields via generated AppEnv', () {
      final env = AppEnv.fromMap({
        'APP_ENV': 'production',
        'HOST': '127.0.0.1',
        'PORT': '9090',
        'CORS_ORIGINS': 'https://app.example.com, https://admin.example.com',
        'EXTRA_SYSTEM_VAR': 'ignored',
      });

      final config = AppConfig(env: env);

      expect(config, isA<SarusConfig>());
      expect(config.cors, isA<SarusConfig>());
      expect(config.env.appEnv, 'production');
      expect(config.isProduction, isTrue);
      expect(config.host, '127.0.0.1');
      expect(config.port, 9090);
      expect(config.cors.allowedOrigins, [
        'https://app.example.com',
        'https://admin.example.com',
      ]);
    });
  });

  group('example App', () {
    test('serves routes, CORS headers, preflight, and 404 fallback', () async {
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
