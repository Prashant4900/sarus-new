import 'package:sarus/sarus.dart';
import 'package:test/test.dart';

class _AppConfig extends SarusConfig {
  const new({required this.port});

  final int port;
}

void main() {
  test('SarusConfig can be extended by custom config classes', () {
    const SarusConfig config = _AppConfig(port: 8080);
    expect(config, isA<SarusConfig>());
    expect((config as _AppConfig).port, 8080);
  });
}
