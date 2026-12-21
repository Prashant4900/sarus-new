import 'dart:io';

import 'package:sarus/sarus.dart';
import 'package:test/test.dart';

class _Trace extends MiddlewareObject {
  const new(this.name, this.events);

  final String name;
  final List<String> events;

  @override
  Handler call(Handler next) => (request) async {
    events.add('$name:in');
    final result = await next(request);
    events.add('$name:out');
    return result;
  };
}

class _DenyMiddleware extends MiddlewareObject {
  const new();

  @override
  Handler call(Handler next) => createMiddleware(
    onRequest: (request) {
      if (request.url.path == '/denied') throw const ForbiddenException();
      return null;
    },
  )(next);
}

class _ScopedMiddleware extends MiddlewareObject {
  const new();

  @override
  void injectIn(RelicRouter router) => router.use('/scoped', call);

  @override
  Handler call(Handler next) => createMiddleware(
    onResponse: (response) => response.copyWith(
      headers: response.headers.transform((headers) {
        headers['x-custom-scope'] = ['ran'];
      }),
    ),
  )(next);
}

class _Endpoint extends SarusEndpoint {
  new(this.events);
  final List<String> events;

  @override
  String get path => '/:id';

  @override
  List<MiddlewareObject> get middlewares => [
    _Trace('endpoint1', events),
    _Trace('endpoint2', events),
  ];

  @override
  Map<Method, Handler> get handlers => {Method.get: _get, Method.post: _get};

