// GENERATED CODE - DO NOT MODIFY BY HAND.
// Source: pubspec.yaml (sarus.env)

import 'package:sarus/sarus.dart';

/// Generated allowlisted environment configuration from `pubspec.yaml`.
class AppEnv {
  AppEnv._(this._env);

  /// Loads and validates declared variables for [flavor].
  factory AppEnv.load({
    String? flavor,
    Map<String, String>? environment,
    String? baseDirectory,
  }) {
    return AppEnv._(
      SarusEnv.load(
        schema,
        flavor: flavor,
        defaultFlavor: defaultFlavor,
        flavors: flavors,
        environment: environment,
        baseDirectory: baseDirectory,
      ),
    );
  }

  /// Creates an [AppEnv] from an in-memory map for tests.
  factory AppEnv.fromMap(Map<String, String> values, {String flavor = 'test'}) {
    return AppEnv._(SarusEnv.fromMap(schema, values, flavor: flavor));
  }

  /// Default flavor used when `APP_ENV` is unset.
  static const String defaultFlavor = 'development';

  /// Optional flavor `.env` file mapping.
  static const Map<String, String> flavors = {
    'development': '.env',
    'staging': '.env.staging',
    'production': '.env.prod',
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
  String get flavor => _env.flavor;

  /// Resolved value of `APP_ENV`.
  String get appEnv => _env.get(_appEnvField);

  /// Resolved value of `HOST`.
  String get host => _env.get(_hostField);

  /// Resolved value of `PORT`.
  int get port => _env.get(_portField);

  /// Resolved value of `CORS_ORIGINS`.
  List<String> get corsOrigins => _env.get(_corsOriginsField);
}
