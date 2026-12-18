import 'dart:convert';
import 'dart:io';

import 'package:sarus/sarus.dart';
import 'package:test/test.dart';

class _Note {
  const new(this.text);
  final String text;
}

Future<(int, List<int>, HttpHeaders)> _sendRaw(
  String method,
  int port,
  String path, {
  Map<String, String>? headers,
  List<int>? body,
}) async {
  final client = HttpClient()..findProxy = (_) => 'DIRECT';
  try {
    final request = await client.open(method, '127.0.0.1', port, path);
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

class _RequestInspectApp extends SarusApplication {
  new({int? bodyLimit}) : _maxBodyBytes = bodyLimit;

  final int? _maxBodyBytes;

  @override
  int? get maxBodyBytes => _maxBodyBytes;

  @override
  bool get logRequests => false;

  @override
  void routes(SarusRouter router) {
    router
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
          'tags': form.fieldValues['tag'] ?? const <Object>[],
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
      });
  }
}

void main() {
  group('Request.test synthetic requests', () {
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
  });

  group('Request live HTTP parsing & limits', () {
    test(
      'handles concurrent body reads, forms, JSON, cookies, and auth',
      () async {
        final app = _RequestInspectApp(bodyLimit: 1024);
        await app.start(host: InternetAddress.loopbackIPv4, port: 0);
        addTearDown(app.stop);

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

        final (largeStatus, _, _) = await _sendRaw(
          'POST',
          app.boundPort,
          '/echo-concurrent',
          body: List<int>.filled(2048, 65),
        );
        expect(largeStatus, HttpStatus.requestEntityTooLarge);

        final (listStatus, listBody, _) = await _sendRaw(
          'POST',
          app.boundPort,
          '/json-list',
          body: utf8.encode('[1, 2, 3]'),
        );
        expect(listStatus, HttpStatus.ok);
        expect(jsonDecode(utf8.decode(listBody)), {'count': 3});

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
      },
    );
  });
}