  Response _get(Request request) {
    events.add('handler');
    return Response.json({'id': request.rawPathParameters[#id]});
  }
}

class _TailEndpoint extends SarusEndpoint {
  const new();
  @override
  String get path => '/files/**';
  @override
  Map<Method, Handler> get handlers => {
    Method.get: (request) => Response.json(request.remainingPath.segments),
  };
}

class _Controller extends SarusController {
  new(this.events);
  final List<String> events;

  @override
  String get prefix => '/items';

  @override
  List<MiddlewareObject> get middlewares => [_Trace('controller', events)];

  @override
  List<SarusEndpoint> get endpoints => [
    _Endpoint(events),
    const _TailEndpoint(),
  ];

  @override
  void routes(RelicRouter router) {
    router
      ..post('/me', (_) => Response.text('literal'))
      ..get('/head', (_) => Response.text('GET'))
      ..head('/head', (_) => Response(202))
      ..options('/explicit', (_) => Response.notFound());
  }
}

class _Child extends SarusRouter {
  new(this.events);
  final List<String> events;

  @override
  List<MiddlewareObject> get middlewares => [_Trace('child', events)];

  @override
  List<SarusController> get controllers => [_Controller(events)];
}

class _Feature extends SarusRouter {
  new(this.events) : super(prefix: '/api');
  final List<String> events;

  @override
  List<MiddlewareObject> get middlewares => [
    _Trace('feature1', events),
    _Trace('feature2', events),
    const _ScopedMiddleware(),
  ];

  @override
  List<SarusRouter> get routers => [_Child(events)];

  @override
  void routes(RelicRouter router) {
    router
      ..get('/public', (_) => Response.text('public'))
      ..get('/scoped', (_) => Response.text('scoped'));
  }
}

class _App extends SarusApplication {
  final events = <String>[];

  @override
  bool get logRequests => false;

  @override
  CorsConfig get cors => const CorsConfig();

  @override
  List<MiddlewareObject> get middlewares => [
    _Trace('global1', events),
    _Trace('global2', events),
    const RequestIdMiddleware(),
    const SecurityHeadersMiddleware(),
    const _DenyMiddleware(),
  ];

  @override
  List<SarusRouter> get routers => [_Feature(events)];

  @override
  void routes(RelicRouter router) {
    router
      ..get('/outside', (_) => Response.text('outside'))
      ..get('/native-middleware', (_) => Response.text('native'))
      ..use(
        '/native-middleware',
        createMiddleware(
          onResponse: (response) => response.copyWith(
            headers: response.headers.transform(
              (headers) => headers['x-native-middleware'] = ['ran'],
            ),
          ),
        ),
      )
      ..get('/denied', (_) => throw StateError('Unexpected handler call'))
      ..get(
        '/upgrade',
        (_) => WebSocketUpgrade((socket) => socket.sendText('ready')),
      )
      ..fallback = (_) => Response.text('custom fallback', statusCode: 404);
  }
}

class _SharedController extends SarusController {
  const new(this.route);
  final String route;

  @override
  String get prefix => '/shared';

  @override
  void routes(RelicRouter router) {
    router.get(route, (_) => Response.text(route));
  }
}

class _SharedApp extends SarusApplication {
  new({this.duplicate = false});
  final bool duplicate;

  @override
  bool get logRequests => false;

  @override
  List<SarusController> get controllers => [
    const _SharedController('/one'),
    _SharedController(duplicate ? '/one' : '/two'),
  ];
}

void main() {
  test(
    'global, feature, controller and endpoint middleware run in order',
    () async {
      final app = _App();
      final client = SarusTestClient(app);
      final response = await client.get('/api/items/42');
      expect(await response.readAsJson(), {'id': '42'});
      expect(app.events, [
        'global1:in',
        'global2:in',
        'feature1:in',
        'feature2:in',
        'child:in',
        'controller:in',
        'endpoint1:in',
        'endpoint2:in',
        'handler',
        'endpoint2:out',
        'endpoint1:out',
        'controller:out',
        'child:out',
        'feature2:out',
        'feature1:out',
        'global2:out',
        'global1:out',
      ]);
      app.events.clear();
      expect((await client.get('/api/public')).statusCode, 200);
      expect(app.events, [
        'global1:in',
        'global2:in',
        'feature1:in',
        'feature2:in',
        'child:in',
        'child:out',
        'feature2:out',
        'feature1:out',
        'global2:out',
        'global1:out',
      ]);
      app.events.clear();
      expect((await client.get('/outside')).statusCode, 200);
      expect(app.events, [
        'global1:in',
        'global2:in',
        'global2:out',
        'global1:out',
      ]);
    },
  );

  test(
    'matches explicit methods, literal precedence, tails and method misses',
    () async {
      final app = _App();
      final client = SarusTestClient(app);
      final post = await client.post('/api/items/42');
      expect(await post.readAsJson(), {'id': '42'});
      app.events.clear();
      final miss = await client.get('/api/items/me');
      expect(miss.statusCode, 405);
      expect(miss.headers.allow, [Method.post]);
      expect(app.events, [
        'global1:in',
        'global2:in',
        'global2:out',
        'global1:out',
      ]);
      final literal = await client.post('/api/items/me');
      expect(await literal.readAsString(), 'literal');
      final tail = await client.get('/api/items/files/nested/file.txt');
      expect(await tail.readAsJson(), ['nested', 'file.txt']);
      final implicitHead = await client.head('/api/items/42');
      expect(implicitHead.statusCode, 200);
      final explicitHead = await client.head('/api/items/head');
      expect(explicitHead.statusCode, 202);
      final native = await client.get('/native-middleware');
      expect(native.headers['x-native-middleware'], ['ran']);
    },
  );

  test('feature injection honors the native middleware custom path', () async {
    final client = SarusTestClient(_App());
    final scoped = await client.get('/api/scoped');
    expect(scoped.headers['x-custom-scope'], ['ran']);
    final public = await client.get('/api/public');
    expect(public.headers['x-custom-scope'], isNull);
  });

  test(
    'preserves custom fallback, explicit OPTIONS and global error headers',
    () async {
      final app = _App();
      final client = SarusTestClient(app);
      final missing = await client.get('/missing');
      expect(missing.statusCode, 404);
      expect(await missing.readAsString(), 'custom fallback');
      expect(missing.headers['x-request-id'], isNotEmpty);
      final explicit = await client.options('/api/items/explicit');
      expect(explicit.statusCode, 404);
      expect((await client.options('/api/items/42')).statusCode, 204);
      final denied = await client.get('/denied');
      expect(denied.statusCode, 403);
      expect(denied.headers['x-request-id'], isNotEmpty);
      expect(denied.headers['x-content-type-options'], ['nosniff']);
      expect(denied.headers['access-control-allow-origin'], ['*']);
    },
  );

  test(
    'co-located controllers use native route grouping and conflict detection',
    () async {
      final client = SarusTestClient(_SharedApp());
      expect(await (await client.get('/shared/one')).readAsString(), '/one');
      expect(await (await client.get('/shared/two')).readAsString(), '/two');
      await expectLater(
        _SharedApp(duplicate: true).buildHandler(),
        throwsArgumentError,
      );
    },
  );

  test('native upgrade results pass through global middleware', () async {
    final app = _App();
    await app.start(host: InternetAddress.loopbackIPv4, port: 0);
    addTearDown(app.stop);
    final httpClient = HttpClient()..findProxy = (_) => 'DIRECT';
    addTearDown(() => httpClient.close(force: true));
    final socket = await WebSocket.connect(
      'ws://127.0.0.1:${app.boundPort}/upgrade',
      customClient: httpClient,
    );
    addTearDown(socket.close);
    expect(await socket.first, 'ready');
  });
}
