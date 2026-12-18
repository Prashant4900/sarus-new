import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:sarus/sarus.dart';
import 'package:test/test.dart';

Future<(int, List<int>, HttpHeaders)> _sendRaw(
  String method,
  int port,
  String path, {
  Map<String, String>? headers,
  List<int>? body,
  bool followRedirects = true,
}) async {
  final client = HttpClient()..findProxy = (_) => 'DIRECT';
  try {
    final request = await client.open(method, '127.0.0.1', port, path);
    request.followRedirects = followRedirects;
    headers?.forEach(request.headers.set);
    if (body != null) {
      request.add(body);
    }
    final response = await request.close();
    final chunks = <int>[];
    await response.forEach(chunks.addAll);
    return (response.statusCode, chunks, response.headers);
  } finally {
    client.close(force: true);
  }
}

class _HttpTestApp extends SarusApplication {
  new({
    CorsConfig? corsConfig,
    int? bodyLimit,
    this.customOnError,
    SarusLogger? appLogger,
  }) : _cors = corsConfig,
       _maxBodyBytes = bodyLimit,
       _logger = appLogger ?? const SarusLogger();

  final CorsConfig? _cors;
  final int? _maxBodyBytes;
  final FutureOr<Response> Function(Request, Object, StackTrace)? customOnError;
  final SarusLogger _logger;

  @override
  CorsConfig? get cors => _cors;

  @override
  int? get maxBodyBytes => _maxBodyBytes;

  @override
  bool get logRequests => false;

  @override
  SarusLogger get logger => _logger;

  @override
  List<SarusMiddleware> get middlewares => [
    SarusMiddleware.inline((request, next) async {
      final response = await next(request);
      return response.copyWith(headers: {'X-Middleware': 'ran'});
    }),
  ];

  @override
  FutureOr<Response> onError(
    Request request,
    Object error,
    StackTrace stackTrace,
  ) {
    final handler = customOnError;
    if (handler != null) {
      return handler(request, error, stackTrace);
    }
    return super.onError(request, error, stackTrace);
  }

  @override
  void routes(SarusRouter router) {
    router
      ..get('/bytes', (_) => Response.bytes([1, 2, 3, 4]))
      ..get(
        '/stream',
        (_) => Response.stream(
          Stream<List<int>>.fromIterable([
            utf8.encode('hello '),
            utf8.encode('stream'),
          ]),
          contentType: ContentType.text,
          contentLength: 12,
          bufferOutput: false,
        ),
      )
      ..get('/html', (_) => Response.html('<h1>Sarus</h1>'))
      ..get('/redirect', (_) => Response.redirect('/target'))
      ..get('/moved', (_) => Response.movedPermanently('/new-target'))
      ..get('/cookies', (_) {
        return Response.text('ok')
            .copyWith(
              headers: {
                'Vary': ['Accept-Encoding'],
                'X-Remove': 'drop-me',
              },
              cookies: [
                Cookie('a', '1')..httpOnly = true,
                Cookie('b', '2')..path = '/',
              ],
            )
            .copyWith(headers: {'x-remove': null});
      })
      ..head('/head-check', (_) => Response.text('hello world'))
      ..post('/echo-concurrent', (req) async {
        final results = await Future.wait([
          req.text(),
          req.text(),
          req.bytes(),
        ]);
        return Response.json({
          'text': results[0],
          'len': (results[2] as List<int>).length,
        });
      })
      ..post('/json-list', (req) async {
        final items = await req.jsonList();
        return Response.json({'count': items.length});
      })
      ..post('/form', (req) async {
        final form = await req.formData();
        final file = form.files['avatar'];
        return Response.json({
          'fields': form.fields,
          'tags': form.fieldValues['tag'] ?? const [],
          if (file != null)
            'file': {
              'name': file.filename,
              'type': file.contentType.mimeType,
              'content': await file.readAsString(),
              'length': file.length,
            },
        });
      })
      ..get('/inspect/:id', (req) {
        return Response.json({
          'id': req.paramInt('id'),
          'tags': req.queryList('tag'),
          'page': req.queryInt('page'),
          'active': req.queryBool('active'),
          'cookies': req.cookies,
          'bearer': req.bearerToken,
          'basic': req.basicAuth?.$1,
          'hasRemote': req.connectionInfo != null,
        });
      })
      ..options('/custom-options', (_) => Response.text('custom-opt'))
      ..get('/too-many', (_) {
        throw const TooManyRequestsException(
          'Slow down',
          null,
          Duration(seconds: 30),
        );
      })
      ..get('/boom', (_) => throw StateError('unexpected crash'));
  }
}

