import 'dart:convert';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:sarus/sarus.dart';
import 'package:test/test.dart';

Future<(int, String)> _request(String method, int port, String path) async {
  final client = HttpClient()..findProxy = (_) => 'DIRECT';
  try {
    final request = await client.open(method, '127.0.0.1', port, path);
    final response = await request.close();
    final body = await utf8.decodeStream(response);
    return (response.statusCode, body);
  } finally {
    client.close(force: true);
  }
}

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
  void routes(SarusRouter router) {
    router
      ..get('/', (_) => Response.text('ok'))
      ..get('/unauth', (_) => throw const UnauthorizedException('Denied'))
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

      await _request('GET', app.boundPort, '/?v=1');
      await _request('OPTIONS', app.boundPort, '/');
      await _request('GET', app.boundPort, '/unauth');
      await _request('GET', app.boundPort, '/missing');
      await _request('GET', app.boundPort, '/boom');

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

      await _request('GET', app.boundPort, '/');
      expect(out.toString(), isEmpty);
      expect(err.toString(), isEmpty);
    });
  });
}
