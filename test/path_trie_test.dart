import 'dart:convert';
import 'dart:io';

import 'package:sarus/sarus.dart';
import 'package:test/test.dart';

Future<(int, String, HttpHeaders)> _send(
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

class _HeadTestEndpoint extends SarusEndpoint {
  const new();

  @override
  String get path => '/ep';

  @override
  Response get(Request request) => Response.text('endpoint-body');

  @override
  Response options(Request request) => Response.text('endpoint-opt');
}

class _Phase4App extends SarusApplication {
  new({this.corsConfig});

  final CorsConfig? corsConfig;

  @override
  CorsConfig? get cors => corsConfig;

  @override
  bool get logRequests => false;

  @override
  void routes(SarusRouter router) {
    router
      ..get('/items/special', (_) => Response.text('literal'))
      ..get(
        '/items/:id/details',
        (req) => Response.text('param:${req.param('id')}'),
      )
      ..get('/items/:id', (req) => Response.text('id:${req.param('id')}'))
      ..post('/items/:id', (req) => Response.text('post:${req.param('id')}'))
      ..get('/wild/*', (_) => Response.text('wildcard'))
      ..get(
        '/files/*filepath',
        (req) => Response.text('file:${req.param('filepath')}'),
      )
      ..get('/explicit-head', (_) => Response.text('from-get'))
      ..head(
        '/explicit-head',
        (_) => const Response.empty(headers: {'X-Head': 'explicit'}),
      )
      ..all('/any', (req) => Response.text('any:${req.method}'))
      ..post('/health', (_) => Response.text('custom-health-post'))
      ..endpoint(const _HeadTestEndpoint());
  }
}

void main() {
  group('PathTrie', () {
    test('orders literal > :param > * > **/*name and backtracks', () {
      final trie = PathTrie<String>()
        ..upsert(['a', 'b'], () => 'literal')
        ..upsert(['a', ':id'], () => 'param')
        ..upsert(['a', ':id', 'tail'], () => 'param-tail')
        ..upsert(['a', '*'], () => 'wildcard')
        ..upsert(['a', '*rest'], () => 'catchall');

      final exact = trie.lookupAll(['a', 'b']);
      expect(exact.map((m) => m.value), [
        'literal',
        'param',
        'wildcard',
        'catchall',
      ]);
      expect(exact[1].params, {'id': 'b'});
      expect(exact[3].params, {'rest': 'b'});

      final nested = trie.lookupAll(['a', 'b', 'tail']);
      expect(nested.map((m) => m.value), ['param-tail', 'catchall']);
      expect(nested.first.params, {'id': 'b'});

      final rootTail = trie.lookupAll(['a']);
      expect(rootTail.map((m) => m.value), ['catchall']);
      expect(rootTail.first.params, {'rest': ''});
    });

    test('rejects conflicting params, empty params, and non-final tails', () {
      expect(
        () => PathTrie<String>()..upsert(['users', ':'], () => 'bad'),
        throwsStateError,
      );

      final trie = PathTrie<String>()..upsert(['users', ':id'], () => 'first');
      expect(
        () => trie.upsert(['users', ':userId'], () => 'second'),
        throwsStateError,
      );

      expect(
        () =>
            PathTrie<String>()
              ..upsert(['files', '*path', 'extra'], () => 'bad'),
        throwsStateError,
      );
      expect(
        () => PathTrie<String>()
          ..upsert(['files', '*a'], () => 'a')
          ..upsert(['files', '*b'], () => 'b'),
        throwsStateError,
      );
    });
  });

  group('SarusRouter compilation checks', () {
    test('detects route-vs-endpoint collisions in both orders', () {
      final routeFirst = SarusRouter()
        ..get('/collide', (_) => Response.text('route'))
        ..endpoint(const _HeadTestEndpoint())
        ..get('/ep', (_) => Response.text('boom'));
      expect(routeFirst.compile, throwsStateError);

      final endpointFirst = SarusRouter()
        ..endpoint(const _HeadTestEndpoint())
        ..post('/ep', (_) => Response.text('boom'));
      expect(endpointFirst.compile, throwsStateError);
    });
  });

  group('RFC 9110 routing integration', () {
    test(
      'handles precedence, wildcards, HEAD, 405 Allow, trailing slash, and %ZZ',
      () async {
        final app = _Phase4App();
        await app.start(host: InternetAddress.loopbackIPv4, port: 0);
        addTearDown(app.stop);

        // Precedence & trailing slash normalization.
        final (litStatus, litBody, _) = await _send(
          'GET',
          app.boundPort,
          '/items/special/',
        );
        expect(litStatus, HttpStatus.ok);
        expect(litBody, 'literal');

        // Backtracking: /items/special/details skips literal /items/special.
        final (btStatus, btBody, _) = await _send(
          'GET',
          app.boundPort,
          '/items/special/details',
        );
        expect(btStatus, HttpStatus.ok);
        expect(btBody, 'param:special');

        // Less-specific matching HTTP method falls through cleanly.
        final (postSpecialStatus, postSpecialBody, _) = await _send(
          'POST',
          app.boundPort,
          '/items/special',
        );
        expect(postSpecialStatus, HttpStatus.ok);
        expect(postSpecialBody, 'post:special');

        // Percent-decoded parameter value vs malformed %ZZ -> 400.
        final (decStatus, decBody, _) = await _send(
          'GET',
          app.boundPort,
          '/items/hello%20world',
        );
        expect(decStatus, HttpStatus.ok);
        expect(decBody, 'id:hello world');

        // Direct router check for raw malformed percent-encoding -> 400.
        final compiled =
            (SarusRouter()..get('/items/:id', (_) => Response.text('ok')))
                .compile();
        expect(
          () => compiled.match('GET', '/items/%ZZ'),
          throwsA(isA<BadRequestException>()),
        );

        // Over TCP, dart:io normalizes lone '%' to '%25' before dispatch,
        // so the server never crashes with 500.
        final socket = await Socket.connect('127.0.0.1', app.boundPort);
        socket.write(
          'GET /items/%ZZ HTTP/1.1\r\n'
          'Host: 127.0.0.1\r\n'
          'Connection: close\r\n\r\n',
        );
        await socket.flush();
        final rawHttp = await utf8.decodeStream(socket);
        await socket.close();
        expect(rawHttp, startsWith('HTTP/1.1 200'));
        expect(rawHttp, endsWith('id:%ZZ'));

        // Wildcard and catch-all tail routes.
        final (wildStatus, wildBody, _) = await _send(
          'GET',
          app.boundPort,
          '/wild/one',
        );
        expect(wildStatus, HttpStatus.ok);
        expect(wildBody, 'wildcard');

        final (fileStatus, fileBody, _) = await _send(
          'GET',
          app.boundPort,
          '/files/docs/2026/report.pdf',
        );
        expect(fileStatus, HttpStatus.ok);
        expect(fileBody, 'file:docs/2026/report.pdf');

        final (emptyFileStatus, emptyFileBody, _) = await _send(
          'GET',
          app.boundPort,
          '/files',
        );
        expect(emptyFileStatus, HttpStatus.ok);
        expect(emptyFileBody, 'file:');

        // Automatic HEAD -> GET (omits body, keeps Content-Length).
        final (headStatus, headBody, headHeaders) = await _send(
          'HEAD',
          app.boundPort,
          '/items/42',
        );
        expect(headStatus, HttpStatus.ok);
        expect(headBody, isEmpty);
        expect(headHeaders.contentLength, 5);

        // Explicit HEAD overrides GET fallback even when registered after GET.
        final (expHeadStatus, _, expHeadHeaders) = await _send(
          'HEAD',
          app.boundPort,
          '/explicit-head',
        );
        expect(expHeadStatus, HttpStatus.noContent);
        expect(expHeadHeaders.value('x-head'), 'explicit');

        // 405 Method Not Allowed + sorted Allow header on regular routes.
        final (mnaStatus, mnaBody, mnaHeaders) = await _send(
          'DELETE',
          app.boundPort,
          '/items/42',
        );
        expect(mnaStatus, HttpStatus.methodNotAllowed);
        expect(jsonDecode(mnaBody), {'error': 'Method Not Allowed'});
        expect(mnaHeaders.value('allow'), 'GET, HEAD, POST');

        // router.all accepts any HTTP verb.
        final (anyStatus, anyBody, _) = await _send(
          'PATCH',
          app.boundPort,
          '/any',
        );
        expect(anyStatus, HttpStatus.ok);
        expect(anyBody, 'any:PATCH');

        // SarusEndpoint HEAD falls back to GET; OPTIONS invokes options().
        final (epHeadStatus, epHeadBody, epHeadHeaders) = await _send(
          'HEAD',
          app.boundPort,
          '/ep',
        );
        expect(epHeadStatus, HttpStatus.ok);
        expect(epHeadBody, isEmpty);
        expect(epHeadHeaders.contentLength, 13);

        final (epOptStatus, epOptBody, _) = await _send(
          'OPTIONS',
          app.boundPort,
          '/ep',
        );
        expect(epOptStatus, HttpStatus.ok);
        expect(epOptBody, 'endpoint-opt');

        // POST /health coexists with auto-registered GET /health.
        final (healthGetStatus, _, _) = await _send(
          'GET',
          app.boundPort,
          '/health',
        );
        final (healthPostStatus, healthPostBody, _) = await _send(
          'POST',
          app.boundPort,
          '/health',
        );
        expect(healthGetStatus, HttpStatus.ok);
        expect(healthPostStatus, HttpStatus.ok);
        expect(healthPostBody, 'custom-health-post');
      },
    );

    test(
      'CORS preflight OPTIONS returns 204 instead of 405 on GET-only routes',
      () async {
        final app = _Phase4App(corsConfig: const CorsConfig());
        await app.start(host: InternetAddress.loopbackIPv4, port: 0);
        addTearDown(app.stop);

        final (optStatus, _, optHeaders) = await _send(
          'OPTIONS',
          app.boundPort,
          '/items/42',
          headers: {'Origin': 'https://app.example.com'},
        );
        expect(optStatus, HttpStatus.noContent);
        expect(optHeaders.value('access-control-allow-origin'), '*');
      },
    );
  });
}
