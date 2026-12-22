/// Base exception for framework-defined Sarus failures.
abstract class SarusException implements Exception {
  /// Creates a framework exception.
  const new();

  /// Human-readable description of the failure.
  String get message;

  @override
  String toString() => '$runtimeType: $message';
}
