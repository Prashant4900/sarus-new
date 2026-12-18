import 'dart:async';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:sarus/sarus.dart';
import 'package:test/test.dart';

import 'support/http_helper.dart';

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

      final (status, _, headers) = await sendHttp('GET', app.boundPort, '/id');
      expect(status, HttpStatus.ok);
      expect(headers.value('x-powered-by'), 'Sarus');
      expect(headers.value('x-request-id'), isNotNull);
    });
  });

  group('RateLimitMiddleware', () {
    test(
      'enforces quota headers, Retry-After, key isolation, and reset',
      () async {
        var now = DateTime.utc(2026);
        final middleware = RateLimitMiddleware(
          maxRequests: 2,
          window: const Duration(seconds: 60),
          keyExtractor: (req) => req.header('x-api-key') ?? 'anon',
        );
        final app = _RateLimitTestApp(middleware);
        final client = SarusTestClient(app);

        await withClock(Clock(() => now), () async {
          final first = await client.get('/', headers: {'x-api-key': 'k1'});
          expect(first.statusCode, HttpStatus.ok);
          expect(first.headers['x-ratelimit-limit'], '2');
          expect(first.headers['x-ratelimit-remaining'], '1');
          final resetAt = now.add(const Duration(seconds: 60));
          final expectedReset = '${resetAt.millisecondsSinceEpoch ~/ 1000}';
          expect(first.headers['x-ratelimit-reset'], expectedReset);

          final second = await client.get('/', headers: {'x-api-key': 'k1'});
          expect(second.statusCode, HttpStatus.ok);
          expect(second.headers['x-ratelimit-remaining'], '0');

          // Mid-window rejection rounds Retry-After up to whole seconds.
          now = now.add(const Duration(seconds: 15, milliseconds: 200));
          final blocked = await client.get('/', headers: {'x-api-key': 'k1'});
          expect(blocked.statusCode, HttpStatus.tooManyRequests);
          expect(blocked.headers['retry-after'], '45');
          expect(await blocked.readAsJson(), {'error': 'Too Many Requests'});

          // Different key has an independent quota.
          final otherKey = await client.get('/', headers: {'x-api-key': 'k2'});
          expect(otherKey.statusCode, HttpStatus.ok);
          expect(otherKey.headers['x-ratelimit-remaining'], '1');

          // Window rollover restores quota and prunes expired entries.
          now = DateTime.utc(2026, 1, 1, 0, 1);
          final resetOk = await client.get('/', headers: {'x-api-key': 'k1'});
          expect(resetOk.statusCode, HttpStatus.ok);
          expect(resetOk.headers['x-ratelimit-remaining'], '1');
        });
      },
    );

    test('supports async custom store, message, and default key', () async {
      final seenKeys = <String>[];
      final store = _AsyncTestRateLimitStore(seenKeys);
      final app = _RateLimitTestApp(
        RateLimitMiddleware(
          maxRequests: 5,
          window: const Duration(seconds: 10),
          store: store,
          message: 'Slow down',
        ),
      );
      final client = SarusTestClient(app);

      final blocked = await client.get('/');
      expect(seenKeys, ['unknown']);
      expect(blocked.statusCode, HttpStatus.tooManyRequests);
      expect(blocked.headers['retry-after'], '3');
      expect(await blocked.readAsJson(), {'error': 'Slow down'});
    });

    test('validates constructor arguments', () {
      expect(
        () => RateLimitMiddleware(
          maxRequests: 0,
          window: const Duration(seconds: 1),
        ),
        throwsArgumentError,
      );
      expect(
        () => RateLimitMiddleware(maxRequests: 1, window: Duration.zero),
        throwsArgumentError,
      );
    });
  });
}

class _RateLimitTestApp extends SarusApplication {
  new(this._middleware);

  final RateLimitMiddleware _middleware;

  @override
  bool get logRequests => false;

  @override
  List<SarusMiddleware> get middlewares => [_middleware];

  @override
  void routes(SarusRouter router) {
    router.get('/', (_) => Response.text('ok'));
  }
}

class _AsyncTestRateLimitStore implements RateLimitStore {
  new(this.seenKeys);

  final List<String> seenKeys;

  @override
  Future<RateLimitDecision> consume(
    String key, {
    required int maxRequests,
    required Duration window,
  }) async {
    seenKeys.add(key);
    return RateLimitDecision(
      allowed: false,
      remaining: 0,
      resetAt: DateTime.utc(2026, 1, 1, 0, 0, 10),
      retryAfter: const Duration(milliseconds: 2100),
    );
  }
}
