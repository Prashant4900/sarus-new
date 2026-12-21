import 'dart:io';
import 'dart:typed_data';

import 'package:relic/relic.dart' as relic;
import 'package:sarus/sarus.dart';
import 'package:test/test.dart';

import 'support/http_helper.dart';

final user = ContextProperty<String>();

class _Auth extends SarusMiddleware {
  const new();

  @override
  Future<Result> handle(Request request, Handler next) async {
    if (request.headers['authorization']?.firstOrNull != 'Bearer secret') {
      throw const UnauthorizedException();
    }
    user[request] = 'alice';
    return await next(request);
  }
}

class _Endpoint extends SarusEndpoint {
  const new();

  @override
  String get path => '/:id';

  @override
  List<SarusMiddleware> get middlewares => const [_Auth()];

  @override
  Map<Method, Handler> get handlers => {Method.get: _get, Method.post: _post};

  Response _get(Request request) => Response.json({
    'id': request.rawPathParameters[#id],
    'user': user.get(request),
  });

  Future<Response> _post(Request request) async =>
      Response.json(await request.jsonMap());
}

class _Controller extends SarusController {
  const new();
  @override
  String get prefix => '/items';
  @override
  List<SarusEndpoint> get endpoints => const [_Endpoint()];
}

class _Feature extends SarusRouter {
  const new() : super(prefix: '/api');
  @override
  List<SarusController> get controllers => const [_Controller()];
}

class _App extends SarusApplication {
  int setupCount = 0;
  @override
  bool get logRequests => false;
  @override
  CorsConfig get cors =>
      const CorsConfig(allowedOrigins: ['https://example.com']);
  @override
  List<SarusRouter> get routers => const [_Feature()];
  @override
  List<SarusMiddleware> get middlewares => const [
    RequestIdMiddleware(),
    SecurityHeadersMiddleware(),
  ];
  @override
  void setup() => setupCount++;
  @override
  void routes(RelicRouter router) {
    router
      ..post('/echo', (request) async {
        final value = await request.jsonMap();
        return relic.Response.ok(
          body: relic.Body.fromString(value['text'] as String),
        );
      })
      ..post('/value', (request) async => Response.json(await request.json()))
      ..post(
        '/limited',
        (request) async => Response.json(await request.jsonMap(maxLength: 16)),
      )
      ..get(
        '/native',
        (_) => relic.Response.ok(body: relic.Body.fromString('native')),
      )
      ..post('/form', (request) async {
        final form = await request.urlEncodedForm();
        return Response.json({
          'name': form.fields.get(const StringFormField('name')),
        });
      })
      ..get('/error', (_) => throw const BadRequestException('Invalid'));
  }
}

void main() {
  test('response constructors use native Relic bodies and headers', () async {
    final json = Response.json(
      {'ok': true},
      statusCode: 201,
      headers: Headers.fromMap({
        'x-custom': ['a', 'b'],
      }),
    );
    expect(json, isA<relic.Response>());
    expect(json.statusCode, 201);
    expect(json.mimeType, MimeType.json);
    expect(json.headers['x-custom'], ['a', 'b']);
    expect(await json.readAsJson(), {'ok': true});

    final text = Response.text('héllo');
    expect(text.mimeType, MimeType.plainText);
    expect(await text.readAsString(), 'héllo');
    final html = Response.html('<p>Hi</p>');
    expect(html.mimeType, MimeType.html);
    expect(await html.readAsString(), '<p>Hi</p>');
    final data = Uint8List.fromList([1, 2, 3]);
    final bytes = Response.bytes(data, mimeType: MimeType.octetStream);
    expect(await bytes.body.readAll(), data);
    final stream = Response.stream(
      Stream.value(data),
      contentLength: data.length,
    );
    expect(stream.body.contentLength, 3);
    expect(await stream.body.readAll(), data);
    expect(Response.noContent().statusCode, 204);
    expect(
      Response.found(Uri.parse('/next')).headers.location,
      Uri.parse('/next'),
    );
  });

  test('request JSON helper accepts any JSON value', () async {
    final client = SarusTestClient(_App());
    final response = await client.post('/value', json: [1, 2, 3]);
    expect(await response.readAsJson(), [1, 2, 3]);
  });

  test('uses Relic requests and responses and shares setup', () async {
    final app = _App();
    final client = SarusTestClient(app);
    final responses = await Future.wait([
      client.get('/native'),
      client.post('/echo', json: {'text': 'hello'}),
    ]);
    expect(app.setupCount, 1);
    expect(app.isRunning, isFalse);
    expect(responses[0], isA<relic.Response>());
    expect(await responses[0].readAsString(), 'native');
    expect(await responses[1].readAsString(), 'hello');
    expect(responses[0].headers['x-request-id'], isNotEmpty);
    expect(responses[0].headers['x-content-type-options'], ['nosniff']);
  });

  test('native route graph, explicit verbs and scoped middleware', () async {
    final client = SarusTestClient(_App());
    final denied = await client.get('/api/items/42');
    expect(denied.statusCode, 401);
    final allowed = await client.get(
      '/api/items/42',
      headers: {'authorization': 'Bearer secret'},
    );
    expect(await allowed.readAsJson(), {'id': '42', 'user': 'alice'});
    final unsupported = await client.delete('/api/items/42');
    expect(unsupported.statusCode, 405);
    expect(
      unsupported.headers.allow,
      containsAll([Method.get, Method.head, Method.post]),
    );
  });

  test('JSON errors, limits and CORS apply to native responses', () async {
    final client = SarusTestClient(_App());
    final malformed = await client.post('/echo', body: '{');
    expect(malformed.statusCode, 400);
    final large = await client.post('/limited', json: {'text': 'x' * 40});
    expect(large.statusCode, 413);
    final error = await client.get(
      '/error',
      headers: {'origin': 'https://example.com'},
    );
    expect(await error.readAsJson(), {'error': 'Invalid'});
    expect(error.headers['access-control-allow-origin'], [
      'https://example.com',
    ]);
    expect(error.headers['x-request-id'], isNotEmpty);
    final preflight = await client.options('/native');
    expect(preflight.statusCode, 204);
  });

  test('uses Relic native form parsing and native error responses', () async {
    final client = SarusTestClient(_App());
    final form = await client.post(
      '/form',
      body: 'name=alice',
      headers: {'content-type': 'application/x-www-form-urlencoded'},
    );
    expect(await form.readAsJson(), {'name': 'alice'});
    final unsupported = await client.post('/form', body: 'name=alice');
    expect(unsupported.statusCode, 415);
  });

  test(
    'network requests use the same Relic pipeline and HEAD framing',
    () async {
      final app = _App();
      final server = await app.start(
        host: InternetAddress.loopbackIPv4,
        port: 0,
      );
      addTearDown(app.stop);
      expect(server, isA<RelicServer>());
      final (status, body, _) = await sendHttp('GET', server.port, '/native');
      expect(status, 200);
      expect(body, 'native');
      final (headStatus, headBody, headers) = await sendHttp(
        'HEAD',
        server.port,
        '/native',
      );
      expect(headStatus, 200);
      expect(headBody, isEmpty);
      expect(headers.contentLength, 6);
    },
  );
}
