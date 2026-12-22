/// Base definition for an allowlisted environment variable.
sealed class EnvField<T extends Object> {
  /// Creates an [EnvField] named [name].
  const new(
    this.name, {
    this.defaultValue,
    this.isRequired = false,
    this.isSecret = false,
  });

  /// Environment variable key name (for example, `'PORT'`).
  final String name;

  /// Fallback value used when the variable is unset.
  final T? defaultValue;

  /// Whether startup fails if the variable is missing and has no default.
  final bool isRequired;

  /// Whether raw values should be omitted from parsing error messages.
  final bool isSecret;

  /// Parses [raw] into type [T], throwing [FormatException] if invalid.
  T parse(String raw);

  FormatException _invalidValue(String type, String raw) => FormatException(
    isSecret
        ? 'Invalid $type for secret env "$name".'
        : 'Invalid $type for env "$name": "$raw".',
  );
}

/// String environment variable definition.
final class EnvString extends EnvField<String> {
  /// Creates an [EnvString] field named [name].
  const new(super.name, {super.defaultValue, super.isRequired, super.isSecret});

  @override
  String parse(String raw) => raw;
}

/// Integer environment variable definition.
final class EnvInt extends EnvField<int> {
  /// Creates an [EnvInt] field named [name].
  const new(super.name, {super.defaultValue, super.isRequired, super.isSecret});

  @override
  int parse(String raw) {
    final parsed = int.tryParse(raw.trim());
    if (parsed == null) {
      throw _invalidValue('integer', raw);
    }
    return parsed;
  }
}

/// Boolean environment variable definition.
///
/// Accepts `true`/`1`/`yes` and `false`/`0`/`no` (case-insensitive).
final class EnvBool extends EnvField<bool> {
  /// Creates an [EnvBool] field named [name].
  const new(super.name, {super.defaultValue, super.isRequired, super.isSecret});

  @override
  bool parse(String raw) {
    switch (raw.trim().toLowerCase()) {
      case 'true' || '1' || 'yes':
        return true;
      case 'false' || '0' || 'no':
        return false;
      default:
        throw _invalidValue('boolean', raw);
    }
  }
}

/// Delimited list of strings environment variable definition.
final class EnvList extends EnvField<List<String>> {
  /// Creates an [EnvList] field named [name] split by [separator].
  const new(
    super.name, {
    this.separator = ',',
    super.defaultValue,
    super.isRequired,
    super.isSecret,
  });

  /// Separator used to split raw values into list items.
  final String separator;

  @override
  List<String> parse(String raw) {
    final items = raw
        .split(separator)
        .map((item) => item.trim())
        .where((item) => item.isNotEmpty)
        .toList();
    return List.unmodifiable(items);
  }
}
