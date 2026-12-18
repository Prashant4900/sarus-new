import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:sarus/sarus.dart';
import 'package:test/test.dart';

class _RealtimeTestApp extends SarusApplication {
  final Completer<String?> negotiatedProtocol = Completer<String?>();
  final Completer<Duration?> seenPingInterval = Completer<Duration?>();
  final Completer<String?> seenRequestId = Completer<String?>();
  final Completer<int?> serverCloseCode = Completer<int?>();

  @override
  bool get logRequests => false;

  @override
  List<SarusMiddleware> get middlewares => const [RequestIdMiddleware()];

  @override
  void routes(SarusRouter router) {
    router
      ..get('/ws', (request) {
        if (!seenRequestId.isCompleted) {
          seenRequestId.complete(request.tryGet<RequestId>()?.value);
        }
        return webSocketHandler(
          (socket, protocol) {
            if (!negotiatedProtocol.isCompleted) {
              negotiatedProtocol.complete(protocol);
            }
            if (!seenPingInterval.isCompleted) {
              seenPingInterval.complete(socket.pingInterval);
            }
            socket.listen(
              (message) => socket.add('echo:$message'),
              onDone: () {
                if (!serverCloseCode.isCompleted) {
                  serverCloseCode.complete(socket.closeCode);
                }
              },
            );
          },
          protocols: const ['chat.v1', 'json'],
          allowedOrigins: const ['https://app.example.com'],
          pingInterval: const Duration(seconds: 15),
        )(request);
      })
      ..get(
        '/hijack',
        (_) => Response.hijack((socket) async {
          socket.write(
            'HTTP/1.1 200 OK\r\n'
            'Content-Type: text/plain\r\n'
            'Connection: close\r\n'
            '\r\n'
            'raw-hijacked',
          );
          await socket.flush();
          await socket.close();
        }),
      )
      ..get(
        '/hijack-hold',
        (_) => Response.hijack((socket) {
          socket.write(
            'HTTP/1.1 101 Switching Protocols\r\n'
            'Upgrade: custom\r\n'
            'Connection: Upgrade\r\n'
            '\r\n',
          );
        }),
      );
  }
}

void main() {
  late _RealtimeTestApp app;
  late SarusServer server;
  late HttpClient client;

  setUp(() async {
    app = _RealtimeTestApp();
    server = await app.start(host: InternetAddress.loopbackIPv4, port: 0);
    client = HttpClient()..findProxy = (_) => 'DIRECT';
  });

  tearDown(() async {
    client.close(force: true);
    await app.stop(force: true);
  });

  test('upgrades WebSocket, echoes, negotiates protocol, and pings', () async {
    final socket = await WebSocket.connect(
      'ws://localhost:${server.port}/ws',
      protocols: const ['unknown', 'chat.v1'],
      headers: const {'Origin': 'https://app.example.com'},
    );
    addTearDown(socket.close);

    expect(socket.protocol, 'chat.v1');
    expect(await app.negotiatedProtocol.future, 'chat.v1');
    expect(await app.seenPingInterval.future, const Duration(seconds: 15));
    expect(await app.seenRequestId.future, isNotEmpty);
    expect(server.activeWebSocketCount, 1);

    final reply = Completer<Object?>();
    socket
      ..listen(reply.complete)
      ..add('hello');
    expect(await reply.future, 'echo:hello');
  });

  test('allows non-browser WebSocket upgrades without Origin header', () async {
    final socket = await WebSocket.connect('ws://localhost:${server.port}/ws');
    addTearDown(socket.close);

    final reply = Completer<Object?>();
    socket
      ..listen(reply.complete)
      ..add('ping');
    expect(await reply.future, 'echo:ping');
  });

  test('rejects disallowed Origin with 403 Forbidden', () async {
    final socket = await Socket.connect(
      InternetAddress.loopbackIPv4,
      server.port,
    );
    try {
      socket.write(
        'GET /ws HTTP/1.1\r\n'
        'Host: localhost:${server.port}\r\n'
        'Connection: Upgrade\r\n'
        'Upgrade: websocket\r\n'
        'Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\n'
        'Sec-WebSocket-Version: 13\r\n'
        'Origin: https://evil.example.net\r\n\r\n',
      );
      await socket.flush();
      final response = await utf8.decoder
          .bind(socket)
          .first
          .timeout(const Duration(seconds: 2));
      expect(response, startsWith('HTTP/1.1 403'));
    } finally {
      await socket.close();
    }
  });

  test(
    'rejects non-upgrade and invalid WebSocket handshakes with 400',
    () async {
      final plainReq = await client.getUrl(
        Uri.parse('http://localhost:${server.port}/ws'),
      );
      final plainRes = await plainReq.close();
      await plainRes.drain<void>();
      expect(plainRes.statusCode, HttpStatus.badRequest);

      final socket = await Socket.connect(
        InternetAddress.loopbackIPv4,
        server.port,
      );
      try {
        socket.write(
          'GET /ws HTTP/1.1\r\n'
          'Host: localhost:${server.port}\r\n'
          'Connection: Upgrade\r\n'
          'Upgrade: websocket\r\n'
          'Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\n'
          'Sec-WebSocket-Version: 8\r\n\r\n',
        );
        await socket.flush();
        final response = await utf8.decoder
            .bind(socket)
            .first
            .timeout(const Duration(seconds: 2));
        expect(response, startsWith('HTTP/1.1 400'));
      } finally {
        await socket.close();
      }
    },
  );

  test('sends 1001 Going Away to active WebSockets on stop()', () async {
    final socket = await WebSocket.connect('ws://localhost:${server.port}/ws');
    final clientClosed = Completer<int?>();
    socket.listen(
      (_) {},
      onDone: () => clientClosed.complete(socket.closeCode),
    );

    expect(server.activeWebSocketCount, 1);
    await app.stop(grace: const Duration(seconds: 2));

    expect(await clientClosed.future, WebSocketStatus.goingAway);
    expect(server.activeWebSocketCount, 0);
  });

  test('supports raw socket hijack and rejects HEAD with 405', () async {
    final req = await client.getUrl(
      Uri.parse('http://localhost:${server.port}/hijack'),
    );
    final res = await req.close();
    final body = await utf8.decoder.bind(res).join();
    expect(res.statusCode, HttpStatus.ok);
    expect(body, 'raw-hijacked');

    final headReq = await client.headUrl(
      Uri.parse('http://localhost:${server.port}/hijack'),
    );
    final headRes = await headReq.close();
    await headRes.drain<void>();
    expect(headRes.statusCode, HttpStatus.methodNotAllowed);
    expect(headRes.headers.value(HttpHeaders.allowHeader), 'GET');
  });

  test('closes tracked hijacked sockets on shutdown', () async {
    final socket = await Socket.connect(
      InternetAddress.loopbackIPv4,
      server.port,
    );
    final done = Completer<void>();
    socket
      ..listen((_) {}, onDone: done.complete)
      ..write(
        'GET /hijack-hold HTTP/1.1\r\n'
        'Host: localhost:${server.port}\r\n'
        'Connection: Upgrade\r\n\r\n',
      );
    await socket.flush();

    // Wait briefly for the hijack callback to register on the server.
    for (var i = 0; i < 40 && server.activeHijackedSocketCount == 0; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }
    expect(server.activeHijackedSocketCount, 1);

    await app.stop(grace: const Duration(milliseconds: 300));
    await done.future.timeout(const Duration(seconds: 2));
    expect(server.activeHijackedSocketCount, 0);
  });
}
