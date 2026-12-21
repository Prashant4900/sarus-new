import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:relic/relic.dart' as relic;
import 'package:sarus/sarus.dart';
import 'package:test/test.dart';

import 'support/http_helper.dart';

const _timeout = Duration(seconds: 5);

Future<relic.RelicServer> _serve(relic.Handler handler) async {
  final server = relic.RelicServer(
    () => relic.IOAdapter.bind(InternetAddress.loopbackIPv4),
  );
  await server.mountAndStart(handler);
  addTearDown(() => server.close(force: true));
  return server;
}

class _StreamingApp extends SarusApplication {
  new(this.received);

  final Completer<void> received;

  @override
  bool get logRequests => false;

  @override
  void routes(SarusRouter router) {
    router.post('/', (request) async {
      final bytes = <int>[];
      await for (final chunk in request.byteStream()) {
        bytes.addAll(chunk);
        if (!received.isCompleted) received.complete();
      }
      return Response.bytes(bytes);
    });
  }
}

void main() {
  group('Relic-backed requests', () {
    test(
      'existing Sarus server also reads incoming chunks incrementally',
      () async {
        final received = Completer<void>();
        final app = _StreamingApp(received);
        await app.start(host: InternetAddress.loopbackIPv4, port: 0);
        addTearDown(() => app.stop(force: true));
        final client = HttpClient()..findProxy = (_) => 'DIRECT';
        addTearDown(() => client.close(force: true));
        final request = await client.post('127.0.0.1', app.boundPort, '/');
        request
          ..bufferOutput = false
          ..write('first');
        await request.flush();
        await received.future.timeout(_timeout);
        request.write('second');
        final response = await request.close().timeout(_timeout);
        expect(await utf8.decodeStream(response), 'firstsecond');
      },
    );

    test(
      'shares buffered reads between views and enforces stricter limits',
      () async {
        final server = await _serve((incoming) async {
          final request = Request.fromRelic(incoming, params: {'id': '42'});
          final copy = request.copyWith();
          final strict = request.copyWith(maxBodyBytes: 3);
          final reads = await Future.wait([request.bytes(), copy.bytes()]);
          expect(identical(reads.first, reads.last), isTrue);
          await expectLater(
            strict.bytes(),
            throwsA(isA<PayloadTooLargeException>()),
          );
          expect(await request.text(), 'payload');
          expect(
            await copy.byteStream().expand((chunk) => chunk).toList(),
            reads.first,
          );
          expect(request.rawOrNull, isNull);
          expect(request.connectionInfo?.remoteAddress.isLoopback, isTrue);
          expect(request.header('X-TEST'), 'yes');
          expect(request.paramInt('id'), 42);
          final replacement = request.copyWith(
            bodyBytes: Uint8List.fromList([65]),
          );
          expect(await replacement.text(), 'A');
          expect(await request.text(), 'payload');
          return Response.json({'ok': true}).toRelic();
        });
        final (status, body, _) = await sendHttp(
          'POST',
          server.port,
          '/',
          body: 'payload',
          headers: {'x-test': 'yes'},
        );
        expect(status, 200);
        expect(jsonDecode(body), {'ok': true});
      },
    );

    test(
      'streams live chunks once and rejects incompatible buffered reads',
      () async {
        final received = Completer<void>();
        final server = await _serve((incoming) async {
          final request = Request.fromRelic(incoming, maxBodyBytes: 20);
          final copy = request.copyWith();
          final data = <int>[];
          await for (final chunk in request.byteStream()) {
            data.addAll(chunk);
            if (!received.isCompleted) {
              await expectLater(copy.bytes(), throwsStateError);
              received.complete();
            }
          }
          await expectLater(copy.byteStream().toList(), throwsStateError);
          return Response.bytes(data).toRelic();
        });
        final client = HttpClient()..findProxy = (_) => 'DIRECT';
        addTearDown(() => client.close(force: true));
        final request = await client.post('127.0.0.1', server.port, '/');
        request
          ..bufferOutput = false
          ..write('first');
        await request.flush();
        await received.future.timeout(_timeout);
        request.write('second');
        final response = await request.close().timeout(_timeout);
        expect(await utf8.decodeStream(response), 'firstsecond');
      },
    );

    test('maps a streamed size-limit violation to the Sarus error', () async {
      final server = await _serve((incoming) async {
        final request = Request.fromRelic(incoming, maxBodyBytes: 4);
        try {
          await request.byteStream().drain<void>();
          return Response.noContent().toRelic();
        } on PayloadTooLargeException catch (error) {
          return error.toResponse().toRelic();
        }
      });
      final (status, body, _) = await sendHttp(
        'POST',
        server.port,
        '/',
        body: '12345',
      );
      expect(status, HttpStatus.requestEntityTooLarge);
      expect(jsonDecode(body), {
        'error': 'Request body exceeds maximum size of 4 bytes.',
      });
    });
  });

  group('Relic-backed responses', () {
    test(
      'reuses buffered responses with cookies, headers and HEAD metadata',
      () async {
        final response = Response.json(
          {'ok': true},
          headers: {
            'X-Multi': ['a', 'b'],
          },
          cookies: [Cookie('a', '1'), Cookie('b', '2')],
        );
        final server = await _serve(
          (request) =>
              (request.method == relic.Method.head
                      ? response.withoutBody()
                      : response)
                  .toRelic(),
        );
        for (var i = 0; i < 2; i++) {
          final (status, body, headers) = await sendHttp(
            'GET',
            server.port,
            '/',
          );
          expect(status, HttpStatus.ok);
          expect(jsonDecode(body), {'ok': true});
          expect(headers['x-multi']?.join(', '), 'a, b');
          expect(response.toRelic().headers['x-multi'], ['a', 'b']);
          expect(headers['set-cookie'], hasLength(2));
          expect(headers.contentType?.mimeType, 'application/json');
        }
        final (status, body, headers) = await sendHttp(
          'HEAD',
          server.port,
          '/',
        );
        expect(status, HttpStatus.ok);
        expect(body, isEmpty);
        expect(headers.contentLength, utf8.encode('{"ok":true}').length);
        expect(await response.readAsJson(), {'ok': true});
      },
    );

    test('wraps a native streamed result without eager buffering', () async {
      var reads = 0;
      final source = relic.Body(
        open: () async* {
          reads++;
          yield Uint8List.fromList([1, 2]);
          yield Uint8List.fromList([3]);
        },
        contentLength: 3,
        bodyType: relic.BodyType(mimeType: relic.MimeType.octetStream),
      );
      final original = Response.fromRelic(
        relic.Response.ok(
          body: source,
          headers: relic.Headers.fromMap({
            'x-original': ['yes'],
          }),
        ),
      );
      final modified = original.copyWith(
        headers: {'X-Original': null, 'X-New': 'yes'},
      );
      expect(reads, 0);
      expect(identical(modified.toRelic().body, source), isTrue);
      expect(modified.headers['x-original'], isNull);
      expect(modified.headers['x-new'], 'yes');
      expect(await modified.readAsBytes(), [1, 2, 3]);
      expect(reads, 1);
      await expectLater(original.readAsBytes(), throwsStateError);
    });

    test('maps content type overrides and preserves unknown HEAD length', () {
      final response = Response.text('hello')
          .copyWith(headers: {'Content-Type': 'application/json'});
      expect(response.toRelic().body.bodyType?.mimeType, relic.MimeType.json);
      final streaming = Response.stream(const Stream.empty());
      expect(streaming.withoutBody().toRelic().body.contentLength, isNull);
      expect(
        streaming.withoutBody().withoutBody().toRelic().body.contentLength,
        isNull,
      );
    });
  });
}
