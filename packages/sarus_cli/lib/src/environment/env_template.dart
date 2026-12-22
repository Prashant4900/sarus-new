import 'dart:convert';

import 'package:sarus_cli/src/environment/env_generation_result.dart';
import 'package:sarus_cli/src/environment/env_spec.dart';
import 'package:sarus_cli/src/templates/dart_literal.dart';

/// Creates Docker environment values from the validated schema.
(int, List<DockerEnvVariable>) buildDockerEnv(EnvSpec spec) {
  var defaultPort = 8080;
  final values = {'APP_ENV': 'production', 'HOST': '0.0.0.0', 'PORT': '8080'};

  for (final variable in spec.variables) {
    final defaultValue = variable.isSecret || !variable.hasDefault
        ? null
        : variable.formatExampleValue();
    if (variable.name == 'PORT' &&
        !variable.isSecret &&
        variable.defaultValue is int) {
      defaultPort = variable.defaultValue! as int;
    }
    values[variable.name] = switch (variable.name) {
      'APP_ENV' => 'production',
      'HOST' => defaultValue ?? '0.0.0.0',
      'PORT' => '$defaultPort',
      _ => defaultValue ?? '',
    };
  }

  return (
    defaultPort,
    [
      for (final entry in values.entries)
        DockerEnvVariable(name: entry.key, value: entry.value),
    ],
  );
}

/// Renders the generated typed environment class.
String renderEnvDart(EnvSpec spec, {required String sourceLabel}) {
  final buffer = StringBuffer('''
// GENERATED CODE - DO NOT MODIFY BY HAND.
// Source: $sourceLabel

import 'dart:io';

import 'package:sarus/sarus.dart';

/// Generated allowlisted environment configuration from `$sourceLabel`.
class AppEnv {
  AppEnv._(this._env, this.flavor);

  /// Loads and validates declared variables for [flavor].
  factory AppEnv.load({
    String? flavor,
    Map<String, String>? environment,
    String? baseDirectory,
  }) {
    final values = environment ?? Platform.environment;
    const production = bool.fromEnvironment('SARUS_PRODUCTION');
    final appEnv = values['APP_ENV'];
    final selectedFlavor =
        flavor ??
        (appEnv == null || appEnv.isEmpty
            ? (production ? 'production' : defaultFlavor)
            : appEnv);
    return AppEnv._(
      SarusEnv.load(
        schema,
        filePath: production
            ? null
            : (flavors.isEmpty ? '.env' : flavors[selectedFlavor]),
        environment: production && (appEnv == null || appEnv.isEmpty)
            ? {...values, 'APP_ENV': selectedFlavor}
            : values,
        baseDirectory: baseDirectory,
      ),
      selectedFlavor,
    );
  }

  /// Creates an [AppEnv] from an in-memory map for tests.
  factory AppEnv.fromMap(Map<String, String> values, {String flavor = 'test'}) {
    return AppEnv._(SarusEnv.fromMap(schema, values), flavor);
  }

  /// Default flavor used when `APP_ENV` is unset.
  static const String defaultFlavor = ${dartLiteral(spec.defaultFlavor)};

  /// Optional flavor `.env` file mapping.
''');

  if (spec.flavors.isEmpty) {
    buffer
      ..writeln('  static const Map<String, String> flavors = {};')
      ..writeln();
  } else {
    buffer.writeln('  static const Map<String, String> flavors = {');
    for (final entry in spec.flavors.entries) {
      buffer.writeln(
        '    ${dartLiteral(entry.key)}: ${dartLiteral(entry.value)},',
      );
    }
    buffer
      ..writeln('  };')
      ..writeln();
  }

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
    ..writeln('  final String flavor;');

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

/// Renders the example dotenv file.
String renderExampleEnv(EnvSpec spec) {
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

/// Renders the staged production YAML configuration.
String renderProductionConfigYaml(EnvSpec spec) {
  final buffer = StringBuffer()
    ..writeln('env:')
    ..writeln('  default: ${spec.defaultFlavor}');

  if (spec.variables.isNotEmpty) {
    buffer
      ..writeln()
      ..writeln('  variables:');
    for (final variable in spec.variables) {
      buffer
        ..writeln('    ${variable.name}:')
        ..writeln('      type: ${variable.type}');
      if (variable.type == 'list' && variable.separator != ',') {
        buffer.writeln('      separator: ${jsonEncode(variable.separator)}');
      }
      if (variable.hasDefault) {
        buffer.writeln('      default: ${jsonEncode(variable.defaultValue)}');
      }
      if (variable.isRequired) {
        buffer.writeln('      required: true');
      }
      if (variable.isSecret) {
        buffer.writeln('      secret: true');
      }
    }
  }

  return buffer.toString();
}

extension on EnvVariableSpec {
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

    final args = <String>[dartLiteral(name)];
    if (type == 'list' && separator != ',') {
      args.add('separator: ${dartLiteral(separator)}');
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
        '[${(defaultValue! as List<String>).map(dartLiteral).join(', ')}]',
      _ => dartLiteral('${defaultValue!}'),
    };
  }
}
