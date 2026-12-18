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

class _MiddlewareApp extends SarusApplication {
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
  group('Built-in middlewares', () {
    test(
      'enforces requestId, security, cors, body limit, and timeout',
      () async {
        final app = _MiddlewareApp();
        final client = SarusTestClient(app);

        final uuidV4 = RegExp(
          '^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-'
          r'[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
        );

        final idRes = await client.get('/id');
        final idBody = await idRes.readAsString();
        expect(idRes.statusCode, HttpStatus.ok);
        expect(idBody, matches(uuidV4));
        expect(idRes.headers['x-request-id'], idBody);
        expect(idRes.headers['x-content-type-options'], 'nosniff');
        expect(idRes.headers['x-frame-options'], 'DENY');
        expect(idRes.headers['x-xss-protection'], '0');
        expect(
          idRes.headers['referrer-policy'],
          'strict-origin-when-cross-origin',
        );
        expect(
          idRes.headers['strict-transport-security'],
          'max-age=31536000; includeSubDomains',
        );
        expect(idRes.headers['content-security-policy'], "default-src 'self'");

        final echoedRes = await client.get(
          '/id',
          headers: {'X-Request-Id': 'req-12345'},
        );
        expect(await echoedRes.readAsString(), 'req-12345');
        expect(echoedRes.headers['x-request-id'], 'req-12345');

        final replacedRes = await client.get(
          '/id',
          headers: {'X-Request-Id': 'x' * 200},
        );
        expect(await replacedRes.readAsString(), matches(uuidV4));

        // Handler-supplied header wins over SecurityHeadersMiddleware default.
        final customFrameRes = await client.get('/custom-frame');
        expect(customFrameRes.headers['x-frame-options'], 'SAMEORIGIN');

        // Per-route CorsMiddleware.
        final corsRes = await client.get(
          '/cors-scoped',
          headers: {'Origin': 'https://scoped.example.com'},
        );
        expect(corsRes.statusCode, HttpStatus.ok);
        expect(
          corsRes.headers['access-control-allow-origin'],
          'https://scoped.example.com',
        );

        // CorsMiddleware preflight handler standalone.
        const corsMiddleware = CorsMiddleware(
          CorsConfig(allowedOrigins: ['https://app.example.com']),
        );
        final preflightRes = await corsMiddleware.handle(
          Request.test(
            method: 'OPTIONS',
            headers: {'Origin': 'https://app.example.com'},
          ),
          (_) => Response.text('should-not-reach'),
        );
        expect(preflightRes.statusCode, HttpStatus.noContent);
        expect(
          preflightRes.headers['access-control-allow-origin'],
          'https://app.example.com',
        );

        // BodyLimitMiddleware.
        final okLimitRes = await client.post('/limited', body: 'hello');
        expect(okLimitRes.statusCode, HttpStatus.ok);
        expect(await okLimitRes.readAsString(), 'hello');

        final overLimitRes = await client.post(
          '/limited',
          body: '01234567890123456789',
        );
        expect(overLimitRes.statusCode, HttpStatus.requestEntityTooLarge);

        // TimeoutMiddleware (504 default and 503 custom).
        final timeoutRes = await client.get('/slow');
        expect(timeoutRes.statusCode, HttpStatus.gatewayTimeout);
        expect(await timeoutRes.readAsJson(), {'error': 'Gateway Timeout'});

        final timeout503Res = await client.get('/slow-503');
        expect(timeout503Res.statusCode, HttpStatus.serviceUnavailable);
        expect(await timeout503Res.readAsJson(), {
          'error': 'Service Unavailable',
        });

        // Validation guards.
        expect(() => BodyLimitMiddleware(-1), throwsArgumentError);
        expect(
          () => TimeoutMiddleware(const Duration(milliseconds: -1)),
          throwsArgumentError,
        );
      },
    );

    test('applies poweredByHeader and autoCompress over HTTP', () async {
      final app = _MiddlewareApp();
      await app.start(host: InternetAddress.loopbackIPv4, port: 0);
      addTearDown(app.stop);

      final (status, _, headers) = await _request('GET', app.boundPort, '/id');
      expect(status, HttpStatus.ok);
      expect(headers.value('x-powered-by'), 'Sarus');
      expect(headers.value('x-request-id'), isNotNull);
    });
  });
}
