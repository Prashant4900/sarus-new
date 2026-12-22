import 'dart:convert';
import 'dart:io' show HttpStatus;

import 'package:sarus/sarus.dart';
import 'package:test/test.dart';

import 'support/http_helper.dart';

void main() {
  test(
    'application exceptions preserve native typed and multi-value headers',
    () {
      final exception = HttpException(
        409,
        'Conflict',
        headers: Headers.fromMap({
          'x-example': ['first', 'second'],
        }),
      );
      expect(exception, isA<SarusException>());
      expect(exception.message, 'Conflict');
      final response = exception.toResponse();
      expect(response.headers['x-example'], ['first', 'second']);
      final methodError = const MethodNotAllowedException(
        'Method Not Allowed',
        null,
        {Method.get, Method.post},
      ).toResponse();
      expect(methodError.headers.allow, {Method.get, Method.post});
      final rateError = const TooManyRequestsException(
        'Retry',
        null,
        Duration(milliseconds: 1500),
      ).toResponse();
      expect(rateError.headers.retryAfter?.delay, 2);
    },
  );
  test(
    'request IDs are opaque, unique and propagated through context',
    () async {
      final app = _MiddlewareTestApp(
        const RequestIdMiddleware(),
        handler: (request) => Response.text(requestId.get(request).value),
      );
      final client = await startTestApp(app);
      final first = await client('GET', '/');
      final second = await client('GET', '/');
      final firstId = first.headers['x-request-id']!.single;
      final secondId = second.headers['x-request-id']!.single;
      expect(firstId, matches(RegExp(r'^[A-Za-z0-9_-]{22}$')));
      expect(secondId, isNot(firstId));
      expect(first.body, firstId);

      final supplied = await client(
        'GET',
        '/',
        headers: {'x-request-id': 'demo-id'},
      );
      expect(supplied.headers['x-request-id']!.single, 'demo-id');
      expect(supplied.body, 'demo-id');
      final oversized = await client(
        'GET',
        '/',
        headers: {'x-request-id': 'a' * 129},
      );
      expect(
        oversized.headers['x-request-id']!.single,
        matches(RegExp(r'^[A-Za-z0-9_-]{22}$')),
      );
    },
  );

  group('RateLimitMiddleware', () {
    test(
      'enforces quota headers, Retry-After, key isolation, and reset',
      () async {
        var now = DateTime.utc(2026);
        final middleware = RateLimitMiddleware(
          maxRequests: 2,
          window: const Duration(seconds: 60),
          keyExtractor: (req) =>
              req.headers['x-api-key']?.firstOrNull ?? 'anon',
          store: InMemoryRateLimitStore(now: () => now),
        );
        final app = _MiddlewareTestApp(middleware);
        final client = await startTestApp(app);

        final first = await client('GET', '/', headers: {'x-api-key': 'k1'});
        expect(first.statusCode, HttpStatus.ok);
        expect(first.headers['x-ratelimit-limit']?.firstOrNull, '2');
        expect(first.headers['x-ratelimit-remaining']?.firstOrNull, '1');
        final resetAt = now.add(const Duration(seconds: 60));
        final expectedReset = '${resetAt.millisecondsSinceEpoch ~/ 1000}';
        expect(first.headers['x-ratelimit-reset']?.firstOrNull, expectedReset);

        final second = await client('GET', '/', headers: {'x-api-key': 'k1'});
        expect(second.statusCode, HttpStatus.ok);
        expect(second.headers['x-ratelimit-remaining']?.firstOrNull, '0');

        // Mid-window rejection rounds Retry-After up to whole seconds.
        now = now.add(const Duration(seconds: 15, milliseconds: 200));
        final blocked = await client('GET', '/', headers: {'x-api-key': 'k1'});
        expect(blocked.statusCode, HttpStatus.tooManyRequests);
        expect(blocked.headers['retry-after']?.firstOrNull, '45');
        expect(jsonDecode(blocked.body), {'error': 'Too Many Requests'});

        // Different key has an independent quota.
        final otherKey = await client('GET', '/', headers: {'x-api-key': 'k2'});
        expect(otherKey.statusCode, HttpStatus.ok);
        expect(otherKey.headers['x-ratelimit-remaining']?.firstOrNull, '1');

        // Window rollover restores quota and prunes expired entries.
        now = DateTime.utc(2026, 1, 1, 0, 1);
        final resetOk = await client('GET', '/', headers: {'x-api-key': 'k1'});
        expect(resetOk.statusCode, HttpStatus.ok);
        expect(resetOk.headers['x-ratelimit-remaining']?.firstOrNull, '1');
      },
    );

    test('supports async custom store, message, and default key', () async {
      final seenKeys = <String>[];
      final store = _AsyncTestRateLimitStore(seenKeys);
      final app = _MiddlewareTestApp(
        RateLimitMiddleware(
          maxRequests: 5,
          window: const Duration(seconds: 10),
          store: store,
          message: 'Slow down',
        ),
      );
      final client = await startTestApp(app);

      final blocked = await client('GET', '/');
      expect(seenKeys, ['127.0.0.1']);
      expect(blocked.statusCode, HttpStatus.tooManyRequests);
      expect(blocked.headers['retry-after']?.firstOrNull, '3');
      expect(jsonDecode(blocked.body), {'error': 'Slow down'});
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

class _MiddlewareTestApp extends SarusApplication {
  new(this._middleware, {this.handler});

  final MiddlewareObject _middleware;
  final Handler? handler;

  @override
  bool get logRequests => false;

  @override
  List<MiddlewareObject> get middlewares => [_middleware];

  @override
  void routes(RelicRouter router) {
    router.get('/', handler ?? (_) => Response.text('ok'));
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
