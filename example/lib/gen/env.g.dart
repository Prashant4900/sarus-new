// GENERATED CODE - DO NOT MODIFY BY HAND.
// Source: sarus.yaml (env)

import 'dart:io';

import 'package:sarus/sarus.dart';

/// Generated allowlisted environment configuration from `sarus.yaml (env)`.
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
  static const String defaultFlavor = 'development';

  /// Optional flavor `.env` file mapping.
  static const Map<String, String> flavors = {
    'development': '.env.dev',
    'staging': '.env.staging123',
    'production': '.env.prod123',
  };

  static const _appEnvField = EnvString('APP_ENV', defaultValue: 'development');
  static const _hostField = EnvString('HOST', defaultValue: '0.0.0.0');
  static const _portField = EnvInt('PORT', defaultValue: 8080);
  static const _corsOriginsField = EnvList('CORS_ORIGINS', defaultValue: ['*']);

  /// Allowlisted environment variable schema.
  static const List<EnvField<Object>> schema = [
    _appEnvField,
    _hostField,
    _portField,
    _corsOriginsField,
  ];

  final SarusEnv _env;

  /// Active environment flavor name.
  final String flavor;

  /// Resolved value of `APP_ENV`.
  String get appEnv => _env.get(_appEnvField);

  /// Resolved value of `HOST`.
  String get host => _env.get(_hostField);

  /// Resolved value of `PORT`.
  int get port => _env.get(_portField);

  /// Resolved value of `CORS_ORIGINS`.
  List<String> get corsOrigins => _env.get(_corsOriginsField);
}
