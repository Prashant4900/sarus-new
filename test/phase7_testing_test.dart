import 'dart:async';
import 'dart:io';

import 'package:sarus/sarus.dart';
import 'package:test/test.dart';

class _Note {
  const new(this.text);
  final String text;
}

class _AuthHeaderMiddleware extends SarusMiddleware {
  const new();

  @override
  FutureOr<Response> handle(Request request, NextHandler next) {
    if (request.bearerToken != 'secret') {
      throw const UnauthorizedException();
    }
    return next(request);
  }
}

class _PingEndpoint extends SarusEndpoint {
  const new();

  @override
  String get path => '/ping';

  @override
  List<SarusMiddleware> get middlewares => const [_AuthHeaderMiddleware()];

  @override
  Response get(Request request) => Response.json({'pong': true});

  @override
  Response post(Request request) =>
      Response.json({'pong': 'created'}, statusCode: HttpStatus.created);
}

class _ItemsController extends SarusController {
  @override
  String get prefix => '/items';

  @override
  List<SarusEndpoint> get endpoints => const [_PingEndpoint()];

  @override
  void routes(SarusRouter router) {
    router
      ..get('/:id', (req) {
        return Response.json({
          'id': req.paramInt('id'),
          'page': req.queryInt('page'),
          'tags': req.queryList('tag'),
          'note': req.tryGet<_Note>()?.text,
        });
      })
      ..put('/:id', (req) async {
        final body = await req.jsonMap();
        return Response.json({'updated': req.param('id'), 'body': body});
      })
      ..patch('/:id', (req) async {
        final body = await req.text();
        return Response.json({'patched': req.param('id'), 'text': body});
      })
      ..delete('/:id', (_) => Response.noContent());
  }
}

class _Phase7App extends SarusApplication {
  new(this._staticRoot);

  final String _staticRoot;
  int setupCount = 0;

  @override
  bool get logRequests => false;

  @override
  int? get maxBodyBytes => 1024;

  @override
  CorsConfig? get cors => const CorsConfig(
    allowedOrigins: ['https://app.example.com'],
    maxAge: Duration(minutes: 5),
  );

  @override
  List<SarusMiddleware> get middlewares => [
    const RequestIdMiddleware(),
    const SecurityHeadersMiddleware(),
    BodyLimitMiddleware(512),
  ];

  @override
  Future<void> setup() async {
    await Future<void>.delayed(const Duration(milliseconds: 5));
    setupCount++;
  }

  @override
  void routes(SarusRouter router) {
    router
      ..get('/', (_) => Response.text('hello sarus'))
      ..get('/boom', (_) => throw StateError('kaboom'))
      ..get('/slow', (_) async {
        await Future<void>.delayed(const Duration(milliseconds: 80));
        return Response.text('too late');
      }, middlewares: [TimeoutMiddleware(const Duration(milliseconds: 10))])
      ..post('/form', (req) async {
        final form = await req.formData();
        return Response.json({
          'fields': form.fields,
          'file': form.files['upload']?.filename,
          'fileText': await form.files['upload']?.readAsString(),
        });
      })
      ..get('/static/**', createStaticHandler(_staticRoot))
      ..get(
        '/ws',
        webSocketHandler(
          (channel, _) {},
          allowedOrigins: const ['https://app.example.com'],
        ),
      )
      ..controller(_ItemsController());
  }
}

