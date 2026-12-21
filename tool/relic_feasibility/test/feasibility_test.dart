import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:relic/relic.dart';
import 'package:sarus/sarus.dart' as sarus;
import 'package:test/fake.dart';
import 'package:test/test.dart';

const timeout = Duration(seconds: 5);

Response _json(Object? value, {int status = 200, Headers? headers}) => Response(
  status,
  body: Body.fromString(jsonEncode(value), mimeType: MimeType.json),
  headers: headers,
);

Future<RelicServer> _serve(Handler handler) async {
  final server = RelicServer(
    () => IOAdapter.bind(InternetAddress.loopbackIPv4),
  );
  await server.mountAndStart(handler);
  addTearDown(() => server.close(force: true));
  return server;
}

HttpClient _client() {
  final client = HttpClient()
    ..connectionTimeout = timeout
    ..findProxy = (_) => 'DIRECT';
  addTearDown(() => client.close(force: true));
  return client;
}

Future<({int status, String text, HttpHeaders headers})> _request(
  int port,
  String path, {
  String method = 'GET',
  Map<String, String> headers = const {},
  String? body,
}) async {
  final client = _client();
  final request = await client.open(method, '127.0.0.1', port, path);
  request.followRedirects = false;
  headers.forEach(request.headers.set);
  if (body != null) request.write(body);
  final response = await request.close().timeout(timeout);
  return (
    status: response.statusCode,
    text: await utf8.decodeStream(response).timeout(timeout),
    headers: response.headers,
  );
}

