import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:sarus/sarus.dart';
import 'package:test/test.dart';

Future<(int, String, HttpHeaders)> _get(int port, String path) async {
  final client = HttpClient()..findProxy = (_) => 'DIRECT';
  try {
    final request = await client.get('127.0.0.1', port, path);
    final response = await request.close();
    final body = await utf8.decodeStream(response);
    return (response.statusCode, body, response.headers);
  } finally {
    client.close(force: true);
  }
}

void main() {
  group('Sarus.parsePort', () {
    test(
      'parses blank and valid values, rejects non-numeric or out-of-range',
      () {
        expect(Sarus.parsePort(null), isNull);
        expect(Sarus.parsePort('   '), isNull);
        expect(Sarus.parsePort('0'), 0);
        expect(Sarus.parsePort('8080'), 8080);
        expect(Sarus.parsePort('65535'), 65535);
        expect(() => Sarus.parsePort('abc'), throwsFormatException);
        expect(() => Sarus.parsePort('-1'), throwsFormatException);
        expect(() => Sarus.parsePort('70000'), throwsFormatException);
      },
    );
  });

  group('SarusServer lifecycle & defaults', () {
    test('serves default routes and shuts down cleanly', () async {
      final server = SarusServer(port: 0);
      expect(server.isRunning, isFalse);

      await server.start();
      expect(server.isRunning, isTrue);
      expect(server.port, greaterThan(0));

      final (rootStatus, rootBody, _) = await _get(server.port, '/');
      expect(rootStatus, HttpStatus.ok);
      expect(rootBody, 'Hello from Sarus!');

      final (healthStatus, healthBody, _) = await _get(server.port, '/health');
      expect(healthStatus, HttpStatus.ok);
      expect(jsonDecode(healthBody), {'status': 'ok'});

      final (missingStatus, missingBody, _) = await _get(
        server.port,
        '/missing',
      );
      expect(missingStatus, HttpStatus.notFound);
      expect(jsonDecode(missingBody), {'error': 'Not Found'});

      await server.stop();
      expect(server.isRunning, isFalse);
    });

    test('supports custom handler and isolates unhandled errors', () async {
      final errorLogs = StringBuffer();
      final server = SarusServer(
        port: 0,
        logger: SarusLogger(includeTimestamp: false, stderrSink: errorLogs),
        handler: (request) async {
          if (request.uri.path == '/boom') {
            throw StateError('boom');
          }
          request.response
            ..statusCode = HttpStatus.ok
            ..write('custom:${request.uri.path}');
          await request.response.close();
        },
      );

      await server.start();
      addTearDown(server.stop);

      final (boomStatus, boomBody, _) = await _get(server.port, '/boom');
      expect(boomStatus, HttpStatus.internalServerError);
      expect(jsonDecode(boomBody), {'error': 'Internal Server Error'});
      expect(
        errorLogs.toString(),
        contains('Unhandled error handling GET /boom'),
      );

      final (okStatus, okBody, _) = await _get(server.port, '/ping');
      expect(okStatus, HttpStatus.ok);
      expect(okBody, 'custom:/ping');
    });
  });

  group('SarusServer production options', () {
    test(
      'supports shared binding, url, connectionsInfo, and grace stop',
      () async {
        final serverA = SarusServer(
          host: InternetAddress.loopbackIPv4,
          port: 0,
          shared: true,
          poweredByHeader: 'Sarus',
        );
        await serverA.start();
        addTearDown(() => serverA.stop(force: true));

        expect(serverA.isSecure, isFalse);
        expect(serverA.url.toString(), 'http://localhost:${serverA.port}');
        expect(serverA.connectionsInfo(), isNotNull);

        final (_, _, rootHeaders) = await _get(serverA.port, '/');
        expect(rootHeaders.value('x-powered-by'), 'Sarus');

        final serverB = SarusServer(
          host: InternetAddress.loopbackIPv4,
          port: serverA.port,
          shared: true,
        );
        await serverB.start();
        addTearDown(() => serverB.stop(force: true));

        // Graceful shutdown with grace timeout forces stuck handler to close.
        final holdCompleter = Completer<void>();
        final stuck = SarusServer(
          host: InternetAddress.loopbackIPv4,
          port: 0,
          handler: (req) async {
            await holdCompleter.future;
            await req.response.close();
          },
        );
        await stuck.start();

        final client = HttpClient()..findProxy = (_) => 'DIRECT';
        final reqFuture = client
            .get('127.0.0.1', stuck.port, '/hang')
            .then((r) => r.close())
            .catchError((Object _) => throw StateError('closed'));
        unawaited(reqFuture.then((_) {}, onError: (_) {}));

        await Future<void>.delayed(const Duration(milliseconds: 50));
        final stopwatch = Stopwatch()..start();
        await stuck.stop(grace: const Duration(milliseconds: 100));
        stopwatch.stop();
        expect(stopwatch.elapsedMilliseconds, lessThan(2000));
        holdCompleter.complete();
        client.close(force: true);
      },
    );

    test('sets https url scheme when securityContext is configured', () {
      final server = SarusServer(
        host: '127.0.0.1',
        port: 8443,
        securityContext: SecurityContext(),
      );
      expect(server.isSecure, isTrue);
      expect(server.url.toString(), 'https://127.0.0.1:8443');
    });

    test('isolates stray async errors inside guarded zone', () async {
      final errLogs = StringBuffer();
      final server = SarusServer(
        port: 0,
        logger: SarusLogger(includeTimestamp: false, stderrSink: errLogs),
        handler: (req) async {
          unawaited(Future<void>.error(StateError('stray-async-boom')));
          req.response
            ..statusCode = HttpStatus.ok
            ..write('survived');
          await req.response.close();
        },
      );
      await server.start();
      addTearDown(server.stop);

      final (status, body, _) = await _get(server.port, '/');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(status, HttpStatus.ok);
      expect(body, 'survived');
      expect(errLogs.toString(), contains('stray-async-boom'));
    });
  });
}
