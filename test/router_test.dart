import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:sarus/sarus.dart';
import 'package:test/test.dart';

Future<(int, String)> _send(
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
    return (response.statusCode, responseBody);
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

void main() {
  group('Router, Controller, Endpoint, Middleware, Request', () {
    test('resolves nested routers, middleware, params, and body', () async {
      final log = <String>[];
      final app = _TestApp(log);
      await app.start(host: InternetAddress.loopbackIPv4, port: 0);
      addTearDown(app.stop);

      // Endpoint GET + full middleware pipeline order.
      final (pingStatus, pingBody) = await _send(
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

      // Endpoint POST & unimplemented DELETE -> 405.
      final (postPingStatus, postPingBody) = await _send(
        'POST',
        app.boundPort,
        '/api/v1/users/ping',
      );
      expect(postPingStatus, HttpStatus.created);
      expect(jsonDecode(postPingBody), {'posted': true});

      final (deletePingStatus, deletePingBody) = await _send(
        'DELETE',
        app.boundPort,
        '/api/v1/users/ping',
      );
      expect(deletePingStatus, HttpStatus.methodNotAllowed);
      expect(jsonDecode(deletePingBody), {'error': 'Method Not Allowed'});

      // Static route /me beats /:id and enforces AuthMiddleware HttpException.
      final (unauthStatus, unauthBody) = await _send(
        'GET',
        app.boundPort,
        '/api/v1/users/me',
      );
      expect(unauthStatus, HttpStatus.unauthorized);
      expect(jsonDecode(unauthBody), {'error': 'Invalid token'});

      final (meStatus, meBody) = await _send(
        'GET',
        app.boundPort,
        '/api/v1/users/me',
        headers: {HttpHeaders.authorizationHeader: 'Bearer secret'},
      );
      expect(meStatus, HttpStatus.ok);
      expect(jsonDecode(meBody), {'user': 'alice'});

      // Path param + query param.
      final (userStatus, userBody) = await _send(
        'GET',
        app.boundPort,
        '/api/v1/users/42?tab=profile',
      );
      expect(userStatus, HttpStatus.ok);
      expect(jsonDecode(userBody), {'id': '42', 'tab': 'profile'});

      // JSON body caching + malformed JSON -> 400 Bad Request.
      final (createStatus, createBody) = await _send(
        'POST',
        app.boundPort,
        '/api/v1/users',
        body: '{"name":"sarus"}',
      );
      expect(createStatus, HttpStatus.created);
      expect(jsonDecode(createBody), {'created': 'sarus'});

      final (badJsonStatus, badJsonBody) = await _send(
        'POST',
        app.boundPort,
        '/api/v1/users',
        body: '{invalid',
      );
      expect(badJsonStatus, HttpStatus.badRequest);
      expect(jsonDecode(badJsonBody), {'error': 'Invalid JSON request body.'});
    });

    test('detects circular sub-router dependencies on startup', () async {
      final a = _CyclicRouter();
      final b = _CyclicRouter();
      a.peer = b;
      b.peer = a;

      final app = _CyclicApp(a);
      await expectLater(
        () => app.start(host: InternetAddress.loopbackIPv4, port: 0),
        throwsStateError,
      );
    });

    test('detects duplicate routes on startup', () async {
      final app = _DuplicateApp();
      await expectLater(
        () => app.start(host: InternetAddress.loopbackIPv4, port: 0),
        throwsStateError,
      );
    });
  });
}
