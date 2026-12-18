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
  List<int>? body,
}) async {
  final client = HttpClient()
    ..autoUncompress = true
    ..findProxy = (_) => 'DIRECT';
  try {
    final request = await client.open(method, '127.0.0.1', port, path);
    headers?.forEach(request.headers.set);
    if (body != null) {
      request.add(body);
    }
    final response = await request.close();
    final responseBody = await utf8.decodeStream(response);
    return (response.statusCode, responseBody, response.headers);
  } finally {
    client.close(force: true);
  }
}

class _ProductionApp extends SarusApplication {
  @override
  bool get logRequests => false;

  @override
  bool get autoCompress => true;

  @override
  String? get poweredByHeader => 'Sarus';

  @override
  Duration? get idleTimeout => const Duration(seconds: 30);

  @override
  List<SarusMiddleware> get middlewares => [
    const RequestIdMiddleware(),
    const SecurityHeadersMiddleware(
      hstsMaxAge: Duration(days: 365),
      contentSecurityPolicy: "default-src 'self'",
    ),
  ];

  @override
  void routes(SarusRouter router) {
    router
      ..get('/id', (req) => Response.text(req.get<RequestId>().value))
      ..get(
        '/custom-frame',
        (_) => Response.text('ok', headers: {'X-Frame-Options': 'SAMEORIGIN'}),
      )
      ..get(
        '/cors-scoped',
        (_) => Response.text('cors'),
        middlewares: const [
          CorsMiddleware(
            CorsConfig(allowedOrigins: ['https://scoped.example.com']),
          ),
        ],
      )
      ..post(
        '/limited',
        (req) async => Response.text(await req.text()),
        middlewares: [BodyLimitMiddleware(16)],
      )
      ..get('/slow', (_) async {
        await Future<void>.delayed(const Duration(milliseconds: 250));
        return Response.text('too late');
      }, middlewares: [TimeoutMiddleware(const Duration(milliseconds: 40))])
      ..get(
        '/slow-503',
        (_) async {
          await Future<void>.delayed(const Duration(milliseconds: 250));
          return Response.text('too late');
        },
        middlewares: [
          TimeoutMiddleware(
            const Duration(milliseconds: 40),
            statusCode: HttpStatus.serviceUnavailable,
          ),
        ],
      );
  }
}