void main() {
  group('Routing and middleware', () {
    test(
      'routes nested paths, applies scopes, and returns Allow and HEAD',
      () async {
        final trace = <String>[];
        final user = ContextProperty<String>('user');
        Middleware scope(String label) =>
            (next) => (request) async {
              trace.add('before:$label');
              if (label == 'app') user[request] = 'alice';
              final result = await next(request);
              trace.add('after:$label');
              return result;
            };
        final router = RelicRouter()
          ..get('/api/users/:id', (request) {
            trace.add('handler');
            return _json({
              'id': request.rawPathParameters[#id],
              'user': user.get(request),
              'tab': request.url.queryParameters['tab'],
            });
          })
          ..use('/api/users', scope('controller'))
          ..use('/api', scope('router'));
        final server = await _serve(scope('app')(router.asHandler));
        final get = await _request(server.port, '/api/users/42?tab=profile');
        expect(get.status, 200);
        expect(jsonDecode(get.text), {
          'id': '42',
          'user': 'alice',
          'tab': 'profile',
        });
        expect(trace, [
          'before:app',
          'before:router',
          'before:controller',
          'handler',
          'after:controller',
          'after:router',
          'after:app',
        ]);
        final head = await _request(
          server.port,
          '/api/users/42',
          method: 'HEAD',
        );
        expect(head.status, 200);
        expect(head.text, isEmpty);
        expect(head.headers.contentLength, greaterThan(0));
        final miss = await _request(
          server.port,
          '/api/users/42',
          method: 'DELETE',
        );
        expect(miss.status, 405);
        expect(
          miss.headers.value('allow')!.split(',').map((s) => s.trim()),
          unorderedEquals(['GET', 'HEAD']),
        );
        expect((await _request(server.port, '/missing')).status, 404);
      },
    );

    test(
      'documents route selection incompatibility against original Sarus',
      () {
        final original = sarus.SarusRouter()
          ..get('/users/:id', (_) => sarus.Response.text('parameter'))
          ..post('/users/me', (_) => sarus.Response.text('literal'));
        final migrated = RelicRouter()
          ..get('/users/:id', (_) => Response.ok())
          ..post('/users/me', (_) => Response.ok());
        expect(
          original.compile().match('GET', '/users/me')!.isMethodNotAllowed,
          isFalse,
        );
        expect(
          migrated.lookup(Method.get, '/users/me'),
          isA<MethodMiss<Handler>>(),
        );
      },
    );

    test('documents wildcard conflict and named-tail migration', () {
      final original = sarus.SarusRouter()
        ..get('/files/:id', (_) => const sarus.Response.empty())
        ..get('/files/*', (_) => const sarus.Response.empty());
      expect(original.compile, returnsNormally);
      final router = RelicRouter()..get('/files/:id', (_) => Response.ok());
      expect(
        () => router.get('/files/*', (_) => Response.ok()),
        throwsArgumentError,
      );
      final tails = RelicRouter()..get('/files/**', (_) => Response.ok());
      final match =
          tails.lookup(Method.get, '/files/a/b') as RouterMatch<Handler>;
      expect(match.remaining.segments, ['a', 'b']);
    });

    test('application error mapping can preserve response headers', () async {
      Handler errorBoundary(Handler next) => (request) async {
        try {
          return await next(request);
        } on FormatException {
          return _json({'error': 'Invalid input'}, status: 400);
        }
      };
      Handler decorate(Handler next) => (request) async {
        final result = await next(request);
        if (result is! Response) return result;
        return result.copyWith(
          headers: result.headers.transform((headers) {
            headers['x-request-id'] = ['request-1'];
            headers['access-control-allow-origin'] = ['https://example.test'];
            headers['set-cookie'] = ['a=1; Path=/', 'b=2; Path=/'];
          }),
        );
      };
      final router = RelicRouter()
        ..get('/invalid', (_) => throw const FormatException());
      final server = await _serve(decorate(errorBoundary(router.asHandler)));
      final result = await _request(server.port, '/invalid');
      expect(result.status, 400);
      expect(jsonDecode(result.text), {'error': 'Invalid input'});
      expect(result.headers.value('x-request-id'), 'request-1');
      expect(
        result.headers.value('access-control-allow-origin'),
        'https://example.test',
      );
      expect(result.headers['set-cookie'], hasLength(2));
      final missing = await _request(server.port, '/missing');
      expect(missing.status, 404);
      expect(missing.headers.value('x-request-id'), 'request-1');
    });
  });

  group('Bodies and uploads', () {
    test(
      'reads JSON once and supports shared buffered convenience reads',
      () async {
        final server = await _serve((request) async {
          final buffer = request.body.readAll(maxLength: 1024);
          final reads = await Future.wait([
            Future.value(buffer),
            Future.value(buffer),
          ]);
          expect(identical(reads.first, reads.last), isTrue);
          expect(() => request.body.read(), throwsStateError);
          return _json(jsonDecode(utf8.decode(reads.first)) as Object?);
        });
        final result = await _request(
          server.port,
          '/',
          method: 'POST',
          headers: {'content-type': 'application/json'},
          body: '{"name":"Sarus"}',
        );
        expect(result.status, 200);
        expect(jsonDecode(result.text), {'name': 'Sarus'});
      },
    );

    test('streams request chunks before the client finishes sending', () async {
      final firstChunk = Completer<void>();
      final server = await _serve((request) async {
        final bytes = <int>[];
        await for (final chunk in request.read(maxLength: 1024)) {
          bytes.addAll(chunk);
          if (!firstChunk.isCompleted) firstChunk.complete();
        }
        return Response.ok(body: Body.fromData(Uint8List.fromList(bytes)));
      });
      final request = await _client().post('127.0.0.1', server.port, '/');
      request
        ..bufferOutput = false
        ..write('first');
      await request.flush();
      await firstChunk.future.timeout(timeout);
      request.write('second');
      final response = await request.close().timeout(timeout);
      expect(await utf8.decodeStream(response), 'firstsecond');
    });

    test(
      'enforces a streaming body limit and allows JSON 413 mapping',
      () async {
        final server = await _serve((request) async {
          try {
            await request.body.readAll(maxLength: 4);
            return Response.ok();
          } on MaxBodySizeExceeded {
            return _json({'error': 'Payload too large'}, status: 413);
          }
        });
        final over = await _request(
          server.port,
          '/',
          method: 'POST',
          body: '12345',
        );
        expect(over.status, 413);
        expect(jsonDecode(over.text), {'error': 'Payload too large'});
        expect(
          (await _request(
            server.port,
            '/',
            method: 'POST',
            body: '1234',
          )).status,
          200,
        );
      },
    );

    test('streams response before the producer completes', () async {
      final release = Completer<void>();
      addTearDown(() {
        if (!release.isCompleted) release.complete();
      });
      Stream<Uint8List> chunks() async* {
        yield Uint8List.fromList(utf8.encode('first\n'));
        await release.future;
        yield Uint8List.fromList(utf8.encode('second\n'));
      }

      final server = await _serve(
        (_) => Response.ok(
          body: Body.fromDataStream(chunks(), mimeType: MimeType.plainText),
        ),
      );
      final request = await _client().get('127.0.0.1', server.port, '/');
      final response = await request.close().timeout(timeout);
      final lines = StreamIterator(
        response.transform(utf8.decoder).transform(const LineSplitter()),
      );
      addTearDown(lines.cancel);
      expect(await lines.moveNext().timeout(timeout), isTrue);
      expect(lines.current, 'first');
      release.complete();
      expect(await lines.moveNext().timeout(timeout), isTrue);
      expect(lines.current, 'second');
      expect(await lines.moveNext().timeout(timeout), isFalse);
    });

    test('parses forms and cleans temporary multipart uploads', () async {
      final uploads = await Directory.systemTemp.createTemp('sarus-uploads-');
      addTearDown(() => uploads.delete(recursive: true));
      final storage = TempUploadStorage(directory: uploads);
      final server = await _serve((request) async {
        try {
          final form = await request.formData(
            limits: const FormLimits(maxFileSize: 5),
            uploadStorage: storage,
          );
          if (form is MultipartFormData) {
            try {
              final file = form.files.get(const FormFile('upload'));
              final contents = await utf8.decodeStream(file.read());
              return _json({
                'name': form.fields.get(const StringFormField('name')),
                'file': file.filename,
                'contents': contents,
              });
            } finally {
              await form.dispose();
            }
          }
          return _json({
            'name': form.fields.get(const StringFormField('name')),
          });
        } on FormException catch (error) {
          return _json({'error': error.message}, status: error.statusCode);
        }
      });
      final form = await _request(
        server.port,
        '/',
        method: 'POST',
        headers: {'content-type': 'application/x-www-form-urlencoded'},
        body: 'name=hello+world',
      );
      expect(jsonDecode(form.text), {'name': 'hello world'});
      String multipart(String file) =>
          '--sarus\r\nContent-Disposition: form-data; name="name"\r\n\r\nAlice\r\n--sarus\r\nContent-Disposition: form-data; name="upload"; filename="demo.txt"\r\nContent-Type: text/plain\r\n\r\n$file\r\n--sarus--\r\n';
      const headers = {'content-type': 'multipart/form-data; boundary=sarus'};
      final accepted = await _request(
        server.port,
        '/',
        method: 'POST',
        headers: headers,
        body: multipart('hello'),
      );
      expect(accepted.status, 200);
      expect(jsonDecode(accepted.text), {
        'name': 'Alice',
        'file': 'demo.txt',
        'contents': 'hello',
      });
      expect(await uploads.list().isEmpty, isTrue);
      final rejected = await _request(
        server.port,
        '/',
        method: 'POST',
        headers: headers,
        body: multipart('longer'),
      );
      expect(rejected.status, 413);
      expect(await uploads.list().isEmpty, isTrue);
    });
  });

  group('Specialized HTTP', () {
    test(
      'serves static files with ranges, validators, HEAD and containment',
      () async {
        final base = await Directory.systemTemp.createTemp(
          'sarus-relic-static-',
        );
        addTearDown(() => base.delete(recursive: true));
        final root = await Directory('${base.path}/public').create();
        await File('${root.path}/demo.txt').writeAsString('hello world');
        await File('${base.path}/outside.txt').writeAsString('secret');
        await Link('${root.path}/escape.txt')
            .create('${base.path}/outside.txt');
        final router = RelicRouter()
          ..injectAt(
            '/assets',
            StaticHandler.directory(
              root,
              cacheControl: (_, _) => CacheControlHeader(maxAge: 60),
            ),
          );
        final server = await _serve(router.asHandler);
        final whole = await _request(server.port, '/assets/demo.txt');
        expect(whole.text, 'hello world');
        final etag = whole.headers.value('etag')!;
        final conditional = await _request(
          server.port,
          '/assets/demo.txt',
          headers: {'if-none-match': etag},
        );
        expect(conditional.status, 304);
        expect(conditional.text, isEmpty);
        final range = await _request(
          server.port,
          '/assets/demo.txt',
          headers: {'range': 'bytes=0-4'},
        );
        expect(range.status, 206);
        expect(range.text, 'hello');
        expect(range.headers.value('content-range'), 'bytes 0-4/11');
        final multi = await _request(
          server.port,
          '/assets/demo.txt',
          headers: {'range': 'bytes=0-1,6-7'},
        );
        expect(multi.status, 206);
        expect(multi.headers.contentType!.mimeType, 'multipart/byteranges');
        final ifRange = await _request(
          server.port,
          '/assets/demo.txt',
          headers: {'range': 'bytes=0-4', 'if-range': '"nonmatching"'},
        );
        expect(ifRange.status, 200);
        expect(ifRange.text, 'hello world');
        final head = await _request(
          server.port,
          '/assets/demo.txt',
          method: 'HEAD',
        );
        expect(head.status, 200);
        expect(head.text, isEmpty);
        expect(head.headers.contentLength, 11);
        expect((await _request(server.port, '/assets/escape.txt')).status, 404);
        expect(
          (await _request(server.port, '/assets/%2e%2e/outside.txt')).status,
          404,
        );
      },
    );

    test(
      'upgrades WebSockets, rejects foreign origins and closes with 1001',
      () async {
        final router = RelicRouter()
          ..get(
            '/socket',
            (_) => WebSocketUpgrade((socket) {
              socket
                ..pingInterval = const Duration(seconds: 30)
                ..sendText('ready');
            }),
          );
        final server = await _serve(router.asHandler);
        final url = 'ws://127.0.0.1:${server.port}/socket';
        await expectLater(
          WebSocket.connect(
            url,
            headers: {'Origin': 'https://foreign.test'},
            customClient: _client(),
          ),
          throwsA(isA<WebSocketException>()),
        );
        final socket = await WebSocket.connect(
          url,
          protocols: ['chat.v1'],
          customClient: _client(),
        );
        addTearDown(socket.close);
        final messages = StreamIterator(socket);
        addTearDown(messages.cancel);
        expect(await messages.moveNext().timeout(timeout), isTrue);
        expect(messages.current, 'ready');
        // Relic's public WebSocketUpgrade has no subprotocol selector.
        expect(socket.protocol, anyOf(isNull, isEmpty));
        final shutdown = server.close(grace: timeout);
        expect(await messages.moveNext().timeout(timeout), isFalse);
        expect(socket.closeCode, 1001);
        await shutdown.timeout(timeout);
      },
    );

    test('supports raw hijacking and complete HTTP response bytes', () async {
      final server = await _serve(
        (_) => Hijack((channel) {
          channel.sink.add(
            Uint8List.fromList(
              utf8.encode(
                'HTTP/1.1 200 OK\r\nContent-Length: 8\r\nConnection: close\r\n\r\nhijacked',
              ),
            ),
          );
          unawaited(channel.sink.close());
        }),
      );
      final response = await _request(server.port, '/');
      expect(response.status, 200);
      expect(response.text, 'hijacked');
    });
  });

  group('Lifecycle and testing', () {
    test('Sarus app answers a Relic HTTP exchange', () async {
      final app = _BridgeApp();
      addTearDown(app.stop);
      // Only a compatibility experiment for ordinary buffered HTTP responses.
      // The eventual facade will share Relic request and result state directly.
      final server = await _serve((request) async {
        final legacyRequest = sarus.Request.test(
          method: request.method.value,
          uri: request.url,
          headers: request.headers.toMap(),
          body: await request.body.readAll(maxLength: app.maxBodyBytes),
        );
        final response = await app.handle(legacyRequest);
        final type = response.contentType;
        return Response(
          response.statusCode,
          headers: Headers.fromMap(response.headersAll),
          body: Body(
            bytes: await response.readAsBytes(),
            bodyType: type == null
                ? null
                : BodyType(mimeType: MimeType.parse(type.mimeType)),
          ),
        );
      });
      final result = await _request(
        server.port,
        '/users/42',
        method: 'POST',
        headers: {'content-type': 'application/json'},
        body: '{"name":"Sarus"}',
      );
      expect(result.status, 201);
      expect(result.headers.contentType?.mimeType, 'application/json');
      expect(result.headers.value('x-bridge-middleware'), 'ran');
      expect(jsonDecode(result.text), {'id': '42', 'name': 'Sarus'});
      expect(app.isRunning, isFalse);
    });

    test('graceful shutdown waits for an active handler', () async {
      final entered = Completer<void>();
      final finish = Completer<void>();
      addTearDown(() {
        if (!finish.isCompleted) finish.complete();
      });
      final server = await _serve((_) async {
        entered.complete();
        await finish.future;
        return Response.ok(body: Body.fromString('complete'));
      });
      final pending = _request(server.port, '/');
      await entered.future.timeout(timeout);
      var stopped = false;
      final shutdown = server.close(grace: timeout).then((_) {
        stopped = true;
      });
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(stopped, isFalse);
      finish.complete();
      expect((await pending).text, 'complete');
      await shutdown.timeout(timeout);
      expect(stopped, isTrue);
    });

    test('shutdown grace deadline closes a stuck HTTP connection', () async {
      final entered = Completer<void>();
      final finish = Completer<void>();
      addTearDown(() {
        if (!finish.isCompleted) finish.complete();
      });
      final server = await _serve((_) async {
        entered.complete();
        await finish.future;
        return Response.ok();
      });
      final request = _request(server.port, '/');
      final failed = expectLater(request, throwsA(isA<HttpException>()));
      await entered.future.timeout(timeout);
      await server
          .close(grace: const Duration(milliseconds: 50))
          .timeout(timeout);
      await failed.timeout(timeout);
      finish.complete();
    });

    test(
      'preconfigured HttpServer headers require an explicit response policy',
      () async {
        final transport = await HttpServer.bind(
          InternetAddress.loopbackIPv4,
          0,
        );
        transport
          ..autoCompress = true
          ..idleTimeout = const Duration(seconds: 10);
        transport.defaultResponseHeaders.set('x-powered-by', 'Sarus');
        final server = RelicServer(() => IOAdapter(transport));
        await server.mountAndStart(
          (request) => Response.ok(
            body: Body.fromString('ready'),
            headers: request.url.path == '/explicit'
                ? Headers.fromMap({
                    'x-powered-by': ['Sarus'],
                  })
                : null,
          ),
        );
        addTearDown(() => server.close(force: true));
        final response = await _request(server.port, '/');
        expect(response.text, 'ready');
        expect(response.headers.value('x-powered-by'), isNull);
        final explicit = await _request(server.port, '/explicit');
        expect(explicit.headers.value('x-powered-by'), 'Sarus');
      },
    );

    test(
      'runs a real Relic router and request through a socketless adapter',
      () async {
        final adapter = _MemoryAdapter();
        final server = RelicServer(() => adapter);
        final router = RelicRouter()
          ..post(
            '/users/:id',
            (request) async => _json({
              'id': request.rawPathParameters[#id],
              'data': jsonDecode(await request.readAsString()),
            }),
          );
        await server.mountAndStart(router.asHandler);
        addTearDown(server.close);
        final exchange = _MemoryExchange(
          Method.post,
          Uri.parse('http://localhost/users/42'),
          Body.fromString('{"name":"Sarus"}', mimeType: MimeType.json),
        );
        await adapter.dispatch(exchange);
        final result = await exchange.response.future.timeout(timeout);
        expect(jsonDecode(await result.readAsString()), {
          'id': '42',
          'data': {'name': 'Sarus'},
        });
        expect(await exchange.done, ExchangeEnd.completed);
      },
    );
  });
}

class _BridgeApp extends sarus.SarusApplication {
  @override
  bool get logRequests => false;

  @override
  List<sarus.SarusController> get controllers => [_BridgeController()];

  @override
  List<sarus.SarusMiddleware> get middlewares => [
    sarus.SarusMiddleware.inline((request, next) async {
      final response = await next(request);
      return response.copyWith(headers: {'x-bridge-middleware': 'ran'});
    }),
  ];
}

class _BridgeController extends sarus.SarusController {
  @override
  String get prefix => '/users';

  @override
  void routes(sarus.SarusRouter router) {
    router.post('/:id', (request) async {
      final body = await request.jsonMap();
      return sarus.Response.json({
        'id': request.param('id'),
        'name': body['name'],
      }, statusCode: 201);
    });
  }
}

// Minimal socketless adapter for the feasibility test. Relic owns request
// construction through its public RequestFactory contract.
final class _MemoryAdapter extends Fake implements Adapter {
  late ExchangeSink _sink;

  @override
  AdapterCapabilities get capabilities => const AdapterCapabilities();

  @override
  List<Listener> get listeners => const [];

  @override
  void start(ExchangeSink sink) => _sink = sink;

  Future<void> dispatch(_MemoryExchange exchange) async =>
      await _sink(exchange);

  @override
  Future<void> close({bool force = false}) async {}
}

final class _MemoryExchange extends Fake implements AdapterExchange {
  new(this.method, this.url, this.body);

  final Method method;
  final Uri url;
  final Body body;
  final response = Completer<Response>();
  final _finished = Completer<ExchangeEnd>();
  final _cancelled = Completer<void>();

  @override
  HttpProtocol get protocol => HttpProtocol.http11;

  @override
  Request toRequest(RequestFactory create) =>
      create(method, this, url: url, body: body);

  @override
  void respond(Response result) {
    response.complete(result);
    _finished.complete(ExchangeEnd.completed);
  }

  @override
  void abort() {
    response.completeError(StateError('Exchange aborted'));
    _finished.complete(ExchangeEnd.aborted);
  }

  @override
  Future<void> get cancelled => _cancelled.future;

  @override
  Future<ExchangeEnd> get done => _finished.future;
}
