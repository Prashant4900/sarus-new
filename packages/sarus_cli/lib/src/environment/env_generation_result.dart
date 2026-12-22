/// Name/value pair emitted as a Docker `ENV` entry from `sarus.env`.
class DockerEnvVariable {
  /// Creates a [DockerEnvVariable].
  const new({required this.name, required this.value});

  /// Environment variable key name.
  final String name;

  /// Default string value, or empty string when unset or secret.
  final String value;
}

/// Result returned by environment file generation.
class EnvGenerationResult {
  /// Creates an [EnvGenerationResult].
  const new({
    required this.configured,
    this.changedFiles = const [],
    this.variableCount = 0,
    this.defaultPort = 8080,
    this.dockerVariables = const [],
    this.envFiles = const [],
  });

  /// Empty result when `pubspec.yaml` or `sarus.env` is not configured.
  static const skipped = EnvGenerationResult(configured: false);

  /// Whether `sarus.env` configuration was found and processed.
  final bool configured;

  /// Relative file paths that were created or updated.
  final List<String> changedFiles;

  /// Number of allowlisted environment variables in the schema.
  final int variableCount;

  /// Default port resolved from `sarus.env.variables.PORT`, or `8080`.
  final int defaultPort;

  /// Docker `ENV` declarations derived from `sarus.env.variables`.
  final List<DockerEnvVariable> dockerVariables;

  /// Configured local environment files.
  final List<String> envFiles;
}
