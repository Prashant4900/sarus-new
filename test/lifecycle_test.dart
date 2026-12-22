import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:sarus/sarus.dart' hide HttpException;
import 'package:test/test.dart';

import 'support/http_helper.dart';

const _timeout = Duration(seconds: 5);

class _App extends SarusApplication {
  new({
    this.onSetup,
    this.onDispose,
    this.handler,
    this.tls,
    this.grace,
    this.shared = false,
  });

  final FutureOr<void> Function()? onSetup;
  final FutureOr<void> Function()? onDispose;
  final Handler? handler;
  final SecurityContext? tls;
  final Duration? grace;
  @override
  final bool shared;
  int setups = 0;
  int disposals = 0;

  @override
  Object get host => InternetAddress.loopbackIPv4;

  @override
  bool get logRequests => false;

  @override
  SecurityContext? get securityContext => tls;

  @override
  Duration? get shutdownGracePeriod => grace;

  @override
  Future<void> setup() async {
    setups++;
    await onSetup?.call();
  }

  @override
  Future<void> dispose() async {
    disposals++;
    await onDispose?.call();
  }

  @override
  void routes(RelicRouter router) {
    router.get('/', handler ?? (_) => Response.text('ready'));
  }
}

void main() {
  test(
    'stop waits for startup and concurrent callers share disposal',
    () async {
      final setup = Completer<void>();
      final disposeEntered = Completer<void>();
      final dispose = Completer<void>();
      final app = _App(
        onSetup: () => setup.future,
        onDispose: () {
          disposeEntered.complete();
          return dispose.future;
        },
      );
      addTearDown(() async {
        if (!setup.isCompleted) setup.complete();
        if (!dispose.isCompleted) dispose.complete();
        await app.stop(force: true);
      });

      final starting = app.start(port: 0);
      final stopping = app.stop();
      final alsoStopping = app.stop();
      await expectLater(app.start(port: 0), throwsStateError);
      await expectLater(app.buildHandler(), throwsStateError);
      setup.complete();
      await starting;
      await disposeEntered.future.timeout(_timeout);
      expect(app.isRunning, isFalse);
      expect(app.disposals, 1);
      await expectLater(app.start(port: 0), throwsStateError);
      dispose.complete();
      await Future.wait([stopping, alsoStopping]);
      await app.stop();
      expect(app.setups, 1);
      expect(app.disposals, 1);
    },
  );

  test('failed setup rolls back even when stop is already waiting', () async {
    final setup = Completer<void>();
    final app = _App(onSetup: () => setup.future);
    final starting = app.start(port: 0);
    final failed = expectLater(starting, throwsStateError);
    final stopping = app.stop();
    setup.completeError(StateError('setup failed'));
    await failed;
    await stopping;
    expect(app.isRunning, isFalse);
    expect(app.disposals, 1);
    await app.stop();
    expect(app.disposals, 1);
  });

  test('bind failure rolls back and a later start can retry', () async {
    final app = _App();
    final existing = _App();
    addTearDown(() => app.stop(force: true));
    addTearDown(() => existing.stop(force: true));
    await existing.start(port: 0);
    final port = existing.boundPort;
    await expectLater(app.start(port: port), throwsA(isA<SocketException>()));
    expect(app.isRunning, isFalse);
    expect(app.setups, 1);
    expect(app.disposals, 1);

    await existing.stop();
    await app.start(port: port);
    expect(app.boundPort, port);
    expect((await sendHttp('GET', port, '/')).$2, 'ready');
    expect(app.setups, 2);
  });

  test('prepared handler setup is reused and disposed on stop', () async {
    final app = _App();
    addTearDown(app.stop);
    await app.buildHandler();
    await app.start(port: 0);
    expect((await sendHttp('GET', app.boundPort, '/')).$2, 'ready');
    expect(app.setups, 1);
    await app.stop();
    expect(app.disposals, 1);
    await app.start(port: 0);
    expect((await sendHttp('GET', app.boundPort, '/')).$2, 'ready');
    expect(app.setups, 2);
  });

  test('a failed disposal reports its error and permits restart', () async {
    var fail = true;
    final app = _App(
      onDispose: () {
        if (fail) throw StateError('disposal failed');
      },
    );
    addTearDown(() async {
      fail = false;
      await app.stop(force: true);
    });
    await app.start(port: 0);
    await expectLater(app.stop(), throwsStateError);
    expect(app.isRunning, isFalse);
    fail = false;
    await app.start(port: 0);
    expect(app.setups, 2);
  });

  test('shared binds allow Relic servers on the same port', () async {
    final first = _App(shared: true);
    final second = _App(shared: true);
    addTearDown(first.stop);
    addTearDown(second.stop);
    await first.start(port: 0);
    final port = first.boundPort;
    await second.start(port: port);
    expect(second.boundPort, port);
    await first.stop();
    expect((await sendHttp('GET', port, '/')).$2, 'ready');
  });

  test(
    'graceful shutdown delegates draining to Relic before disposal',
    () async {
      final entered = Completer<void>();
      final finish = Completer<void>();
      final app = _App(
        handler: (_) async {
          entered.complete();
          await finish.future;
          return Response.text('finished');
        },
      );
      addTearDown(() async {
        if (!finish.isCompleted) finish.complete();
        await app.stop(force: true);
      });
      final server = await app.start(port: 0);
      final request = sendHttp('GET', server.port, '/');
      await entered.future.timeout(_timeout);
      expect((await server.connectionsInfo()).active, greaterThan(0));
      final stopping = app.stop(grace: _timeout);
      await Future<void>.delayed(Duration.zero);
      expect(app.disposals, 0);
      finish.complete();
      expect((await request.timeout(_timeout)).$2, 'finished');
      await stopping.timeout(_timeout);
      expect(app.disposals, 1);
      expect(app.isRunning, isFalse);
    },
  );

  for (final force in [false, true]) {
    test(
      'closes a stuck request (${force ? 'forced' : 'grace deadline'})',
      () async {
        final entered = Completer<void>();
        final finish = Completer<void>();
        final app = _App(
          grace: const Duration(milliseconds: 50),
          handler: (_) async {
            entered.complete();
            await finish.future;
            return Response.noContent();
          },
        );
        addTearDown(() async {
          if (!finish.isCompleted) finish.complete();
          await app.stop(force: true);
        });
        final server = await app.start(port: 0);
        final failed = expectLater(
          sendHttp('GET', server.port, '/'),
          throwsA(anyOf(isA<HttpException>(), isA<SocketException>())),
        );
        await entered.future.timeout(_timeout);
        await app.stop(force: force).timeout(_timeout);
        await failed.timeout(_timeout);
        expect(app.disposals, 1);
        expect(app.isRunning, isFalse);
        finish.complete();
      },
    );
  }

  test(
    'native WebSocket peers receive going-away on application stop',
    () async {
      final app = _App(
        handler: (_) => WebSocketUpgrade((socket) => socket.sendText('ready')),
      );
      addTearDown(() => app.stop(force: true));
      final server = await app.start(port: 0);
      final client = HttpClient()..findProxy = (_) => 'DIRECT';
      addTearDown(() => client.close(force: true));
      final socket = await WebSocket.connect(
        'ws://127.0.0.1:${server.port}/',
        customClient: client,
      );
      addTearDown(socket.close);
      final messages = StreamIterator(socket);
      addTearDown(messages.cancel);
      expect(await messages.moveNext().timeout(_timeout), isTrue);
      expect(messages.current, 'ready');
      final stopping = app.stop(grace: _timeout);
      expect(await messages.moveNext().timeout(_timeout), isFalse);
      expect(socket.closeCode, 1001);
      await stopping.timeout(_timeout);
    },
  );

  test('native hijacked channel closes on application stop', () async {
    final entered = Completer<void>();
    final app = _App(
      handler: (_) => Hijack((channel) {
        channel.sink.add(Uint8List.fromList(utf8.encode('ready')));
        entered.complete();
      }),
    );
    addTearDown(() => app.stop(force: true));
    final server = await app.start(port: 0);
    final socket = await Socket.connect(
      InternetAddress.loopbackIPv4,
      server.port,
    );
    addTearDown(socket.destroy);
    final incoming = socket.fold<List<int>>(
      [],
      (bytes, chunk) => bytes..addAll(chunk),
    );
    socket.write('GET / HTTP/1.1\r\nHost: localhost\r\n\r\n');
    await socket.flush();
    await entered.future.timeout(_timeout);
    await app.stop(grace: _timeout).timeout(_timeout);
    expect(utf8.decode(await incoming.timeout(_timeout)), 'ready');
  });

  test('serves HTTPS with a pinned test certificate and restarts', () async {
    const certificate = 'test/support/tls/localhost-test-cert.pem';
    final security = SecurityContext()
      ..useCertificateChain(certificate)
      ..usePrivateKey('test/support/tls/localhost-test-key.pem');
    final app = _App(tls: security);
    addTearDown(app.stop);
    final server = await app.start(host: '127.0.0.1', port: 0);
    final port = server.port;
    final expectedCertificate = File(certificate).readAsStringSync().trim();
    final client = HttpClient(context: SecurityContext())
      ..badCertificateCallback = (cert, host, peerPort) {
        return host == '127.0.0.1' &&
            peerPort == port &&
            cert.pem.trim() == expectedCertificate;
      }
      ..findProxy = (_) => 'DIRECT';
    addTearDown(() => client.close(force: true));
    final request = await client.getUrl(Uri.parse('https://127.0.0.1:$port/'));
    final response = await request.close();
    expect(response.statusCode, 200);
    expect(await utf8.decodeStream(response), 'ready');
    await app.stop();
    await app.start(port: port);
    expect(app.boundPort, port);
  });
}
