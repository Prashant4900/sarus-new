import 'package:sarus/sarus.dart';
import 'package:test/test.dart';

import 'support/http_helper.dart';

class _CorsApp extends SarusApplication {
  new(this.policy, {this.vary = const ['Accept-Encoding']});
  final CorsConfig policy;
  final List<String> vary;
  @override
  bool get logRequests => false;
  @override
  CorsConfig get cors => policy;
  @override
  void routes(RelicRouter router) {
    router.get(
      '/',
      (_) => Response.ok(headers: Headers.fromMap({'vary': vary})),
    );
  }
}

void main() {
  test('CORS matches one configured origin and merges Vary', () async {
    final client = await startTestApp(
      _CorsApp(
        const CorsConfig(
          allowedOrigins: ['https://a.example.com', 'https://b.example.com'],
        ),
      ),
    );
    final allowed = await client(
      'GET',
      '/',
      headers: {'origin': 'https://b.example.com'},
    );
    expect(allowed.headers['access-control-allow-origin'], [
      'https://b.example.com',
    ]);
    expect(allowed.headers.vary?.fields, ['accept-encoding', 'origin']);
    final denied = await client(
      'GET',
      '/',
      headers: {'origin': 'https://evil.example.com'},
    );
    expect(denied.headers['access-control-allow-origin'], isNull);
  });

  test(
    'native Vary codec preserves wildcard and deduplicates field names',
    () async {
      const cors = CorsConfig(allowedOrigins: ['https://a.example.com']);
      final wildcard = await startTestApp(_CorsApp(cors, vary: ['*']));
      final wildcardResponse = await wildcard('GET', '/');
      expect(wildcardResponse.headers.vary?.isWildcard, isTrue);
      final duplicate = await startTestApp(
        _CorsApp(cors, vary: ['ORIGIN, Accept-Encoding', 'origin']),
      );
      final response = await duplicate('GET', '/');
      expect(response.headers.vary?.fields, ['origin', 'accept-encoding']);
    },
  );

  test('credentialed wildcard CORS emits a valid single origin', () async {
    final client = await startTestApp(
      _CorsApp(const CorsConfig(allowCredentials: true)),
    );
    final allowed = await client(
      'GET',
      '/',
      headers: {'origin': 'https://a.example.com'},
    );
    expect(
      allowed.headers.accessControlAllowOrigin?.origin?.encode(),
      'https://a.example.com',
    );
    expect(allowed.headers.accessControlAllowCredentials, isTrue);
    expect(allowed.headers.vary?.fields, contains('origin'));
    final absent = await client('GET', '/');
    expect(absent.headers.accessControlAllowOrigin, isNull);
    final invalid = await client(
      'GET',
      '/',
      headers: {'origin': 'https://a.example.com/path'},
    );
    expect(invalid.headers.accessControlAllowOrigin, isNull);
  });
}
