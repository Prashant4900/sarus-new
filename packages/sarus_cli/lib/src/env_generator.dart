import 'dart:io';

import 'package:yaml/yaml.dart';

/// Result returned by [EnvGenerator.generateIfConfigured].
class EnvGenerationResult {
  /// Creates an [EnvGenerationResult].
  const new({
    required this.configured,
    this.changedFiles = const [],
    this.variableCount = 0,
  });

  /// Empty result when `pubspec.yaml` or `sarus.env` is not configured.
  static const skipped = EnvGenerationResult(configured: false);

  /// Whether `sarus.env` configuration was found and processed.
  final bool configured;

  /// Relative file paths that were created or updated.
  final List<String> changedFiles;

  /// Number of allowlisted environment variables in the schema.
  final int variableCount;
}

/// Generates `lib/gen/env.g.dart` and `.env.example` from `pubspec.yaml`'s
/// `sarus.env` configuration.
abstract final class EnvGenerator {
  /// Relative path of the generated Dart environment class.
  static const generatedDartPath = 'lib/gen/env.g.dart';

  /// Relative path of the generated example env file.
  static const exampleEnvPath = '.env.example';

  static const Map<String, String> _defaultFlavors = {
    'development': '.env',
    'staging': '.env.staging',
    'production': '.env.prod',
  };

  /// Reads `sarus.env` from `$directory/pubspec.yaml` and generates files if
  /// configured.
  static Future<EnvGenerationResult> generateIfConfigured(
    String directory,
  ) async {
    final pubspecFile = File('$directory/pubspec.yaml');
    if (!pubspecFile.existsSync()) {
      return EnvGenerationResult.skipped;
    }

    final parsed = loadYaml(pubspecFile.readAsStringSync());
    if (parsed is! YamlMap) {
      return EnvGenerationResult.skipped;
    }

    final sarusSection = parsed['sarus'];
    if (sarusSection is! YamlMap) {
      return EnvGenerationResult.skipped;
    }

    final envSection = sarusSection['env'];
    if (envSection == null) {
      return EnvGenerationResult.skipped;
    }
    if (envSection is! YamlMap) {
      throw const FormatException('Expected "sarus.env" to be a YAML map.');
    }

    final spec = _EnvSpec.fromYaml(envSection);
    final changedFiles = <String>[];

    final dartContent = _renderDartFile(spec);
    if (await _writeIfChanged('$directory/$generatedDartPath', dartContent)) {
      changedFiles.add(generatedDartPath);
    }

    final exampleContent = _renderExampleEnv(spec);
    if (await _writeIfChanged('$directory/$exampleEnvPath', exampleContent)) {
      changedFiles.add(exampleEnvPath);
    }

    return EnvGenerationResult(
      configured: true,
      changedFiles: List.unmodifiable(changedFiles),
      variableCount: spec.variables.length,
    );
  }

  static Future<bool> _writeIfChanged(String path, String content) async {
    final file = File(path);
    if (file.existsSync() && file.readAsStringSync() == content) {
      return false;
    }
    await file.parent.create(recursive: true);
    await file.writeAsString(content);
    return true;
  }

