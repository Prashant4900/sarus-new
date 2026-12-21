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
  String path, {
  Map<String, String>? headers,
  String? body,
}) async {
  final client = HttpClient()..findProxy = (_) => 'DIRECT';
  try {
    final request = await client.open(method, '127.0.0.1', port, path);
    headers?.forEach(request.headers.set);
    if (body != null) {
      request.write(body);
    }
    final response = await request.close();
    final responseBody = await utf8.decodeStream(response);
    return (response.statusCode, responseBody, response.headers);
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

  group('example App (in-memory)', () {
    test(
      'handles routes, auth middleware, CORS, and errors via SarusTestClient',
      () async {
        final app = App(
          config: AppConfig(env: AppEnv.fromMap({'APP_ENV': 'test'})),
        );
        final client = SarusTestClient(app);

        final rootRes = await client.get('/');
        expect(app.isRunning, isFalse);
        expect(rootRes.statusCode, HttpStatus.ok);
        expect(
          rootRes.headers['access-control-allow-origin']?.firstOrNull,
          '*',
        );
        expect(await rootRes.readAsJson(), {
          'message': 'Hello from Sarus!',
          'env': 'test',
        });

        final healthRes = await client.get('/health');
        expect(healthRes.statusCode, HttpStatus.ok);
        expect(await healthRes.readAsJson(), {'status': 'ok'});

        final loginRes = await client.post(
          '/auth/login',
          json: {'email': 'dev@sarus.dev'},
        );
        expect(loginRes.statusCode, HttpStatus.ok);
        expect(await loginRes.readAsJson(), {
          'token': 'dev-token',
          'email': 'dev@sarus.dev',
        });

        final unauthRes = await client.get('/auth/me');
        expect(unauthRes.statusCode, HttpStatus.unauthorized);
        expect(await unauthRes.readAsJson(), {
          'error': 'Missing or invalid bearer token.',
        });

        final meRes = await client.get(
          '/auth/me',
          headers: {HttpHeaders.authorizationHeader: 'Bearer dev-token'},
        );
        expect(meRes.statusCode, HttpStatus.ok);
        expect(await meRes.readAsJson(), {'user': 'demo-user'});

        final meDeleteRes = await client.delete(
          '/auth/me',
          headers: {HttpHeaders.authorizationHeader: 'Bearer dev-token'},
        );
        expect(meDeleteRes.statusCode, HttpStatus.methodNotAllowed);

        final optionsRes = await client.options('/');
        expect(optionsRes.statusCode, HttpStatus.noContent);
        expect(
          optionsRes.headers['access-control-allow-origin']?.firstOrNull,
          '*',
        );

        final missingRes = await client.get('/missing');
        expect(missingRes.statusCode, HttpStatus.notFound);
        expect(await missingRes.readAsJson(), {'error': 'Not Found'});
      },
    );
  });

  group('example App (HTTP)', () {
    test(
      'serves root, auth router/controller/endpoint, CORS, and errors',
      () async {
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

        // AuthController POST /auth/login
        final (loginStatus, loginBody, _) = await _request(
          'POST',
          app.boundPort,
          '/auth/login',
          body: '{"email":"dev@sarus.dev"}',
        );
        expect(loginStatus, HttpStatus.ok);
        expect(jsonDecode(loginBody), {
          'token': 'dev-token',
          'email': 'dev@sarus.dev',
        });

        // MeEndpoint protected by AuthMiddleware
        final (unauthStatus, unauthBody, _) = await _request(
          'GET',
          app.boundPort,
          '/auth/me',
        );
        expect(unauthStatus, HttpStatus.unauthorized);
        expect(jsonDecode(unauthBody), {
          'error': 'Missing or invalid bearer token.',
        });

        final (meStatus, meBody, _) = await _request(
          'GET',
          app.boundPort,
          '/auth/me',
          headers: {HttpHeaders.authorizationHeader: 'Bearer dev-token'},
        );
        expect(meStatus, HttpStatus.ok);
        expect(jsonDecode(meBody), {'user': 'demo-user'});

        final (meDeleteStatus, _, _) = await _request(
          'DELETE',
          app.boundPort,
          '/auth/me',
          headers: {HttpHeaders.authorizationHeader: 'Bearer dev-token'},
        );
        expect(meDeleteStatus, HttpStatus.methodNotAllowed);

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
      },
    );
  });
}
