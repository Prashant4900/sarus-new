import 'package:sarus/sarus.dart';
import 'package:test/test.dart';

class _AppConfig extends SarusConfig {
  const new({required this.port});
  final int port;
}

class _CorsApp extends SarusApplication {
  new(this.policy);
  final CorsConfig policy;
  @override
  bool get logRequests => false;
  @override
  CorsConfig get cors => policy;
  @override
  void routes(RelicRouter router) {
    router.get(
      '/',
      (_) => Response.ok(
        headers: Headers.fromMap({
          'vary': ['Accept-Encoding'],
        }),
      ),
    );
  }
}

void main() {
  test('config remains extensible', () {
    const SarusConfig config = _AppConfig(port: 8080);
    expect(config, isA<SarusConfig>());
    expect((config as _AppConfig).port, 8080);
  });
  test('CORS matches one configured origin and merges Vary', () async {
    final client = SarusTestClient(
      _CorsApp(
        const CorsConfig(
          allowedOrigins: ['https://a.example.com', 'https://b.example.com'],
        ),
      ),
    );
    final allowed = await client.get(
      '/',
      headers: {'origin': 'https://b.example.com'},
    );
    expect(allowed.headers['access-control-allow-origin'], [
      'https://b.example.com',
    ]);
    expect(allowed.headers['vary']?.join(', '), contains('Accept-Encoding'));
    expect(allowed.headers['vary']?.join(', '), contains('Origin'));
    final denied = await client.get(
      '/',
      headers: {'origin': 'https://evil.example.com'},
    );
    expect(denied.headers['access-control-allow-origin'], isNull);
  });
}
