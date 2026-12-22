import 'dart:io';

/// The current `sarus` CLI version, kept in sync with `pubspec.yaml`.
const cliVersion = '0.0.1';

final _sdkVersionPattern = RegExp(r'^(\d+\.\d+\.\d+)');

/// Returns the host Dart SDK `major.minor.patch` version from
/// [Platform.version].
String detectSdkVersion([String? platformVersion]) {
  final raw = platformVersion ?? Platform.version;
  return _sdkVersionPattern.firstMatch(raw)?.group(1) ?? '3.14.3';
}