void main() {
  group('Sarus.parsePort', () {
    test(
      'parses blank, valid, and rejects out-of-range/non-numeric values',
      () {
        expect(Sarus.parsePort(null), isNull);
        expect(Sarus.parsePort('   '), isNull);
        expect(Sarus.parsePort('0'), 0);
        expect(Sarus.parsePort('8080'), 8080);
        expect(Sarus.parsePort('65535'), 65535);
        expect(() => Sarus.parsePort('abc'), throwsFormatException);
        expect(() => Sarus.parsePort('-1'), throwsFormatException);
        expect(() => Sarus.parsePort('70000'), throwsFormatException);
      },
    );
  });

  group('SarusServer production options', () {
    test(
      'supports shared binding, url, connectionsInfo, and grace stop',
      () async {
        final serverA = SarusServer(
          host: InternetAddress.loopbackIPv4,
          port: 0,
          shared: true,
          poweredByHeader: 'Sarus',
        );
        await serverA.start();
        addTearDown(() => serverA.stop(force: true));

        expect(serverA.isSecure, isFalse);
        expect(serverA.url.toString(), 'http://localhost:${serverA.port}');
        expect(serverA.connectionsInfo(), isNotNull);

        final serverB = SarusServer(
          host: InternetAddress.loopbackIPv4,
          port: serverA.port,
          shared: true,
        );
        await serverB.start();
        addTearDown(() => serverB.stop(force: true));

        // Graceful shutdown with grace timeout forces stuck handler to close.
        final holdCompleter = Completer<void>();
        final stuck = SarusServer(
          host: InternetAddress.loopbackIPv4,
          port: 0,
          handler: (req) async {
            await holdCompleter.future;
            await req.response.close();
          },
        );
        await stuck.start();

        final client = HttpClient()..findProxy = (_) => 'DIRECT';
        final reqFuture = client
            .get('127.0.0.1', stuck.port, '/hang')
            .then((r) => r.close())
            .catchError((Object _) => throw StateError('closed'));
        unawaited(reqFuture.then((_) {}, onError: (_) {}));

        await Future<void>.delayed(const Duration(milliseconds: 50));
        final stopwatch = Stopwatch()..start();
        await stuck.stop(grace: const Duration(milliseconds: 100));
        stopwatch.stop();
        expect(stopwatch.elapsedMilliseconds, lessThan(2000));
        holdCompleter.complete();
        client.close(force: true);
      },
    );

    test('sets https url scheme when securityContext is configured', () {
      final server = SarusServer(
        host: '127.0.0.1',
        port: 8443,
        securityContext: SecurityContext(),
      );
      expect(server.isSecure, isTrue);
      expect(server.url.toString(), 'https://127.0.0.1:8443');
    });

    test('isolates stray async errors inside guarded zone', () async {
      final errLogs = StringBuffer();
      final server = SarusServer(
        port: 0,
        logger: SarusLogger(includeTimestamp: false, stderrSink: errLogs),
        handler: (req) async {
          unawaited(Future<void>.error(StateError('stray-async-boom')));
          req.response
            ..statusCode = HttpStatus.ok
            ..write('survived');
          await req.response.close();
        },
      );
      await server.start();
      addTearDown(server.stop);

      final (status, body, _) = await _request('GET', server.port, '/');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(status, HttpStatus.ok);
      expect(body, 'survived');
      expect(errLogs.toString(), contains('stray-async-boom'));
    });
  });

  group('Built-in production middlewares', () {
    test('applies requestId, security, cors, limit, and timeout', () async {
      final app = _ProductionApp();
      await app.start(host: InternetAddress.loopbackIPv4, port: 0);
      addTearDown(app.stop);

      // Generated Request-Id + security headers + X-Powered-By.
      final (idStatus, idBody, idHeaders) = await _request(
        'GET',
        app.boundPort,
        '/id',
      );
      final uuidV4 = RegExp(
        '^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-'
        r'[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
      );
      expect(idStatus, HttpStatus.ok);
      expect(idBody, matches(uuidV4));
      expect(idHeaders.value('x-request-id'), idBody);
      expect(idHeaders.value('x-powered-by'), 'Sarus');
      expect(idHeaders.value('x-content-type-options'), 'nosniff');
      expect(idHeaders.value('x-frame-options'), 'DENY');
      expect(idHeaders.value('x-xss-protection'), '0');
      expect(
        idHeaders.value('referrer-policy'),
        'strict-origin-when-cross-origin',
      );
      expect(
        idHeaders.value('strict-transport-security'),
        'max-age=31536000; includeSubDomains',
      );
      expect(idHeaders.value('content-security-policy'), "default-src 'self'");

      // Echoes valid client X-Request-Id and rejects over-long one.
      final (_, echoedBody, echoedHeaders) = await _request(
        'GET',
        app.boundPort,
        '/id',
        headers: {'X-Request-Id': 'req-12345'},
      );
      expect(echoedBody, 'req-12345');
      expect(echoedHeaders.value('x-request-id'), 'req-12345');

      final (_, replacedBody, _) = await _request(
        'GET',
        app.boundPort,
        '/id',
        headers: {'X-Request-Id': 'x' * 200},
      );
      expect(replacedBody, matches(uuidV4));

      // Handler-supplied header wins over SecurityHeadersMiddleware default.
      final (_, _, customFrameHeaders) = await _request(
        'GET',
        app.boundPort,
        '/custom-frame',
      );
      expect(customFrameHeaders.value('x-frame-options'), 'SAMEORIGIN');

      // Per-route CorsMiddleware.
      final (corsStatus, _, corsHeaders) = await _request(
        'GET',
        app.boundPort,
        '/cors-scoped',
        headers: {'Origin': 'https://scoped.example.com'},
      );
      expect(corsStatus, HttpStatus.ok);
      expect(
        corsHeaders.value('access-control-allow-origin'),
        'https://scoped.example.com',
      );

      // BodyLimitMiddleware.
      final (okLimitStatus, okLimitBody, _) = await _request(
        'POST',
        app.boundPort,
        '/limited',
        body: utf8.encode('hello'),
      );
      expect(okLimitStatus, HttpStatus.ok);
      expect(okLimitBody, 'hello');

      final (overLimitStatus, _, _) = await _request(
        'POST',
        app.boundPort,
        '/limited',
        body: utf8.encode('01234567890123456789'),
      );
      expect(overLimitStatus, HttpStatus.requestEntityTooLarge);

      // TimeoutMiddleware (504 default and 503 custom).
      final (timeoutStatus, timeoutBody, _) = await _request(
        'GET',
        app.boundPort,
        '/slow',
      );
      expect(timeoutStatus, HttpStatus.gatewayTimeout);
      expect(jsonDecode(timeoutBody), {'error': 'Gateway Timeout'});

      final (timeout503Status, timeout503Body, _) = await _request(
        'GET',
        app.boundPort,
        '/slow-503',
      );
      expect(timeout503Status, HttpStatus.serviceUnavailable);
      expect(jsonDecode(timeout503Body), {'error': 'Service Unavailable'});

      // Validation guards.
      expect(() => BodyLimitMiddleware(-1), throwsArgumentError);
      expect(
        () => TimeoutMiddleware(const Duration(milliseconds: -1)),
        throwsArgumentError,
      );
    });
  });
}
