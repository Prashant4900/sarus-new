import 'dart:convert';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:sarus/sarus.dart';
import 'package:test/test.dart';

import 'support/http_helper.dart';

class _LoggedApp extends SarusApplication {
  new(this._logger, {this.enableRequestLogs = true});

  final SarusLogger _logger;
  final bool enableRequestLogs;

  @override
  SarusLogger get logger => _logger;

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
      ..get('/boom', (_) => throw StateError('boom'));
  }
}

void main() {
  group('SarusLogger', () {
    test('filters by minLevel and routes errors to stderrSink', () {
      final out = StringBuffer();
      final err = StringBuffer();
      SarusLogger(
          minLevel: LogLevel.warn,
          includeTimestamp: false,
          stdoutSink: out,
          stderrSink: err,
        )
        ..debug('hidden debug')
        ..info('hidden info')
        ..warn('visible warn')
        ..error('visible error', StateError('bad'));

      expect(out.toString(), '[WARN] visible warn\n');
      expect(
        err.toString(),
        allOf(contains('[ERROR] visible error'), contains('Bad state: bad')),
      );
    });

    test('uses injected clock for deterministic timestamps', () {
      final out = StringBuffer();
      withClock(Clock.fixed(DateTime(2026, 3, 4, 5, 6, 7)), () {
        SarusLogger(stdoutSink: out).info('tick');
      });

      expect(out.toString(), '[2026-03-04 05:06:07] [INFO] tick\n');
    });

    test('emits structured JSON logs with error and stackTrace', () {
      final out = StringBuffer();
      final err = StringBuffer();
      final fixedTime = DateTime.utc(2026, 3, 4, 5, 6, 7);
      final trace = StackTrace.fromString('#0 main (file:///app.dart:10:3)');

      withClock(Clock.fixed(fixedTime), () {
        SarusLogger(json: true, stdoutSink: out, stderrSink: err)
          ..info('started')
          ..error('failed', StateError('boom'), trace);
      });

      final infoJson =
          jsonDecode(out.toString().trim()) as Map<String, Object?>;
      expect(infoJson, {
        'timestamp': '2026-03-04T05:06:07.000Z',
        'level': 'INFO',
        'message': 'started',
      });

      final errJson = jsonDecode(err.toString().trim()) as Map<String, Object?>;
      expect(errJson['timestamp'], '2026-03-04T05:06:07.000Z');
      expect(errJson['level'], 'ERROR');
      expect(errJson['message'], 'failed');
      expect(errJson['error'], 'Bad state: boom');
      expect(errJson['stackTrace'], contains('app.dart 10:3'));

      final noTsOut = StringBuffer();
      SarusLogger(
        json: true,
        includeTimestamp: false,
        stdoutSink: noTsOut,
      ).info('quiet');
      expect(jsonDecode(noTsOut.toString().trim()), {
        'level': 'INFO',
        'message': 'quiet',
      });
    });

    test('supports custom LogFormatter', () {
      final out = StringBuffer();
      final err = StringBuffer();
      final fixedTime = DateTime.utc(2026, 3, 4, 5, 6, 7);

      withClock(Clock.fixed(fixedTime), () {
        SarusLogger(
            formatter: (record) =>
                '${record.timestamp.toIso8601String()}|'
                '${record.level.label}|${record.message}|${record.error}',
            stdoutSink: out,
            stderrSink: err,
          )
          ..info('hello')
          ..error('oops', 'details');
      });

      expect(out.toString(), '2026-03-04T05:06:07.000Z|INFO|hello|null\n');
      expect(err.toString(), '2026-03-04T05:06:07.000Z|ERROR|oops|details\n');
    });
  });

  group('LoggingMiddleware in SarusApplication', () {
    test('logs 2xx, 204 OPTIONS, 4xx, and 500 request activity', () async {
      final out = StringBuffer();
      final err = StringBuffer();
      final logger = SarusLogger(
        includeTimestamp: false,
        stdoutSink: out,
        stderrSink: err,
      );

      final app = _LoggedApp(logger);
      await app.start(host: InternetAddress.loopbackIPv4, port: 0);
      addTearDown(app.stop);

      await sendHttp('GET', app.boundPort, '/?v=1');
      await sendHttp('OPTIONS', app.boundPort, '/');
      await sendHttp('GET', app.boundPort, '/unauth');
      await sendHttp('GET', app.boundPort, '/missing');
      await sendHttp('GET', app.boundPort, '/boom');

      final outText = out.toString();
      expect(outText, contains('[INFO] GET /?v=1 -> 200 ('));
      expect(outText, contains('[INFO] OPTIONS / -> 204 ('));
      expect(outText, contains('[WARN] GET /unauth -> 401 ('));
      expect(outText, contains('[WARN] GET /missing -> 404 ('));

      final errText = err.toString();
      expect(errText, contains('[ERROR] GET /boom -> 500 ('));
      expect(errText, contains('Unhandled error handling GET /boom'));
    });

    test('respects logRequests = false', () async {
      final out = StringBuffer();
      final err = StringBuffer();
      final logger = SarusLogger(
        includeTimestamp: false,
        stdoutSink: out,
        stderrSink: err,
      );

      final app = _LoggedApp(logger, enableRequestLogs: false);
      await app.start(host: InternetAddress.loopbackIPv4, port: 0);
      addTearDown(app.stop);

      await sendHttp('GET', app.boundPort, '/');
      expect(out.toString(), isEmpty);
      expect(err.toString(), isEmpty);
    });

    test(
      'logs upgrade intent without claiming a successful handshake',
      () async {
        final out = StringBuffer();
        final app = _LoggedApp(SarusLogger(stdoutSink: out));
        await app.start(host: InternetAddress.loopbackIPv4, port: 0);
        addTearDown(app.stop);

        // Relic validates the handshake after application middleware returns.
        final (status, _, _) = await sendHttp('GET', app.boundPort, '/live');
        expect(status, 400);
        expect(out.toString(), contains('GET /live -> websocket upgrade'));
        expect(out.toString(), isNot(contains('-> 101')));
      },
    );
  });
}
