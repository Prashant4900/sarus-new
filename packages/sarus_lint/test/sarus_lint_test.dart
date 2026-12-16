import 'dart:io';

import 'package:test/test.dart';

void main() {
  test('exposes lib/analysis_options.yaml with Sarus custom rules', () {
    final file = File('lib/analysis_options.yaml');
    expect(file.existsSync(), isTrue);

    final content = file.readAsStringSync();
    expect(content, contains('include: package:lints/recommended.yaml'));
    expect(content, contains('prefer_relative_imports'));
  });
}
