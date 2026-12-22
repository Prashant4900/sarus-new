/// Exception thrown when production build validation or staging fails.
class BuildException implements Exception {
  /// Creates a [BuildException] with a user-facing [message] and [exitCode].
  const new(this.message, {this.exitCode = 1});

  /// Description of the failure.
  final String message;

  /// Process exit code associated with the failure.
  final int exitCode;

  @override
  String toString() => message;
}
