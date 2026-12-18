import 'package:sarus/sarus.dart';
import 'package:test/test.dart';

class _AppConfig extends SarusConfig {
  const new({required this.port});

  final int port;
}

void main() {
  group('SarusConfig', () {
    test('can be extended by custom config classes', () {
      const SarusConfig config = _AppConfig(port: 8080);
      expect(config, isA<SarusConfig>());
      expect((config as _AppConfig).port, 8080);
    });
  });

  group('CorsConfig', () {
    test('is a SarusConfig and handles wildcard vs allowCredentials', () {
      const wildcard = CorsConfig();
      expect(wildcard, isA<SarusConfig>());
      final wildcardHeaders = wildcard.headersFor(
        Request.test(headers: {'Origin': 'https://a.example.com'}),
      );
      expect(wildcardHeaders['Access-Control-Allow-Origin'], '*');
      expect(wildcardHeaders.containsKey('Vary'), isFalse);

      const withCreds = CorsConfig(
        allowCredentials: true,
        exposedHeaders: ['X-Request-Id'],
        maxAge: Duration(minutes: 10),
      );
      final credHeaders = withCreds.headersFor(
        Request.test(
          method: 'OPTIONS',
          headers: {'Origin': 'https://a.example.com'},
        ),
      );
      expect(
        credHeaders['Access-Control-Allow-Origin'],
        'https://a.example.com',
      );
      expect(credHeaders['Access-Control-Allow-Credentials'], 'true');
      expect(credHeaders['Access-Control-Expose-Headers'], 'X-Request-Id');
      expect(credHeaders['Access-Control-Max-Age'], '600');
      expect(credHeaders['Vary'], 'Origin');
    });

    test('enforces allowedOrigins list and merges existing Vary headers', () {
      const policy = CorsConfig(
        allowedOrigins: ['https://a.example.com', 'https://b.example.com'],
      );

      final allowed = policy.headersFor(
        Request.test(headers: {'Origin': 'https://b.example.com'}),
      );
      expect(allowed['Access-Control-Allow-Origin'], 'https://b.example.com');
      expect(allowed['Vary'], 'Origin');

      final disallowed = policy.headersFor(
        Request.test(headers: {'Origin': 'https://evil.example.com'}),
      );
      expect(disallowed.containsKey('Access-Control-Allow-Origin'), isFalse);
      expect(disallowed['Vary'], 'Origin');

      final noOrigin = policy.headersFor(Request.test());
      expect(noOrigin.containsKey('Access-Control-Allow-Origin'), isFalse);

      final merged = policy.applyToResponse(
        Request.test(headers: {'Origin': 'https://a.example.com'}),
        Response.text('ok', headers: {'Vary': 'Accept-Encoding'}),
      );
      expect(merged.headers['vary'], 'Accept-Encoding, Origin');
    });

    test('returns empty headers when allowedOrigins is empty', () {
      const disabled = CorsConfig(allowedOrigins: []);
      expect(
        disabled.headersFor(
          Request.test(headers: {'Origin': 'https://a.example.com'}),
        ),
        isEmpty,
      );
    });
  });
}