void main() {
  group('Response unit tests', () {
    test('supports copyWith, headersAll, and reading stream bodies', () async {
      final res = Response.json({'ok': true}, headers: {'X-One': '1'});
      expect(await res.readAsString(), '{"ok":true}');

      final modified = res.copyWith(
        statusCode: HttpStatus.accepted,
        headers: {
          'x-one': 'updated',
          'X-Multi': ['a', 'b'],
        },
        body: 'plain',
      );
      expect(modified.statusCode, HttpStatus.accepted);
      expect(modified.headers['x-one'], 'updated');
      expect(modified.headersAll['X-Multi'], ['a', 'b']);
      expect(await modified.readAsString(), 'plain');

      final cleared = modified.copyWith(headers: {'X-One': null}, body: null);
      expect(cleared.headers.containsKey('X-One'), isFalse);
      expect(await cleared.readAsBytes(), isEmpty);
    });

    test('HttpException subclasses emit expected status and headers', () async {
      const mna = MethodNotAllowedException('Nope', null, ['GET', 'POST']);
      final mnaRes = mna.toResponse();
      expect(mnaRes.statusCode, HttpStatus.methodNotAllowed);
      expect(mnaRes.headers['allow'], 'GET, POST');

      const rate = TooManyRequestsException(
        'Wait',
        null,
        Duration(seconds: 15),
      );
      expect(rate.toResponse().statusCode, HttpStatus.tooManyRequests);
      expect(rate.toResponse().headers['retry-after'], '15');
      expect(
        const PayloadTooLargeException().toResponse().statusCode,
        HttpStatus.requestEntityTooLarge,
      );
      expect(
        const UnprocessableEntityException().toResponse().statusCode,
        HttpStatus.unprocessableEntity,
      );
      expect(
        const ServiceUnavailableException().toResponse().statusCode,
        HttpStatus.serviceUnavailable,
      );
    });
  });

  group('Phase 3 HTTP integration', () {
    test(
      'handles bytes, streams, redirects, cookies, HEAD, forms, and errors',
      () async {
        final app = _HttpTestApp(bodyLimit: 1024);
        await app.start(host: InternetAddress.loopbackIPv4, port: 0);
        addTearDown(app.stop);

        final (bytesStatus, bytesBody, bytesHeaders) = await _sendRaw(
          'GET',
          app.boundPort,
          '/bytes',
        );
        expect(bytesStatus, HttpStatus.ok);
        expect(bytesBody, [1, 2, 3, 4]);
        expect(bytesHeaders.contentType?.mimeType, ContentType.binary.mimeType);

        final (streamStatus, streamBody, _) = await _sendRaw(
          'GET',
          app.boundPort,
          '/stream',
        );
        expect(streamStatus, HttpStatus.ok);
        expect(utf8.decode(streamBody), 'hello stream');

        final (htmlStatus, htmlBody, htmlHeaders) = await _sendRaw(
          'GET',
          app.boundPort,
          '/html',
        );
        expect(htmlStatus, HttpStatus.ok);
        expect(utf8.decode(htmlBody), '<h1>Sarus</h1>');
        expect(htmlHeaders.contentType?.mimeType, 'text/html');

        final (redirStatus, _, redirHeaders) = await _sendRaw(
          'GET',
          app.boundPort,
          '/redirect',
          followRedirects: false,
        );
        expect(redirStatus, HttpStatus.found);
        expect(redirHeaders.value('location'), '/target');

        final (movedStatus, _, movedHeaders) = await _sendRaw(
          'GET',
          app.boundPort,
          '/moved',
          followRedirects: false,
        );
        expect(movedStatus, HttpStatus.movedPermanently);
        expect(movedHeaders.value('location'), '/new-target');

        final (cookieStatus, _, cookieHeaders) = await _sendRaw(
          'GET',
          app.boundPort,
          '/cookies',
        );
        expect(cookieStatus, HttpStatus.ok);
        expect(cookieHeaders['set-cookie'], hasLength(2));
        expect(cookieHeaders.value('x-remove'), isNull);

        // HEAD response omits body while keeping headers.
        final (headStatus, headBody, headHeaders) = await _sendRaw(
          'HEAD',
          app.boundPort,
          '/head-check',
        );
        expect(headStatus, HttpStatus.ok);
        expect(headBody, isEmpty);
        expect(headHeaders.contentLength, 11);

        // Concurrent body reads succeed safely.
        final (concStatus, concBody, _) = await _sendRaw(
          'POST',
          app.boundPort,
          '/echo-concurrent',
          body: utf8.encode('concurrent-payload'),
        );
        expect(concStatus, HttpStatus.ok);
        expect(jsonDecode(utf8.decode(concBody)), {
          'text': 'concurrent-payload',
          'len': 18,
        });

        // Invalid UTF-8 maps to 400 Bad Request, not 500.
        final (badUtf8Status, badUtf8Body, _) = await _sendRaw(
          'POST',
          app.boundPort,
          '/echo-concurrent',
          body: [0xff, 0xfe, 0xfd],
        );
        expect(badUtf8Status, HttpStatus.badRequest);
        expect(jsonDecode(utf8.decode(badUtf8Body)), {
          'error': 'Invalid UTF-8 request body.',
        });

        // Body exceeding maxBodyBytes maps to 413 Payload Too Large.
        final (largeStatus, _, _) = await _sendRaw(
          'POST',
          app.boundPort,
          '/echo-concurrent',
          body: List<int>.filled(2048, 65),
        );
        expect(largeStatus, HttpStatus.requestEntityTooLarge);

        // JSON array parsing.
        final (listStatus, listBody, _) = await _sendRaw(
          'POST',
          app.boundPort,
          '/json-list',
          body: utf8.encode('[1, 2, 3]'),
        );
        expect(listStatus, HttpStatus.ok);
        expect(jsonDecode(utf8.decode(listBody)), {'count': 3});

        // application/x-www-form-urlencoded form data.
        final (urlFormStatus, urlFormBody, _) = await _sendRaw(
          'POST',
          app.boundPort,
          '/form',
          headers: {'content-type': 'application/x-www-form-urlencoded'},
          body: utf8.encode('name=sarus&tag=dart&tag=http'),
        );
        expect(urlFormStatus, HttpStatus.ok);
        expect(jsonDecode(utf8.decode(urlFormBody)), {
          'fields': {'name': 'sarus', 'tag': 'http'},
          'tags': ['dart', 'http'],
        });

        // multipart/form-data fields + file upload.
        const boundary = 'SarusTestBoundary123';
        final multipartPayload = [
          '--$boundary',
          'Content-Disposition: form-data; name="title"',
          '',
          'avatar-upload',
          '--$boundary',
          'Content-Disposition: form-data; name="avatar"; filename="hi.txt"',
          'Content-Type: text/plain',
          '',
          'file-bytes-content',
          '--$boundary--',
          '',
        ].join('\r\n');
        final (multiStatus, multiBody, _) = await _sendRaw(
          'POST',
          app.boundPort,
          '/form',
          headers: {'content-type': 'multipart/form-data; boundary=$boundary'},
          body: utf8.encode(multipartPayload),
        );
        expect(multiStatus, HttpStatus.ok);
        expect(jsonDecode(utf8.decode(multiBody)), {
          'fields': {'title': 'avatar-upload'},
          'tags': const <Object>[],
          'file': {
            'name': 'hi.txt',
            'type': 'text/plain',
            'content': 'file-bytes-content',
            'length': 18,
          },
        });

        // Typed query/param helpers, cookies, auth header parsing.
        final basicToken = base64Encode(utf8.encode('alice:s:ecret'));
        final (inspectStatus, inspectBody, _) = await _sendRaw(
          'GET',
          app.boundPort,
          '/inspect/42?tag=a&tag=b&page=2&active=yes',
          headers: {
            'cookie': 'session=xyz; theme=dark',
            'authorization': 'Basic $basicToken',
          },
        );
        expect(inspectStatus, HttpStatus.ok);
        expect(jsonDecode(utf8.decode(inspectBody)), {
          'id': 42,
          'tags': ['a', 'b'],
          'page': 2,
          'active': true,
          'cookies': {'session': 'xyz', 'theme': 'dark'},
          'bearer': null,
          'basic': 'alice',
          'hasRemote': true,
        });

        final (badIntStatus, _, _) = await _sendRaw(
          'GET',
          app.boundPort,
          '/inspect/not-an-int',
        );
        expect(badIntStatus, HttpStatus.badRequest);

        // 429 Too Many Requests with Retry-After header.
        final (rateStatus, _, rateHeaders) = await _sendRaw(
          'GET',
          app.boundPort,
          '/too-many',
        );
        expect(rateStatus, HttpStatus.tooManyRequests);
        expect(rateHeaders.value('retry-after'), '30');
      },
    );

    test(
      'enforces spec-compliant multi-origin CORS and custom onError hook',
      () async {
        final app = _HttpTestApp(
          corsConfig: const CorsConfig(
            allowedOrigins: ['https://a.example.com', 'https://b.example.com'],
            exposedHeaders: ['X-Middleware'],
            allowCredentials: true,
            maxAge: Duration(hours: 1),
          ),
          customOnError: (req, error, _) => Response.json({
            'customError': '$error',
            'path': req.uri.path,
          }, statusCode: HttpStatus.internalServerError),
        );
        await app.start(host: InternetAddress.loopbackIPv4, port: 0);
        addTearDown(app.stop);

        // Allowed origin is echoed back cleanly (not comma-joined) + Vary.
        final (okStatus, _, okHeaders) = await _sendRaw(
          'OPTIONS',
          app.boundPort,
          '/bytes',
          headers: {'Origin': 'https://b.example.com'},
        );
        expect(okStatus, HttpStatus.noContent);
        expect(okHeaders.value('x-middleware'), 'ran');
        expect(
          okHeaders.value('access-control-allow-origin'),
          'https://b.example.com',
        );
        expect(okHeaders.value('access-control-allow-credentials'), 'true');
        expect(okHeaders.value('access-control-max-age'), '3600');
        expect(okHeaders.value('vary'), contains('Origin'));

        // Disallowed origin receives Vary: Origin without Allow-Origin.
        final (_, _, blockedHeaders) = await _sendRaw(
          'GET',
          app.boundPort,
          '/bytes',
          headers: {'Origin': 'https://evil.example.com'},
        );
        expect(blockedHeaders.value('access-control-allow-origin'), isNull);
        expect(blockedHeaders.value('vary'), contains('Origin'));

        // Request without Origin when multi-origin omits invalid list.
        final (_, _, noOriginHeaders) = await _sendRaw(
          'GET',
          app.boundPort,
          '/bytes',
        );
        expect(noOriginHeaders.value('access-control-allow-origin'), isNull);

        // Explicit OPTIONS route is not swallowed by preflight fallback.
        final (optStatus, optBody, _) = await _sendRaw(
          'OPTIONS',
          app.boundPort,
          '/custom-options',
          headers: {'Origin': 'https://a.example.com'},
        );
        expect(optStatus, HttpStatus.ok);
        expect(utf8.decode(optBody), 'custom-opt');

        // Custom onError formats 500 and still receives CORS headers.
        final (errStatus, errBody, errHeaders) = await _sendRaw(
          'GET',
          app.boundPort,
          '/boom',
          headers: {'Origin': 'https://a.example.com'},
        );
        expect(errStatus, HttpStatus.internalServerError);
        expect(jsonDecode(utf8.decode(errBody)), {
          'customError': 'Bad state: unexpected crash',
          'path': '/boom',
        });
        expect(
          errHeaders.value('access-control-allow-origin'),
          'https://a.example.com',
        );
      },
    );
  });
}
