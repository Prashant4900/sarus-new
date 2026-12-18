import 'dart:convert';
import 'dart:io';

import 'package:sarus/sarus.dart';
import 'package:test/test.dart';

Future<(int, List<int>, HttpHeaders)> _sendRaw(
  String method,
  int port,
  String path, {
  Map<String, String>? headers,
  bool followRedirects = true,
}) async {
  final client = HttpClient()..findProxy = (_) => 'DIRECT';
  try {
    final request = await client.open(method, '127.0.0.1', port, path);
    request.followRedirects = followRedirects;
    headers?.forEach(request.headers.set);
    final response = await request.close();
    final chunks = <int>[];
    await response.forEach(chunks.addAll);
    return (response.statusCode, chunks, response.headers);
  } finally {
    client.close(force: true);
  }
}

class _ResponseTestApp extends SarusApplication {
  @override
  bool get logRequests => false;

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
      ..get('/too-many', (_) {
        throw const TooManyRequestsException(
          'Slow down',
          null,
          Duration(seconds: 30),
        );
      });
  }
}

void main() {
  group('Response & HttpException', () {
    test(
      'supports copyWith, headersAll, readAsJson, withoutBody, and streams',
      () async {
        final res = Response.json({'ok': true}, headers: {'X-One': '1'});
        expect(await res.readAsString(), '{"ok":true}');
        expect(await res.readAsJson(), {'ok': true});

        final headRes = res.withoutBody();
        expect(headRes.statusCode, HttpStatus.ok);
        expect(headRes.contentType?.mimeType, 'application/json');
        expect(headRes.contentLength, '{"ok":true}'.length);
        expect(await headRes.readAsBytes(), isEmpty);
        expect(await headRes.readAsString(), isEmpty);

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

        final cleared = modified.copyWith(
          headers: {'X-One': null},
          body: null,
        );
        expect(cleared.headers.containsKey('X-One'), isFalse);
        expect(await cleared.readAsBytes(), isEmpty);
      },
    );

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

  group('Response wire encoding over HTTP', () {
    test(
      'writes bytes, streams, html, redirects, cookies, HEAD, and 429',
      () async {
        final app = _ResponseTestApp();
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

        final (headStatus, headBody, headHeaders) = await _sendRaw(
          'HEAD',
          app.boundPort,
          '/head-check',
        );
        expect(headStatus, HttpStatus.ok);
        expect(headBody, isEmpty);
        expect(headHeaders.contentLength, 11);

        final (rateStatus, _, rateHeaders) = await _sendRaw(
          'GET',
          app.boundPort,
          '/too-many',
        );
        expect(rateStatus, HttpStatus.tooManyRequests);
        expect(rateHeaders.value('retry-after'), '30');
      },
    );
  });
}
