import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:sarus/sarus.dart';
import 'package:test/test.dart';

Future<(int, String, HttpHeaders)> _send(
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

class _TraceMiddleware extends SarusMiddleware {
  const new(this.label, this.log);

  final String label;
  final List<String> log;

  @override
  Future<Response> handle(Request request, NextHandler next) async {
    log.add('before:$label');
    final response = await next(request);
    log.add('after:$label');
    return response;
  }
}

class _AttachUserMiddleware extends SarusMiddleware {
  const new();

  @override
  FutureOr<Response> handle(Request request, NextHandler next) {
    final token = request.headers.value(HttpHeaders.authorizationHeader);
    if (token != 'Bearer secret') {
      throw const UnauthorizedException('Invalid token');
    }
    request.set<String>('alice');
    return next(request);
  }
}

class _PingEndpoint extends SarusEndpoint {
  const new(this.log);

  final List<String> log;

  @override
  String get path => '/ping';

  @override
  List<SarusMiddleware> get middlewares => [_TraceMiddleware('endpoint', log)];

  @override
  Future<Response> get(Request request) async {
    log.add('handler:ping:get');
    return Response.json({'pong': true});
  }

  @override
  Response post(Request request) {
    log.add('handler:ping:post');
    return Response.json({'posted': true}, statusCode: HttpStatus.created);
  }
}

class _UsersController extends SarusController {
  new(this.log);

  final List<String> log;

  @override
  String get prefix => '/users';

  @override
  List<SarusMiddleware> get middlewares => [
    _TraceMiddleware('controller', log),
  ];

  @override
  List<SarusEndpoint> get endpoints => [_PingEndpoint(log)];

  @override
  void routes(SarusRouter router) {
    router
      ..get('/me', _me, middlewares: [const _AttachUserMiddleware()])
      ..get('/:id', _byId)
      ..post('/', _create);
  }

  Response _me(Request request) {
    return Response.json({'user': request.get<String>()});
  }

  Response _byId(Request request) {
    return Response.json({
      'id': request.param('id'),
      'tab': request.query('tab'),
    });
  }

  Future<Response> _create(Request request) async {
    final payload = await request.jsonMap();
    // Calling jsonMap a second time uses cached body safely.
    final again = await request.jsonMap();
    expect(again['name'], payload['name']);
    return Response.json({'created': payload['name']}, statusCode: 201);
  }
}

class _V1Router extends SarusRouter {
  new(this.log);

  final List<String> log;

  @override
  String get prefix => '/v1';

  @override
  List<SarusMiddleware> get middlewares => [_TraceMiddleware('v1', log)];

  @override
  List<SarusController> get controllers => [_UsersController(log)];
}

class _ApiRouter extends SarusRouter {
  new(this.log);

  final List<String> log;

  @override
  String get prefix => '/api';

  @override
  List<SarusMiddleware> get middlewares => [_TraceMiddleware('api', log)];

  @override
  List<SarusRouter> get routers => [_V1Router(log)];
}

class _TestApp extends SarusApplication {
  new(this.log);

  final List<String> log;

  @override
  List<SarusMiddleware> get middlewares => [
    SarusMiddleware.inline((request, next) async {
      log.add('before:app');
      final response = await next(request);
      log.add('after:app');
      return response;
    }),
  ];

  @override
  List<SarusRouter> get routers => [_ApiRouter(log)];
}

class _CyclicRouter extends SarusRouter {
  late final SarusRouter peer;

  @override
  List<SarusRouter> get routers => [peer];
}

class _CyclicApp extends SarusApplication {
  new(this.root);

  final SarusRouter root;

  @override
  List<SarusRouter> get routers => [root];
}

class _DuplicateApp extends SarusApplication {
  @override
  void routes(SarusRouter router) {
    router
      ..get('/dup', (_) => Response.text('a'))
      ..get('/dup', (_) => Response.text('b'));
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

class _RfcRoutingApp extends SarusApplication {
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
  group('SarusRouter, Controller, Endpoint, and Middleware graph', () {
    test(
      'resolves nested routers, middleware order, params, and body',
      () async {
        final log = <String>[];
        final app = _TestApp(log);
        await app.start(host: InternetAddress.loopbackIPv4, port: 0);
        addTearDown(app.stop);

        final (pingStatus, pingBody, _) = await _send(
          'GET',
          app.boundPort,
          '/api/v1/users/ping',
        );
        expect(pingStatus, HttpStatus.ok);
        expect(jsonDecode(pingBody), {'pong': true});
        expect(log, [
          'before:app',
          'before:api',
          'before:v1',
          'before:controller',
          'before:endpoint',
          'handler:ping:get',
          'after:endpoint',
          'after:controller',
          'after:v1',
          'after:api',
          'after:app',
        ]);

        final (postPingStatus, postPingBody, _) = await _send(
          'POST',
          app.boundPort,
          '/api/v1/users/ping',
        );
        expect(postPingStatus, HttpStatus.created);
        expect(jsonDecode(postPingBody), {'posted': true});

        final (deletePingStatus, deletePingBody, _) = await _send(
          'DELETE',
          app.boundPort,
          '/api/v1/users/ping',
        );
        expect(deletePingStatus, HttpStatus.methodNotAllowed);
        expect(jsonDecode(deletePingBody), {'error': 'Method Not Allowed'});

        final (unauthStatus, unauthBody, _) = await _send(
          'GET',
          app.boundPort,
          '/api/v1/users/me',
        );
        expect(unauthStatus, HttpStatus.unauthorized);
        expect(jsonDecode(unauthBody), {'error': 'Invalid token'});

        final (meStatus, meBody, _) = await _send(
          'GET',
          app.boundPort,
          '/api/v1/users/me',
          headers: {HttpHeaders.authorizationHeader: 'Bearer secret'},
        );
        expect(meStatus, HttpStatus.ok);
        expect(jsonDecode(meBody), {'user': 'alice'});

        final (userStatus, userBody, _) = await _send(
          'GET',
          app.boundPort,
          '/api/v1/users/42?tab=profile',
        );
        expect(userStatus, HttpStatus.ok);
        expect(jsonDecode(userBody), {'id': '42', 'tab': 'profile'});

        final (createStatus, createBody, _) = await _send(
          'POST',
          app.boundPort,
          '/api/v1/users',
          body: '{"name":"sarus"}',
        );
        expect(createStatus, HttpStatus.created);
        expect(jsonDecode(createBody), {'created': 'sarus'});

        final (badJsonStatus, badJsonBody, _) = await _send(
          'POST',
          app.boundPort,
          '/api/v1/users',
          body: '{invalid',
        );
        expect(badJsonStatus, HttpStatus.badRequest);
        expect(jsonDecode(badJsonBody), {
          'error': 'Invalid JSON request body.',
        });
      },
    );

    test(
      'validates method names, cycles, duplicates, and collisions',
      () async {
        expect(
          () => SarusRouter()..add(' ', '/x', (_) => Response.text('x')),
          throwsArgumentError,
        );
        expect(
          () => SarusRouter()..add('FOOBAR', '/x', (_) => Response.text('x')),
          throwsArgumentError,
        );

        final a = _CyclicRouter();
        final b = _CyclicRouter();
        a.peer = b;
        b.peer = a;
        await expectLater(
          () =>
              _CyclicApp(a).start(host: InternetAddress.loopbackIPv4, port: 0),
          throwsStateError,
        );

        await expectLater(
          () => _DuplicateApp().start(
            host: InternetAddress.loopbackIPv4,
            port: 0,
          ),
          throwsStateError,
        );

        final routeFirst = SarusRouter()
          ..get('/collide', (_) => Response.text('route'))
          ..endpoint(const _HeadTestEndpoint())
          ..get('/ep', (_) => Response.text('boom'));
        expect(routeFirst.compile, throwsStateError);

        final endpointFirst = SarusRouter()
          ..endpoint(const _HeadTestEndpoint())
          ..post('/ep', (_) => Response.text('boom'));
        expect(endpointFirst.compile, throwsStateError);
      },
    );
  });

  group('RFC 9110 route matching & method dispatch', () {
    test(
      'handles precedence, wildcards, HEAD, 405 Allow, trailing slash, and %ZZ',
      () async {
        final app = _RfcRoutingApp();
        await app.start(host: InternetAddress.loopbackIPv4, port: 0);
        addTearDown(app.stop);

        final (litStatus, litBody, _) = await _send(
          'GET',
          app.boundPort,
          '/items/special/',
        );
        expect(litStatus, HttpStatus.ok);
        expect(litBody, 'literal');

        final (btStatus, btBody, _) = await _send(
          'GET',
          app.boundPort,
          '/items/special/details',
        );
        expect(btStatus, HttpStatus.ok);
        expect(btBody, 'param:special');

        final (postSpecialStatus, postSpecialBody, _) = await _send(
          'POST',
          app.boundPort,
          '/items/special',
        );
        expect(postSpecialStatus, HttpStatus.ok);
        expect(postSpecialBody, 'post:special');

        final (decStatus, decBody, _) = await _send(
          'GET',
          app.boundPort,
          '/items/hello%20world',
        );
        expect(decStatus, HttpStatus.ok);
        expect(decBody, 'id:hello world');

        final compiled =
            (SarusRouter()..get('/items/:id', (_) => Response.text('ok')))
                .compile();
        expect(
          () => compiled.match('GET', '/items/%ZZ'),
          throwsA(isA<BadRequestException>()),
        );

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

        final (headStatus, headBody, headHeaders) = await _send(
          'HEAD',
          app.boundPort,
          '/items/42',
        );
        expect(headStatus, HttpStatus.ok);
        expect(headBody, isEmpty);
        expect(headHeaders.contentLength, 5);

        final (expHeadStatus, _, expHeadHeaders) = await _send(
          'HEAD',
          app.boundPort,
          '/explicit-head',
        );
        expect(expHeadStatus, HttpStatus.noContent);
        expect(expHeadHeaders.value('x-head'), 'explicit');

        final (mnaStatus, mnaBody, mnaHeaders) = await _send(
          'DELETE',
          app.boundPort,
          '/items/42',
        );
        expect(mnaStatus, HttpStatus.methodNotAllowed);
        expect(jsonDecode(mnaBody), {'error': 'Method Not Allowed'});
        expect(mnaHeaders.value('allow'), 'GET, HEAD, POST');

        final (anyStatus, anyBody, _) = await _send(
          'PATCH',
          app.boundPort,
          '/any',
        );
        expect(anyStatus, HttpStatus.ok);
        expect(anyBody, 'any:PATCH');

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
        final app = _RfcRoutingApp(corsConfig: const CorsConfig());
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
