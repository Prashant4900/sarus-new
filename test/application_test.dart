import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:sarus/sarus.dart';
import 'package:test/test.dart';

Future<(int, String, HttpHeaders)> _request(
  String method,
  int port,
  String path, {
  Map<String, String>? headers,
}) async {
  final client = HttpClient()..findProxy = (_) => 'DIRECT';
  try {
    final request = await client.open(method, '127.0.0.1', port, path);
    headers?.forEach(request.headers.set);
    final response = await request.close();
    final body = await utf8.decodeStream(response);
    return (response.statusCode, body, response.headers);
  } finally {
    client.close(force: true);
  }
}

class _DefaultApp extends SarusApplication;

class _RoutedApp extends SarusApplication {
  new({this.corsConfig, this.customOnError});

  final CorsConfig? corsConfig;
  final FutureOr<Response> Function(Request, Object, StackTrace)? customOnError;
  bool setupCalled = false;

  @override
  bool get logRequests => false;

  @override
  CorsConfig? get cors => corsConfig;

  @override
  Future<void> setup() async {
    setupCalled = true;
  }

  @override
  FutureOr<Response> onError(
    Request request,
    Object error,
    StackTrace stackTrace,
  ) {
    final handler = customOnError;
    if (handler != null) {
      return handler(request, error, stackTrace);
    }
    return super.onError(request, error, stackTrace);
  }

  @override
  List<SarusMiddleware> get middlewares => [
    SarusMiddleware.inline((request, next) async {
      final response = await next(request);
      return response.copyWith(headers: {'X-Middleware': 'ran'});
    }),
  ];

  @override
  void routes(SarusRouter router) {
    router
      ..get('/', (_) => Response.text('home'))
      ..post(
        '/items',
        (_) => Response.json({'created': true}, statusCode: 201),
      )
      ..options('/custom-options', (_) => Response.text('custom-opt'))
      ..get('/boom', (_) => throw StateError('unexpected crash'));
  }
}

void main() {
  group('SarusApplication', () {
    test('serves built-in /health and 404 fallback', () async {
      final app = _DefaultApp();
      expect(app.isRunning, isFalse);

      final server = await app.start(
        host: InternetAddress.loopbackIPv4,
        port: 0,
      );
      expect(app.isRunning, isTrue);
      expect(app.boundPort, server.port);

      final (healthStatus, healthBody, healthHeaders) = await _request(
        'GET',
        app.boundPort,
        '/health',
      );
      expect(healthStatus, HttpStatus.ok);
      expect(jsonDecode(healthBody), {'status': 'ok'});
      expect(healthHeaders.value('Access-Control-Allow-Origin'), isNull);

      final (missingStatus, missingBody, _) = await _request(
        'GET',
        app.boundPort,
        '/missing',
      );
      expect(missingStatus, HttpStatus.notFound);
      expect(jsonDecode(missingBody), {'error': 'Not Found'});

      await app.stop();
      expect(app.isRunning, isFalse);
    });

    test('runs setup, router, CORS, and prevents double start', () async {
      final app = _RoutedApp(
        corsConfig: const CorsConfig(allowedOrigins: ['https://example.com']),
      );
      await app.start(host: InternetAddress.loopbackIPv4, port: 0);
      addTearDown(app.stop);

      expect(app.setupCalled, isTrue);
      await expectLater(() => app.start(port: 0), throwsStateError);

      final (homeStatus, homeBody, homeHeaders) = await _request(
        'GET',
        app.boundPort,
        '/',
      );
      expect(homeStatus, HttpStatus.ok);
      expect(homeBody, 'home');
      expect(
        homeHeaders.value('Access-Control-Allow-Origin'),
        'https://example.com',
      );

      final (postStatus, postBody, _) = await _request(
        'POST',
        app.boundPort,
        '/items',
      );
      expect(postStatus, HttpStatus.created);
      expect(jsonDecode(postBody), {'created': true});

      final (optionsStatus, _, optionsHeaders) = await _request(
        'OPTIONS',
        app.boundPort,
        '/items',
      );
      expect(optionsStatus, HttpStatus.noContent);
      expect(
        optionsHeaders.value('Access-Control-Allow-Origin'),
        'https://example.com',
      );
    });

    test(
      'enforces multi-origin CORS, explicit OPTIONS, and custom onError',
      () async {
        final app = _RoutedApp(
          corsConfig: const CorsConfig(
            allowedOrigins: ['https://a.example.com', 'https://b.example.com'],
            exposedHeaders: ['X-Middleware'],
            allowCredentials: true,
            maxAge: Duration(hours: 1),
          ),
          customOnError: (req, error, _) => Response.json({
            'customError': '$error',
            'path': req.uri.path,
          }, statusCode: HttpStatus.internalServerError),
        );
        await app.start(host: InternetAddress.loopbackIPv4, port: 0);
        addTearDown(app.stop);

        final (okStatus, _, okHeaders) = await _request(
          'OPTIONS',
          app.boundPort,
          '/items',
          headers: {'Origin': 'https://b.example.com'},
        );
        expect(okStatus, HttpStatus.noContent);
        expect(okHeaders.value('x-middleware'), 'ran');
        expect(
          okHeaders.value('access-control-allow-origin'),
          'https://b.example.com',
        );
        expect(okHeaders.value('access-control-allow-credentials'), 'true');
        expect(okHeaders.value('access-control-max-age'), '3600');
        expect(okHeaders.value('vary'), contains('Origin'));

        final (_, _, blockedHeaders) = await _request(
          'GET',
          app.boundPort,
          '/',
          headers: {'Origin': 'https://evil.example.com'},
        );
        expect(blockedHeaders.value('access-control-allow-origin'), isNull);
        expect(blockedHeaders.value('vary'), contains('Origin'));

        final (_, _, noOriginHeaders) = await _request(
          'GET',
          app.boundPort,
          '/',
        );
        expect(noOriginHeaders.value('access-control-allow-origin'), isNull);

        final (optStatus, optBody, _) = await _request(
          'OPTIONS',
          app.boundPort,
          '/custom-options',
          headers: {'Origin': 'https://a.example.com'},
        );
        expect(optStatus, HttpStatus.ok);
        expect(optBody, 'custom-opt');

        final (errStatus, errBody, errHeaders) = await _request(
          'GET',
          app.boundPort,
          '/boom',
          headers: {'Origin': 'https://a.example.com'},
        );
        expect(errStatus, HttpStatus.internalServerError);
        expect(jsonDecode(errBody), {
          'customError': 'Bad state: unexpected crash',
          'path': '/boom',
        });
        expect(
          errHeaders.value('access-control-allow-origin'),
          'https://a.example.com',
        );
      },
    );
  });
}