  static String _renderDartFile(_EnvSpec spec) {
    final buffer = StringBuffer()
      ..writeln('// GENERATED CODE - DO NOT MODIFY BY HAND.')
      ..writeln('// Source: pubspec.yaml (sarus.env)')
      ..writeln()
      ..writeln("import 'package:sarus/sarus.dart';")
      ..writeln()
      ..writeln(
        '/// Generated allowlisted environment configuration from '
        '`pubspec.yaml`.',
      )
      ..writeln('class AppEnv {')
      ..writeln('  AppEnv._(this._env);')
      ..writeln()
      ..writeln('  /// Loads and validates declared variables for [flavor].')
      ..writeln('  factory AppEnv.load({')
      ..writeln('    String? flavor,')
      ..writeln('    Map<String, String>? environment,')
      ..writeln('    String? baseDirectory,')
      ..writeln('  }) {')
      ..writeln('    return AppEnv._(')
      ..writeln('      SarusEnv.load(')
      ..writeln('        schema,')
      ..writeln('        flavor: flavor,')
      ..writeln('        defaultFlavor: defaultFlavor,')
      ..writeln('        flavors: flavors,')
      ..writeln('        environment: environment,')
      ..writeln('        baseDirectory: baseDirectory,')
      ..writeln('      ),')
      ..writeln('    );')
      ..writeln('  }')
      ..writeln()
      ..writeln('  /// Creates an [AppEnv] from an in-memory map for tests.')
      ..write('  factory AppEnv.fromMap(')
      ..writeln("Map<String, String> values, {String flavor = 'test'}) {")
      ..write('    return AppEnv._(')
      ..writeln('SarusEnv.fromMap(schema, values, flavor: flavor));')
      ..writeln('  }')
      ..writeln()
      ..writeln('  /// Default flavor used when `APP_ENV` is unset.')
      ..writeln(
        '  static const String defaultFlavor = '
        '${_dartString(spec.defaultFlavor)};',
      )
      ..writeln()
      ..writeln('  /// Optional flavor `.env` file mapping.')
      ..writeln('  static const Map<String, String> flavors = {');

    for (final entry in spec.flavors.entries) {
      buffer.writeln(
        '    ${_dartString(entry.key)}: ${_dartString(entry.value)},',
      );
    }

    buffer
      ..writeln('  };')
      ..writeln();

    for (final variable in spec.variables) {
      final fieldName = '_${variable.dartName}Field';
      buffer.writeln(
        '  static const $fieldName = ${variable.toFieldExpression()};',
      );
    }

    if (spec.variables.isNotEmpty) {
      buffer.writeln();
    }

    buffer
      ..writeln('  /// Allowlisted environment variable schema.')
      ..writeln('  static const List<EnvField<Object>> schema = [');
    for (final variable in spec.variables) {
      buffer.writeln('    _${variable.dartName}Field,');
    }
    buffer
      ..writeln('  ];')
      ..writeln()
      ..writeln('  final SarusEnv _env;')
      ..writeln()
      ..writeln('  /// Active environment flavor name.')
      ..writeln('  String get flavor => _env.flavor;');

    for (final variable in spec.variables) {
      final fieldName = '_${variable.dartName}Field';
      final isNonNullable = variable.isRequired || variable.hasDefault;
      final returnType = isNonNullable
          ? variable.dartType
          : '${variable.dartType}?';
      final accessor = isNonNullable ? 'get' : 'optional';
      final getterLine =
          '  $returnType get ${variable.dartName} => '
          '_env.$accessor($fieldName);';
      buffer
        ..writeln()
        ..writeln('  /// Resolved value of `${variable.name}`.')
        ..writeln(getterLine);
    }

    buffer.writeln('}');
    return buffer.toString();
  }

  static String _renderExampleEnv(_EnvSpec spec) {
    final buffer = StringBuffer();
    for (final variable in spec.variables) {
      if (variable.isSecret || !variable.hasDefault) {
        buffer.writeln('${variable.name}=');
      } else {
        buffer.writeln('${variable.name}=${variable.formatExampleValue()}');
      }
    }
    return buffer.toString();
  }
}

class _EnvSpec {
  const new({
    required this.defaultFlavor,
    required this.flavors,
    required this.variables,
  });

