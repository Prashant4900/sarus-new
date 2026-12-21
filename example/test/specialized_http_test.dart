import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:example/config/app_config.dart';
import 'package:example/gen/env.g.dart';
import 'package:example/main.dart';
import 'package:sarus/sarus.dart';
import 'package:test/test.dart';

const _customer = {'authorization': 'Bearer demo-user-token'};
const _admin = {'authorization': 'Bearer demo-admin-token'};
const _timeout = Duration(seconds: 5);

void main() {
  late App app;
  late HttpClient client;
  late Directory uploads;

  setUp(() async {
    uploads = await Directory.systemTemp.createTemp('sarus-example-uploads-');
    addTearDown(() => uploads.delete(recursive: true));
    app = App(
      config: AppConfig(env: AppEnv.fromMap({'APP_ENV': 'test'})),
      uploadStorage: TempUploadStorage(directory: uploads),
    );
    await app.start(host: InternetAddress.loopbackIPv4, port: 0);
    addTearDown(() => app.stop(grace: _timeout));
    client = HttpClient()..findProxy = (_) => 'DIRECT';
    addTearDown(() => client.close(force: true));
  });

  Future<HttpClientResponse> send(
    String method,
    String path, {
    Map<String, String> headers = const {},
    List<int>? body,
  }) async {
    final request = await client.openUrl(
      method,
      Uri.parse('http://127.0.0.1:${app.boundPort}$path'),
    );
    headers.forEach(request.headers.set);
    if (body != null) {
      request.contentLength = body.length;
      request.add(body);
    }
    return await request.close().timeout(_timeout);
  }

  Future<Object?> readJson(HttpClientResponse response) async =>
      jsonDecode(await utf8.decodeStream(response));

  test('native URL-encoded form login and form error handling', () async {
    final response = await send(
      'POST',
      '/auth/login/form',
      headers: {'content-type': 'application/x-www-form-urlencoded'},
      body: utf8.encode('email=sam%40example.com'),
    );
    expect(response.statusCode, 200);
    expect(await readJson(response), containsPair('token', 'demo-user-token'));

    final missing = await send(
      'POST',
      '/auth/login/form',
      headers: {'content-type': 'application/x-www-form-urlencoded'},
      body: utf8.encode('other=value'),
    );
    expect(missing.statusCode, 400);
    await missing.drain<void>();
    final wrongType = await send(
      'POST',
      '/auth/login/form',
      headers: {'content-type': 'application/json'},
      body: utf8.encode('{}'),
    );
    expect(wrongType.statusCode, 415);
    await wrongType.drain<void>();
  });

  test(
    'multipart upload enforces access, limits and cleans temporary files',
    () async {
      List<int> multipart(List<int> contents, {bool includeLabel = true}) => [
        if (includeLabel)
          ...utf8.encode(
            '--sarus\r\nContent-Disposition: form-data; name="label"\r\n\r\nreceipt\r\n',
          ),
        ...utf8.encode(
          '--sarus\r\nContent-Disposition: form-data; name="file"; filename="receipt.txt"\r\nContent-Type: text/plain\r\n\r\n',
        ),
        ...contents,
        ...utf8.encode('\r\n--sarus--\r\n'),
      ];
      const type = {'content-type': 'multipart/form-data; boundary=sarus'};
      final denied = await send(
        'POST',
        '/assets/upload',
        headers: type,
        body: multipart([1]),
      );
      expect(denied.statusCode, 401);
      await denied.drain<void>();

      final accepted = await send(
        'POST',
        '/assets/upload',
        headers: {..._customer, ...type},
        body: multipart(utf8.encode('hello')),
      );
      expect(accepted.statusCode, 200);
      expect(await readJson(accepted), {
        'label': 'receipt',
        'filename': 'receipt.txt',
        'bytes': 5,
        'contentType': 'text/plain',
      });
      expect(await uploads.list().isEmpty, isTrue);

      final missing = await send(
        'POST',
        '/assets/upload',
        headers: {..._customer, ...type},
        body: multipart([1], includeLabel: false),
      );
      expect(missing.statusCode, 400);
      await missing.drain<void>();
      expect(await uploads.list().isEmpty, isTrue);

      final oversized = await send(
        'POST',
        '/assets/upload',
        headers: {..._customer, ...type},
        body: multipart(List<int>.filled(1024 * 1024 + 1, 65)),
      );
      expect(oversized.statusCode, 413);
      await oversized.drain<void>();
      expect(await uploads.list().isEmpty, isTrue);
    },
  );

  test(
    'native static files return validators, ranges and HEAD responses',
    () async {
      const path = '/assets/public/store-info.txt';
      final whole = await send('GET', path);
      expect(whole.statusCode, 200);
      expect(whole.headers.contentType?.mimeType, 'text/plain');
      expect(whole.headers.value('cache-control'), contains('max-age=60'));
      final etag = whole.headers.value('etag')!;
      final content = await utf8.decodeStream(whole);
      expect(content, startsWith('Sarus Store'));

      final cached = await send('GET', path, headers: {'if-none-match': etag});
      expect(cached.statusCode, 304);
      expect(await utf8.decodeStream(cached), isEmpty);

      final range = await send('GET', path, headers: {'range': 'bytes=0-4'});
      expect(range.statusCode, 206);
      expect(await utf8.decodeStream(range), 'Sarus');

      final head = await send('HEAD', path);
      expect(head.statusCode, 200);
      expect(head.contentLength, utf8.encode(content).length);
      expect(await utf8.decodeStream(head), isEmpty);

      final outside = await send(
        'GET',
        '/assets/public/%2e%2e/%2e%2e/data/users.json',
      );
      expect(outside.statusCode, 404);
      await outside.drain<void>();
    },
  );

  test(
    'streaming request reads bytes and enforces native body limit',
    () async {
      final request = await client.post(
        '127.0.0.1',
        app.boundPort,
        '/assets/inspect',
      );
      request.headers.set('authorization', _customer['authorization']!);
      request.headers.contentType = ContentType.binary;
      request.bufferOutput = false;
      request.add([1, 2, 3]);
      await request.flush();
      request.add([4, 5]);
      final response = await request.close().timeout(_timeout);
      expect(response.statusCode, 200);
      expect(await readJson(response), {'bytes': 5});

      final large = await send(
        'POST',
        '/assets/inspect',
        headers: _customer,
        body: List<int>.filled(1024 * 1024 + 1, 0),
      );
      expect(large.statusCode, 413);
      await large.drain<void>();
    },
  );

  test(
    'admin export streams newline-delimited JSON and authorization applies',
    () async {
      final denied = await send('GET', '/reports/export', headers: _customer);
      expect(denied.statusCode, 403);
      await denied.drain<void>();
      final response = await send('GET', '/reports/export', headers: _admin);
      expect(response.statusCode, 200);
      expect(response.headers.contentType?.mimeType, 'application/x-ndjson');
      expect(
        response.headers.value('content-disposition'),
        'attachment; filename="orders.ndjson"',
      );
      final orders = await response
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .map(jsonDecode)
          .toList();
      expect(orders, app.database.orders);
    },
  );

  test(
    'native WebSocket authenticates and publishes scoped order snapshots',
    () async {
      final url = 'ws://127.0.0.1:${app.boundPort}/orders/live';
      await expectLater(
        WebSocket.connect(url, customClient: client),
        throwsA(isA<WebSocketException>()),
      );
      await expectLater(
        WebSocket.connect(
          url,
          headers: {..._customer, 'Origin': 'https://foreign.example'},
          customClient: client,
        ),
        throwsA(isA<WebSocketException>()),
      );
      final customer = await WebSocket.connect(
        url,
        headers: _customer,
        customClient: client,
      );
      addTearDown(customer.close);
      final admin = await WebSocket.connect(
        url,
        headers: _admin,
        customClient: client,
      );
      addTearDown(admin.close);
      final customerMessages = StreamIterator(customer);
      final adminMessages = StreamIterator(admin);
      addTearDown(customerMessages.cancel);
      addTearDown(adminMessages.cancel);
      Future<List<dynamic>> nextOrders(StreamIterator<dynamic> messages) async {
        expect(await messages.moveNext().timeout(_timeout), isTrue);
        return (jsonDecode(messages.current as String) as Map)['orders']
            as List;
      }

      expect(await nextOrders(customerMessages), hasLength(2));
      expect(await nextOrders(adminMessages), hasLength(2));

      Future<void> order(Map<String, String> auth) async {
        final response = await send(
          'POST',
          '/orders',
          headers: {...auth, 'content-type': 'application/json'},
          body: utf8.encode('{"productId":"prd_001","quantity":1}'),
        );
        expect(response.statusCode, 201);
        await response.drain<void>();
      }

      await order(_admin);
      expect(await nextOrders(adminMessages), hasLength(3));
      await order(_customer);
      final visible = await nextOrders(customerMessages);
      expect(visible, hasLength(3));
      expect(
        visible.every((order) => (order as Map)['userId'] == 'usr_002'),
        isTrue,
      );
      expect(await nextOrders(adminMessages), hasLength(4));

      final stopping = app.stop(grace: _timeout);
      expect(await customerMessages.moveNext().timeout(_timeout), isFalse);
      expect(await adminMessages.moveNext().timeout(_timeout), isFalse);
      expect(customer.closeCode, 1001);
      expect(admin.closeCode, 1001);
      await stopping.timeout(_timeout);
    },
  );

  test('native raw hijack returns its own complete HTTP response', () async {
    final response = await send('GET', '/assets/raw');
    expect(response.statusCode, 200);
    expect(await utf8.decodeStream(response), 'Sarus raw connection\n');
    final head = await send('HEAD', '/assets/raw');
    expect(head.statusCode, 405);
    expect(await utf8.decodeStream(head), isEmpty);
  });
}
