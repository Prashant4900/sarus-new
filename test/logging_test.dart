import 'dart:io';

import 'package:sarus/sarus.dart';
import 'package:test/test.dart';

import 'support/http_helper.dart';

class _LoggedApp extends SarusApplication {
  new({this.enableRequestLogs = true});

  final bool enableRequestLogs;
  final logs = <({String message, LoggerType type, StackTrace? stackTrace})>[];

  @override
  Logger get logger => (message, {stackTrace, type = LoggerType.info}) {
    logs.add((message: message, type: type, stackTrace: stackTrace));
  };

  @override
  bool get logRequests => enableRequestLogs;

  @override
  CorsConfig? get cors => const CorsConfig();

  @override
  void routes(RelicRouter router) {
    router
      ..get('/', (_) => Response.text('ok'))
      ..get('/unauth', (_) => throw const UnauthorizedException('Denied'))
      ..get('/live', (_) => WebSocketUpgrade((_) {}))
      ..get('/boom', (_) => throw StateError('boom'))
      ..post('/form', (request) async {
        await request.urlEncodedForm();
        return Response.noContent();
      });
  }
}

void main() {
  test(
    'native request logger records responses and application errors',
    () async {
      final app = _LoggedApp();
      await app.start(host: InternetAddress.loopbackIPv4, port: 0);
      addTearDown(app.stop);

      await sendHttp('GET', app.boundPort, '/?v=1');
      await sendHttp('OPTIONS', app.boundPort, '/');
      await sendHttp('GET', app.boundPort, '/unauth');
      await sendHttp('GET', app.boundPort, '/missing');
      await sendHttp('GET', app.boundPort, '/boom');

      final messages = app.logs.map((entry) => entry.message).join('\n');
      expect(messages, matches(RegExp(r'GET\s+\[200\] /\?v=1')));
      expect(messages, matches(RegExp(r'OPTIONS\s+\[204\] /')));
      expect(messages, matches(RegExp(r'GET\s+\[401\] /unauth')));
      expect(messages, matches(RegExp(r'GET\s+\[404\] /missing')));
      expect(messages, matches(RegExp(r'GET\s+\[500\] /boom')));
      final error = app.logs.singleWhere(
        (entry) => entry.type == LoggerType.error,
      );
      expect(error.message, contains('Unhandled error handling GET /boom'));
      expect(error.message, contains('Bad state: boom'));
      expect(error.stackTrace, isNotNull);
    },
  );

  test(
    'native request logger forwards exceptions with their stack trace',
    () async {
      final app = _LoggedApp();
      await app.start(host: InternetAddress.loopbackIPv4, port: 0);
      addTearDown(app.stop);

      final (status, _, _) = await sendHttp(
        'POST',
        app.boundPort,
        '/form',
        headers: {'content-type': 'application/json'},
        body: '{}',
      );
      expect(status, 415);
      final error = app.logs.single;
      expect(error.type, LoggerType.error);
      expect(error.message, contains('POST'));
      expect(error.message, contains('/form'));
      expect(error.stackTrace, isNotNull);
    },
  );

  test('disabling request logs preserves application error logging', () async {
    final app = _LoggedApp(enableRequestLogs: false);
    await app.start(host: InternetAddress.loopbackIPv4, port: 0);
    addTearDown(app.stop);

    await sendHttp('GET', app.boundPort, '/');
    expect(app.logs, isEmpty);
    await sendHttp('GET', app.boundPort, '/boom');
    expect(app.logs.single.type, LoggerType.error);
  });

  test(
    'native upgrade logging records the result before handshake validation',
    () async {
      final app = _LoggedApp();
      await app.start(host: InternetAddress.loopbackIPv4, port: 0);
      addTearDown(app.stop);

      final (status, _, _) = await sendHttp('GET', app.boundPort, '/live');
      // Relic logs the upgrade result, then validates the actual handshake.
      expect(status, 400);
      expect(app.logs.single.message, contains('[connected] /live'));
      expect(app.logs.single.message, isNot(contains('[101]')));
    },
  );
}
