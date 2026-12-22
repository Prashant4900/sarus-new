import 'dart:io';

import 'package:sarus/src/exceptions/sarus_env_exception.dart';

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
      throw FormatException(
        isSecret
            ? 'Invalid integer for secret env "$name".'
            : 'Invalid integer for env "$name": "$raw".',
      );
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
        throw FormatException(
          isSecret
              ? 'Invalid boolean for secret env "$name".'
              : 'Invalid boolean for env "$name": "$raw".',
        );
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

/// Allowlisted, type-safe environment container.
///
/// Only variables explicitly declared in `fields` are read from
/// `Platform.environment` and the optional environment file. Any extra
/// system environment variables are ignored and inaccessible.
class SarusEnv {
  new _({required this._declaredNames, required this._values});

  /// Loads and validates [fields] using the optional [filePath].
  ///
  /// OS environment (or [environment]) takes precedence over file values,
  /// then field defaults. Relative paths resolve against [baseDirectory].
  /// Pass null to skip file loading. Missing files are ignored.
  factory load(
    List<EnvField<Object>> fields, {
    String? filePath = '.env',
    Map<String, String>? environment,
    String? baseDirectory,
  }) {
    final envMap = environment ?? Platform.environment;
    final dotEnvMap = <String, String>{};
    if (filePath != null && filePath.isNotEmpty) {
      final root = baseDirectory ?? Directory.current.path;
      final file = File.fromUri(
        Directory(root).absolute.uri.resolveUri(Uri.file(filePath)),
      );
      if (file.existsSync()) {
        dotEnvMap.addAll(parseDotEnv(file.readAsStringSync()));
      }
    }

    final declaredNames = <String>{};
    final values = <String, Object>{};
    final errors = <String>[];

    for (final field in fields) {
      if (!declaredNames.add(field.name)) {
        errors.add('Duplicate env field "${field.name}".');
        continue;
      }

      final raw =
          _nonEmpty(envMap[field.name]) ?? _nonEmpty(dotEnvMap[field.name]);
      if (raw == null) {
        final fallback = field.defaultValue;
        if (fallback != null) {
          values[field.name] = fallback;
        } else if (field.isRequired) {
          errors.add('Missing required env "${field.name}".');
        }
        continue;
      }

      try {
        values[field.name] = field.parse(raw);
      } on FormatException catch (error) {
        errors.add(error.message);
      }
    }

    if (errors.isNotEmpty) {
      throw SarusEnvException(List.unmodifiable(errors));
    }

    return SarusEnv._(
      declaredNames: Set.unmodifiable(declaredNames),
      values: Map.unmodifiable(values),
    );
  }

  /// Creates a [SarusEnv] directly from an in-memory map (useful in tests).
  factory fromMap(List<EnvField<Object>> fields, Map<String, String> values) =>
      SarusEnv.load(fields, filePath: null, environment: values);

  static String? _nonEmpty(String? value) =>
      (value == null || value.isEmpty) ? null : value;

  final Set<String> _declaredNames;
  final Map<String, Object> _values;

  /// Returns `true` if [name] was declared and resolved to a non-null value.
  bool has(String name) =>
      _declaredNames.contains(name) && _values.containsKey(name);

  /// Returns the resolved value for [field].
  ///
  /// Throws a [StateError] if [field] was not declared in this [SarusEnv] or
  /// had no value and no default.
  T get<T extends Object>(EnvField<T> field) {
    final value = optional(field);
    if (value == null) {
      throw StateError('Env "${field.name}" is unset.');
    }
    return value;
  }

  /// Returns the resolved value for [field], or `null` if unset.
  ///
  /// Throws a [StateError] if [field] was not declared in this [SarusEnv].
  T? optional<T extends Object>(EnvField<T> field) {
    if (!_declaredNames.contains(field.name)) {
      throw StateError('Undeclared env "${field.name}".');
    }
    return _values[field.name] as T?;
  }

  @override
  String toString() => 'SarusEnv(fields: ${_declaredNames.length})';
}

/// Parses `.env` file [content] into a key-value map.
Map<String, String> parseDotEnv(String content) {
  final result = <String, String>{};

  for (final rawLine in content.split(RegExp(r'\r?\n'))) {
    var line = rawLine.trim();
    if (line.isEmpty || line.startsWith('#')) {
      continue;
    }

    if (line.startsWith('export ')) {
      line = line.substring(7).trimLeft();
    }

    final separatorIndex = line.indexOf('=');
    if (separatorIndex <= 0) {
      continue;
    }

    final key = line.substring(0, separatorIndex).trim();
    if (key.isEmpty) {
      continue;
    }

    final rawValue = line.substring(separatorIndex + 1).trim();
    result[key] = _parseDotEnvValue(rawValue);
  }

  return result;
}

String _parseDotEnvValue(String raw) {
  if (raw.length >= 2 && raw.startsWith('"') && raw.endsWith('"')) {
    return raw
        .substring(1, raw.length - 1)
        .replaceAll(r'\n', '\n')
        .replaceAll(r'\r', '\r')
        .replaceAll(r'\t', '\t')
        .replaceAll(r'\"', '"')
        .replaceAll(r'\\', r'\');
  }

  if (raw.length >= 2 && raw.startsWith("'") && raw.endsWith("'")) {
    return raw.substring(1, raw.length - 1);
  }

  final commentIndex = raw.indexOf(' #');
  if (commentIndex >= 0) {
    return raw.substring(0, commentIndex).trimRight();
  }

  return raw;
}
