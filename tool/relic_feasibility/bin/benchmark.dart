import 'dart:convert';
import 'dart:io';

import 'package:relic/relic.dart';
import 'package:sarus/sarus.dart' as sarus;

const _requests = 5000;
const _concurrency = 8;
const _warmup = 3000;

class _App extends sarus.SarusApplication {
  @override
  bool get logRequests => false;

  @override
  void routes(sarus.RelicRouter router) {
    router.get(
      '/users/:id',
      (request) => sarus.Response.json({
        'id': request.rawPathParameters[#id],
        'message': 'hello',
      }),
    );
  }
}

Future<void> main() async {
  final sarusApp = _App();
  final sarusServer = await sarusApp.start(
    host: InternetAddress.loopbackIPv4,
    port: 0,
  );
  final relicRouter = RelicRouter()
    ..get(
      '/users/:id',
      (request) => Response.ok(
        body: Body.fromString(
          jsonEncode({
            'id': request.rawPathParameters[#id],
            'message': 'hello',
          }),
          mimeType: MimeType.json,
        ),
      ),
    );
  final relicServer = RelicServer(
    () => IOAdapter.bind(InternetAddress.loopbackIPv4),
  );
  try {
    await relicServer.mountAndStart(relicRouter.asHandler);
    final ports = {'sarus': sarusServer.port, 'relic': relicServer.port};
    stdout
      ..writeln(
        'Dart ${Platform.version.split(' ').first}, '
        '${Platform.operatingSystem}, $_requests requests per round, '
        'concurrency $_concurrency.',
      )
      ..writeln(
        'Warmup $_warmup requests per engine, '
        'one process and loopback transport.',
      );
    for (final port in ports.values) {
      await _measure(port, _warmup);
    }
    for (var round = 1; round <= 5; round++) {
      final order = round.isOdd
          ? ports.entries
          : ports.entries.toList().reversed;
      for (final target in order) {
        final stats = await _measure(target.value, _requests);
        stdout.writeln(
          'Round $round ${target.key}: ${stats.rps.toStringAsFixed(0)} req/s, p50 ${stats.p50} µs, p95 ${stats.p95} µs, p99 ${stats.p99} µs',
        );
      }
    }
  } finally {
    await relicServer.close(force: true);
    await sarusApp.stop(force: true);
  }
}

Future<({double rps, int p50, int p95, int p99})> _measure(
  int port,
  int count,
) async {
  final client = HttpClient()..findProxy = (_) => 'DIRECT';
  final latencies = <int>[];
  var next = 0;
  final elapsed = Stopwatch()..start();

  Future<void> worker() async {
    while (next < count) {
      final id = next++;
      final timer = Stopwatch()..start();
      final request = await client.get('127.0.0.1', port, '/users/$id');
      final response = await request.close();
      final body = await utf8.decodeStream(response);
      if (response.statusCode != 200 ||
          body != '{"id":"$id","message":"hello"}') {
        throw StateError(
          'Unexpected response from port $port: ${response.statusCode} $body',
        );
      }
      latencies.add(timer.elapsedMicroseconds);
    }
  }

  try {
    await Future.wait(List.generate(_concurrency, (_) => worker()));
    elapsed.stop();
  } finally {
    client.close(force: true);
  }
  latencies.sort();
  int percentile(double value) =>
      latencies[((latencies.length - 1) * value).ceil()];
  return (
    rps: count * 1000000 / elapsed.elapsedMicroseconds,
    p50: percentile(0.50),
    p95: percentile(0.95),
    p99: percentile(0.99),
  );
}
