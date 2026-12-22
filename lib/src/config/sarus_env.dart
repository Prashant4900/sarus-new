import 'dart:io';

import 'package:sarus/src/config/dotenv.dart';
import 'package:sarus/src/config/env_field.dart';
import 'package:sarus/src/exceptions/sarus_env_exception.dart';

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
