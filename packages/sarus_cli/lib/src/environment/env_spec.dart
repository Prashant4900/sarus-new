import 'package:sarus_cli/src/project/naming.dart';
import 'package:yaml/yaml.dart';

/// Validated environment schema read from project configuration.
final class EnvSpec {
  /// Creates an environment schema.
  const new({
    required this.defaultFlavor,
    required this.flavors,
    required this.variables,
  });

  /// Parses an environment schema from YAML.
  factory fromYaml(YamlMap yaml) {
    final rawDefault = yaml['default'];
    final defaultFlavor = rawDefault == null ? 'development' : '$rawDefault';

    final flavors = <String, String>{};
    final rawFlavors = yaml['flavors'];
    if (rawFlavors is YamlMap) {
      for (final entry in rawFlavors.entries) {
        flavors['${entry.key}'] = '${entry.value}';
      }
    } else if (rawFlavors != null) {
      throw const FormatException('Expected "env.flavors" to be a YAML map.');
    }

    final variables = <EnvVariableSpec>[];
    final seenDartNames = <String>{};
    final rawVars = yaml['variables'];
    if (rawVars != null) {
      if (rawVars is! YamlMap) {
        throw const FormatException(
          'Expected "env.variables" to be a YAML map.',
        );
      }
      for (final entry in rawVars.entries) {
        final variable = EnvVariableSpec.fromYaml('${entry.key}', entry.value);
        if (!seenDartNames.add(variable.dartName)) {
          throw FormatException(
            'Duplicate Dart identifier "${variable.dartName}" for env '
            '"${variable.name}".',
          );
        }
        variables.add(variable);
      }
    }

    return EnvSpec(
      defaultFlavor: defaultFlavor,
      flavors: flavors,
      variables: variables,
    );
  }

  /// Default flavor when no override is supplied.
  final String defaultFlavor;

  /// Configured flavor filenames.
  final Map<String, String> flavors;

  /// Validated variable definitions.
  final List<EnvVariableSpec> variables;

  /// Returns the production schema without local env file mappings.
  EnvSpec toProduction() {
    final updatedVars = variables
        .map(
          (variable) => variable.name == 'APP_ENV'
              ? EnvVariableSpec(
                  name: variable.name,
                  dartName: variable.dartName,
                  type: variable.type,
                  defaultValue: 'production',
                  isRequired: variable.isRequired,
                  isSecret: variable.isSecret,
                  separator: variable.separator,
                )
              : variable,
        )
        .toList();
    return EnvSpec(
      defaultFlavor: 'production',
      flavors: const {},
      variables: updatedVars,
    );
  }
}

/// Validated definition of one typed environment variable.
final class EnvVariableSpec {
  /// Creates a normalized variable definition.
  const new({
    required this.name,
    required this.dartName,
    required this.type,
    required this.defaultValue,
    required this.isRequired,
    required this.isSecret,
    required this.separator,
  });

  /// Parses and validates a single YAML variable definition.
  factory fromYaml(String name, Object? raw) {
    if (raw != null && raw is! YamlMap) {
      throw FormatException(
        'Expected config for env "$name" to be a YAML map.',
      );
    }

    final map = raw as YamlMap?;
    final type = '${map?['type'] ?? 'string'}';
    final isRequired = _parseBoolFlag(map?['required'], name, 'required');
    final isSecret = _parseBoolFlag(map?['secret'], name, 'secret');
    final separator = '${map?['separator'] ?? ','}';
    final rawDefault = map?['default'];

    if (!const {'string', 'int', 'bool', 'list'}.contains(type)) {
      throw FormatException(
        'Unsupported env type "$type" for "$name". '
        'Expected string, int, bool, or list.',
      );
    }

    final Object? normalizedDefault;
    if (rawDefault == null) {
      normalizedDefault = null;
    } else {
      normalizedDefault = switch (type) {
        'string' => '$rawDefault',
        'int' =>
          rawDefault is int
              ? rawDefault
              : int.tryParse('$rawDefault') ??
                    (throw FormatException(
                      'Invalid int default for "$name": "$rawDefault".',
                    )),
        'bool' =>
          rawDefault is bool
              ? rawDefault
              : throw FormatException(
                  'Invalid bool default for "$name": "$rawDefault".',
                ),
        'list' =>
          rawDefault is YamlList
              ? rawDefault.map((item) => '$item').toList()
              : '$rawDefault'
                    .split(separator)
                    .map((item) => item.trim())
                    .where((item) => item.isNotEmpty)
                    .toList(),
        _ => null,
      };
    }

    return EnvVariableSpec(
      name: name,
      dartName: toCamelCase(name),
      type: type,
      defaultValue: normalizedDefault,
      isRequired: isRequired,
      isSecret: isSecret,
      separator: separator,
    );
  }

  /// Environment variable name.
  final String name;

  /// Generated Dart identifier.
  final String dartName;

  /// Configured variable type.
  final String type;

  /// Normalized fallback value.
  final Object? defaultValue;

  /// Whether the variable has a normalized fallback value.
  bool get hasDefault => defaultValue != null;

  /// Whether a value is required.
  final bool isRequired;

  /// Whether the variable contains secrets.
  final bool isSecret;

  /// List delimiter for dotenv values.
  final String separator;

  /// Formats the normalized value for a dotenv file or Docker environment.
  String formatExampleValue() {
    return switch (type) {
      'list' => (defaultValue! as List<String>).join(separator),
      _ => '$defaultValue',
    };
  }
}

bool _parseBoolFlag(Object? value, String name, String field) {
  if (value == null) {
    return false;
  }
  if (value is bool) {
    return value;
  }
  throw FormatException('Expected "$field" for env "$name" to be a boolean.');
}
