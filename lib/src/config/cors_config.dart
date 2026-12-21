import 'dart:io';

import 'package:meta/meta.dart';
import 'package:relic/relic.dart';
import 'package:sarus/src/config/sarus_config.dart';

/// Cross-Origin Resource Sharing (CORS) configuration.
@immutable
class CorsConfig extends SarusConfig {
  /// Creates a [CorsConfig] with optional allowed origins, methods, headers,
  /// credentials support, exposed headers, and preflight cache [maxAge].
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
    this.exposedHeaders = const [],
    this.allowCredentials = false,
    this.maxAge,
  });

  /// Origins permitted to access the server (`['*']` allows any origin).
  final List<String> allowedOrigins;

  /// HTTP methods permitted for cross-origin requests.
  final List<String> allowedMethods;

  /// Request headers permitted for cross-origin requests.
  final List<String> allowedHeaders;

  /// Response headers exposed to browser JavaScript clients.
  final List<String> exposedHeaders;

  /// Whether cookies/authorization credentials are allowed cross-origin.
  final bool allowCredentials;

  /// Optional preflight cache duration emitted in `Access-Control-Max-Age`.
  final Duration? maxAge;

  /// Computes CORS headers for [request] following RFC/Fetch CORS rules.
  ///
  /// Never emits an invalid comma-separated `Access-Control-Allow-Origin` list:
  /// echoes the single matched request `Origin` (plus `Vary: Origin`), uses `*`
  /// for wildcard origins without credentials, or echoes a single configured
  /// origin when no `Origin` header is present on the request.
  Map<String, String> headersFor(Request request, {bool? isPreflight}) {
    if (allowedOrigins.isEmpty) {
      return const {};
    }

    final requestOrigin = request.headers['origin']?.firstOrNull;
    final preflight = isPreflight ?? request.method == Method.options;
    final hasWildcard = allowedOrigins.contains('*');

    String? allowOrigin;
    var includeVary = false;

    if (hasWildcard) {
      if (allowCredentials && requestOrigin != null) {
        allowOrigin = requestOrigin;
        includeVary = true;
      } else {
        allowOrigin = '*';
      }
    } else if (requestOrigin != null) {
      includeVary = true;
      if (allowedOrigins.contains(requestOrigin)) {
        allowOrigin = requestOrigin;
      }
    } else {
      includeVary = true;
      if (allowedOrigins.length == 1) {
        allowOrigin = allowedOrigins.first;
      }
    }

    final headers = <String, String>{};
    if (allowOrigin != null) {
      headers['Access-Control-Allow-Origin'] = allowOrigin;
      headers['Access-Control-Allow-Methods'] = allowedMethods.join(', ');
      headers['Access-Control-Allow-Headers'] = allowedHeaders.join(', ');
      if (allowCredentials) {
        headers['Access-Control-Allow-Credentials'] = 'true';
      }
      if (exposedHeaders.isNotEmpty) {
        headers['Access-Control-Expose-Headers'] = exposedHeaders.join(', ');
      }
      if (preflight && maxAge != null) {
        headers['Access-Control-Max-Age'] = '${maxAge!.inSeconds}';
      }
    }
    if (includeVary) {
      headers['Vary'] = 'Origin';
    }
    return headers;
  }

  /// Returns [response] updated with the CORS headers applicable to [request].
  Response applyToResponse(Request request, Response response) {
    final corsHeaders = headersFor(request);
    if (corsHeaders.isEmpty) {
      return response;
    }

    final updates = Map<String, String>.from(corsHeaders);
    if (updates.containsKey('Vary')) {
      final existingVary = response.headers[HttpHeaders.varyHeader];
      if (existingVary != null && existingVary.isNotEmpty) {
        final merged = {
          for (final item in existingVary)
            for (final token in item.split(','))
              if (token.trim().isNotEmpty) token.trim(),
          'Origin',
        };
        updates[HttpHeaders.varyHeader] = merged.join(', ');
      }
    }

    return response.copyWith(
      headers: response.headers.transform((headers) {
        updates.forEach((name, value) => headers[name] = [value]);
      }),
    );
  }
}