  factory fromYaml(YamlMap yaml) {
    final rawDefault = yaml['default'];
    final defaultFlavor = rawDefault == null ? 'development' : '$rawDefault';

    final flavors = <String, String>{};
    final rawFlavors = yaml['flavors'];
    if (rawFlavors == null) {
      flavors.addAll(EnvGenerator._defaultFlavors);
    } else if (rawFlavors is YamlMap) {
      for (final entry in rawFlavors.entries) {
        flavors['${entry.key}'] = '${entry.value}';
      }
    } else {
      throw const FormatException(
        'Expected "sarus.env.flavors" to be a YAML map.',
      );
    }

    final variables = <_EnvVariableSpec>[];
    final seenDartNames = <String>{};
    final rawVars = yaml['variables'];
    if (rawVars != null) {
      if (rawVars is! YamlMap) {
        throw const FormatException(
          'Expected "sarus.env.variables" to be a YAML map.',
        );
      }
      for (final entry in rawVars.entries) {
        final variable = _EnvVariableSpec.fromYaml('${entry.key}', entry.value);
        if (!seenDartNames.add(variable.dartName)) {
          throw FormatException(
            'Duplicate Dart identifier "${variable.dartName}" for env '
            '"${variable.name}".',
          );
        }
        variables.add(variable);
      }
    }

    return _EnvSpec(
      defaultFlavor: defaultFlavor,
      flavors: flavors,
      variables: variables,
    );
  }

  final String defaultFlavor;
  final Map<String, String> flavors;
  final List<_EnvVariableSpec> variables;
}

class _EnvVariableSpec {
  const new({
    required this.name,
    required this.dartName,
    required this.type,
    required this.defaultValue,
    required this.hasDefault,
    required this.isRequired,
    required this.isSecret,
    required this.separator,
  });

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
    final hasDefault = map != null && map.containsKey('default');
    final rawDefault = hasDefault ? map['default'] : null;

    if (!const {'string', 'int', 'bool', 'list'}.contains(type)) {
      throw FormatException(
        'Unsupported env type "$type" for "$name". '
        'Expected string, int, bool, or list.',
      );
    }

    final Object? normalizedDefault;
    if (!hasDefault || rawDefault == null) {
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

    return _EnvVariableSpec(
      name: name,
      dartName: toCamelCase(name),
      type: type,
      defaultValue: normalizedDefault,
      hasDefault: normalizedDefault != null,
      isRequired: isRequired,
      isSecret: isSecret,
      separator: separator,
    );
  }

  final String name;
  final String dartName;
  final String type;
  final Object? defaultValue;
  final bool hasDefault;
  final bool isRequired;
  final bool isSecret;
  final String separator;

  String get dartType => switch (type) {
    'int' => 'int',
    'bool' => 'bool',
    'list' => 'List<String>',
    _ => 'String',
  };

  String toFieldExpression() {
    final ctor = switch (type) {
      'int' => 'EnvInt',
      'bool' => 'EnvBool',
      'list' => 'EnvList',
      _ => 'EnvString',
    };

    final args = <String>[_dartString(name)];
    if (type == 'list' && separator != ',') {
      args.add('separator: ${_dartString(separator)}');
    }
    if (hasDefault) {
      args.add('defaultValue: ${_formatDartDefault()}');
    }
    if (isRequired) {
      args.add('isRequired: true');
    }
    if (isSecret) {
      args.add('isSecret: true');
    }
    return '$ctor(${args.join(', ')})';
  }

  String _formatDartDefault() {
    return switch (type) {
      'int' || 'bool' => '$defaultValue',
      'list' =>
        '[${(defaultValue! as List<String>).map(_dartString).join(', ')}]',
      _ => _dartString('${defaultValue!}'),
    };
  }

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

/// Converts an `UPPER_SNAKE_CASE` environment variable name to `camelCase`.
String toCamelCase(String name) {
  final parts = name
      .split(RegExp('[^A-Za-z0-9]+'))
      .where((part) => part.isNotEmpty)
      .toList();
  if (parts.isEmpty) {
    return 'value';
  }

  final buffer = StringBuffer(parts.first.toLowerCase());
  for (final part in parts.skip(1)) {
    final lower = part.toLowerCase();
    buffer
      ..write(lower[0].toUpperCase())
      ..write(lower.substring(1));
  }
  return buffer.toString();
}

String _dartString(String value) {
  final escaped = value
      .replaceAll(r'\', r'\\')
      .replaceAll("'", r"\'")
      .replaceAll(r'$', r'\$')
      .replaceAll('\n', r'\n')
      .replaceAll('\r', r'\r')
      .replaceAll('\t', r'\t');
  return "'$escaped'";
}
