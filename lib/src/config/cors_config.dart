import 'dart:io';

import 'package:sarus/src/config/sarus_config.dart';

/// Cross-Origin Resource Sharing (CORS) configuration.
class CorsConfig extends SarusConfig {
  /// Creates a [CorsConfig] with optional allowed origins, methods, and
  /// headers.
  const new({
    this.allowedOrigins = const ['*'],
    this.allowedMethods = const [
      'GET',
      'POST',
      'PUT',
      'PATCH',
      'DELETE',
      'OPTIONS',
    ],
    this.allowedHeaders = const ['Origin', 'Content-Type', 'Authorization'],
  });

  /// Origins permitted to access the server.
  final List<String> allowedOrigins;

  /// HTTP methods permitted for cross-origin requests.
  final List<String> allowedMethods;

  /// Request headers permitted for cross-origin requests.
  final List<String> allowedHeaders;

  /// Applies configured CORS headers to [response] when [allowedOrigins] is
  /// non-empty.
  void applyTo(HttpResponse response) {
    if (allowedOrigins.isEmpty) {
      return;
    }

    response.headers
      ..set('Access-Control-Allow-Origin', allowedOrigins.join(', '))
      ..set('Access-Control-Allow-Methods', allowedMethods.join(', '))
      ..set('Access-Control-Allow-Headers', allowedHeaders.join(', '));
  }
}