void main() {
  group('Request.test and Response readers', () {
    test('constructs synthetic requests without sockets', () async {
      final jsonReq = Request.test(
        method: 'post',
        path: 'users/42?verbose=true&tag=a&tag=b',
        headers: {
          'Authorization': 'Bearer tok-123',
          'Cookie': 'session=xyz; theme=dark',
        },
        json: {'name': 'Sarus'},
        params: const {'id': '42'},
        remaining: const ['extra'],
        locals: {_Note: const _Note('local-note')},
      );

      expect(jsonReq.method, 'POST');
      expect(jsonReq.uri.path, '/users/42');
      expect(jsonReq.paramInt('id'), 42);
      expect(jsonReq.queryBool('verbose'), isTrue);
      expect(jsonReq.queryList('tag'), ['a', 'b']);
      expect(jsonReq.remaining, ['extra']);
      expect(jsonReq.hasRemaining, isTrue);
      expect(jsonReq.bearerToken, 'tok-123');
      expect(jsonReq.cookies, {'session': 'xyz', 'theme': 'dark'});
      expect(jsonReq.header('authorization'), 'Bearer tok-123');
      expect(
        jsonReq.headers.value(HttpHeaders.authorizationHeader),
        'Bearer tok-123',
      );
      expect(jsonReq.headers['CONTENT-TYPE'], [
        'application/json; charset=utf-8',
      ]);
      expect(jsonReq.headers.contentType?.mimeType, 'application/json');
      expect(jsonReq.headersAll['CONTENT-TYPE'], [
        'application/json; charset=utf-8',
      ]);
      expect(jsonReq.contentType?.mimeType, 'application/json');
      expect(await jsonReq.jsonMap(), {'name': 'Sarus'});
      expect(jsonReq.get<_Note>().text, 'local-note');
      expect(jsonReq.connectionInfo, isNull);
      expect(jsonReq.rawOrNull, isNull);
      expect(() => jsonReq.raw, throwsStateError);
    });

    test(
      'supports string/bytes/empty bodies and validates arguments',
      () async {
        final emptyReq = Request.test();
        expect(await emptyReq.bytes(), isEmpty);
        expect(emptyReq.contentLength, 0);

        final byteReq = Request.test(method: 'PUT', body: [1, 2, 3]);
        expect(await byteReq.bytes(), [1, 2, 3]);

        final capped = Request.test(body: 'too long', maxBodyBytes: 4);
        expect(capped.bytes(), throwsA(isA<PayloadTooLargeException>()));

        expect(() => Request.test(method: '  '), throwsArgumentError);
        expect(
          () => Request.test(body: 'raw', json: {'a': 1}),
          throwsArgumentError,
        );
        expect(() => Request.test(body: 123), throwsArgumentError);
      },
    );

    test(
      'reads JSON and strips body cleanly with Response.withoutBody',
      () async {
        final res = Response.json({'hello': 'world'});
        expect(await res.readAsJson(), {'hello': 'world'});

        final headRes = res.withoutBody();
        expect(headRes.statusCode, HttpStatus.ok);
        expect(headRes.contentType?.mimeType, 'application/json');
        expect(headRes.contentLength, '{"hello":"world"}'.length);
        expect(await headRes.readAsBytes(), isEmpty);
        expect(await headRes.readAsString(), isEmpty);
      },
    );
  });

  group('SarusApplication.handle & SarusTestClient', () {
    late Directory tempDir;
    late _Phase7App app;
    late SarusTestClient client;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('sarus_phase7_');
      File('${tempDir.path}/hello.txt').writeAsStringSync('static ok');
      app = _Phase7App(tempDir.path);
      client = SarusTestClient(
        app,
        defaultHeaders: {
          'Authorization': 'Bearer secret',
          'Origin': 'https://app.example.com',
        },
      );
    });

    tearDown(() async {
      await app.stop();
      await tempDir.delete(recursive: true);
    });

    test('lazily initializes once across concurrent in-memory calls', () async {
      final responses = await Future.wait([
        client.get('/'),
        client.get('/health'),
        client.get('/'),
      ]);

      expect(app.isRunning, isFalse);
      expect(app.setupCount, 1);
      expect(await responses[0].readAsString(), 'hello sarus');
      expect(await responses[1].readAsJson(), {'status': 'ok'});
      expect(responses[0].headers['x-content-type-options'], 'nosniff');
      expect(responses[0].headers['x-request-id'], isNotEmpty);
      expect(
        responses[0].headers['access-control-allow-origin'],
        'https://app.example.com',
      );
    });

    test('exercises controller, endpoint, params, verbs, and HEAD', () async {
      final getRes = await client.get(
        '/items/42?sort=asc',
        queryParameters: {
          'page': 3,
          'tag': ['dart', 'backend'],
        },
        locals: {_Note: const _Note('from-test')},
      );
      expect(getRes.statusCode, HttpStatus.ok);
      expect(await getRes.readAsJson(), {
        'id': 42,
        'page': 3,
        'tags': ['dart', 'backend'],
        'note': 'from-test',
      });

      final putRes = await client.put('/items/42', json: {'title': 'Updated'});
      expect(putRes.statusCode, HttpStatus.ok);
      expect(await putRes.readAsJson(), {
        'updated': '42',
        'body': {'title': 'Updated'},
      });

      final patchRes = await client.patch('/items/42', body: 'partial');
      expect(patchRes.statusCode, HttpStatus.ok);
      expect(await patchRes.readAsJson(), {'patched': '42', 'text': 'partial'});

      final deleteRes = await client.delete('/items/42');
      expect(deleteRes.statusCode, HttpStatus.noContent);
      expect(await deleteRes.readAsBytes(), isEmpty);

      final headRes = await client.head('/');
      expect(headRes.statusCode, HttpStatus.ok);
      expect(headRes.contentLength, 'hello sarus'.length);
      expect(headRes.contentType?.mimeType, 'text/plain');
      expect(await headRes.readAsBytes(), isEmpty);

      final pingGet = await client.get('/items/ping');
      expect(pingGet.statusCode, HttpStatus.ok);
      expect(await pingGet.readAsJson(), {'pong': true});

      final pingPost = await client.post('/items/ping');
      expect(pingPost.statusCode, HttpStatus.created);
      expect(await pingPost.readAsJson(), {'pong': 'created'});

      final pingDelete = await client.delete('/items/ping');
      expect(pingDelete.statusCode, HttpStatus.methodNotAllowed);

      final itemPost = await client.post('/items/42');
      expect(itemPost.statusCode, HttpStatus.methodNotAllowed);
      expect(itemPost.headers['allow'], 'DELETE, GET, HEAD, PATCH, PUT');
    });

    test(
      'supports header overrides, CORS preflight, and error mapping',
      () async {
        // Overrides default Authorization case-insensitively.
        final unauthRes = await client.get(
          '/items/ping',
          headers: {'authorization': 'Bearer wrong'},
        );
        expect(unauthRes.statusCode, HttpStatus.unauthorized);
        expect(await unauthRes.readAsJson(), {'error': 'Unauthorized'});

        final preflightRes = await client.options('/items/42');
        expect(preflightRes.statusCode, HttpStatus.noContent);
        expect(
          preflightRes.headers['access-control-allow-origin'],
          'https://app.example.com',
        );
        expect(preflightRes.headers['access-control-max-age'], '300');

        final missingRes = await client.get('/does-not-exist');
        expect(missingRes.statusCode, HttpStatus.notFound);
        expect(await missingRes.readAsJson(), {'error': 'Not Found'});

        final badPathRes = await client.get('/items/%ZZ');
        expect(badPathRes.statusCode, HttpStatus.badRequest);

        final timeoutRes = await client.get('/slow');
        expect(timeoutRes.statusCode, HttpStatus.gatewayTimeout);

        final boomRes = await client.get('/boom');
        expect(boomRes.statusCode, HttpStatus.internalServerError);
        expect(await boomRes.readAsJson(), {'error': 'Internal Server Error'});

        final oversizeRes = await client.post('/items/ping', body: 'x' * 600);
        expect(oversizeRes.statusCode, HttpStatus.requestEntityTooLarge);
      },
    );

    test('handles multipart form, static files, and WS validation', () async {
      const boundary = 'sarusTestBoundary';
      const multipartBody =
          '--$boundary\r\n'
          'Content-Disposition: form-data; name="title"\r\n'
          '\r\n'
          'Avatar\r\n'
          '--$boundary\r\n'
          'Content-Disposition: form-data; name="upload"; '
          'filename="hello.txt"\r\n'
          'Content-Type: text/plain\r\n'
          '\r\n'
          'file-bytes\r\n'
          '--$boundary--\r\n';

      final formRes = await client.post(
        '/form',
        headers: {'Content-Type': 'multipart/form-data; boundary=$boundary'},
        body: multipartBody,
      );
      expect(formRes.statusCode, HttpStatus.ok);
      expect(await formRes.readAsJson(), {
        'fields': {'title': 'Avatar'},
        'file': 'hello.txt',
        'fileText': 'file-bytes',
      });

      final staticRes = await client.get('/static/hello.txt');
      expect(staticRes.statusCode, HttpStatus.ok);
      expect(await staticRes.readAsString(), 'static ok');

      final badWsRes = await client.get('/ws');
      expect(badWsRes.statusCode, HttpStatus.badRequest);

      final forbiddenWsRes = await client.get(
        '/ws',
        headers: {
          'Origin': 'https://evil.example.net',
          'Connection': 'Upgrade',
          'Upgrade': 'websocket',
          'Sec-WebSocket-Key': 'dGhlIHNhbXBsZSBub25jZQ==',
          'Sec-WebSocket-Version': '13',
        },
      );
      expect(forbiddenWsRes.statusCode, HttpStatus.forbidden);

      final okWsRes = await client.get(
        '/ws',
        headers: {
          'Connection': 'Upgrade',
          'Upgrade': 'websocket',
          'Sec-WebSocket-Key': 'dGhlIHNhbXBsZSBub25jZQ==',
          'Sec-WebSocket-Version': '13',
        },
      );
      expect(okWsRes.statusCode, HttpStatus.switchingProtocols);
      expect(okWsRes.isUpgraded, isTrue);
    });
  });
}
