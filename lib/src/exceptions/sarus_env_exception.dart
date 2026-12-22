import 'package:sarus/src/exceptions/sarus_exception.dart';

/// Exception thrown when `SarusEnv.load` fails validation or parsing.
class SarusEnvException extends SarusException {
  /// Creates a [SarusEnvException] with one or more validation [errors].
  const new(this.errors);

  /// Human-readable validation and parsing error messages.
  final List<String> errors;

  @override
  String get message => errors.join('\n');

  @override
  String toString() =>
      'SarusEnvException:\n${errors.map((e) => '  - $e').join('\n')}';
}
