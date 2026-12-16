import 'package:sarus/sarus.dart';

import '../gen/env.g.dart';

/// Centralized configuration for the example application.
class AppConfig extends SarusConfig {
  AppConfig({AppEnv? env}) : env = env ?? AppEnv.load();

  /// Allowlisted environment variables loaded from `.env` and OS env.
  final AppEnv env;

  /// CORS policy applied to responses.
  CorsConfig get cors => CorsConfig(allowedOrigins: env.corsOrigins);

  /// Host address the server binds to.
  String get host => env.host;

  /// Port the server listens on.
  int get port => env.port;

  /// Whether the application is running in the `production` flavor.
  bool get isProduction => env.appEnv == 'production';
}
