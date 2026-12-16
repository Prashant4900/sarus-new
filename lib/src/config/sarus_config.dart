/// Base class for Sarus configuration objects.
///
/// Extend [SarusConfig] to mark and group configuration classes (such as
/// application, CORS, or custom user-defined configs) under a shared type.
abstract class SarusConfig {
  /// Creates a [SarusConfig].
  const new();
}
