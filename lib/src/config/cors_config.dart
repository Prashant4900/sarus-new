import 'package:meta/meta.dart';
import 'package:relic/relic.dart';

/// Cross-Origin Resource Sharing (CORS) configuration.
@immutable
class CorsConfig {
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

  /// Returns [response] updated with the CORS headers applicable to [request].
  ///
  /// Relic handles header serialization and case-insensitive Vary fields.
  Response applyToResponse(Request request, Response response) {
    if (allowedOrigins.isEmpty) {
      return response;
    }

    final requestOrigin = request.headers['origin']?.firstOrNull;
    final hasWildcard = allowedOrigins.contains('*');
    final includeVary = !hasWildcard || allowCredentials;

    String? allowOrigin;
    if (hasWildcard) {
      allowOrigin = allowCredentials ? requestOrigin : '*';
    } else if (requestOrigin != null) {
      if (allowedOrigins.contains(requestOrigin)) {
        allowOrigin = requestOrigin;
      }
    } else if (allowedOrigins.length == 1) {
      allowOrigin = allowedOrigins.first;
    }

    AccessControlAllowOriginHeader? origin;
    if (allowOrigin != null) {
      try {
        origin = AccessControlAllowOriginHeader.parse(allowOrigin);
      } on FormatException {
        // A malformed origin must never be echoed into the response.
      }
    }

    if (origin == null && !includeVary) {
      return response;
    }

    return response.copyWith(
      headers: response.headers.transform((headers) {
        if (includeVary) {
          final existing = response.headers.tryGet(Headers.vary);
          if (existing?.isWildcard != true) {
            headers.vary = VaryHeader.headers(
              fields: {...?existing?.fields, 'origin'},
            );
          }
        }
        if (origin == null) return;
        headers.accessControlAllowOrigin = origin;
        if (allowedMethods.isNotEmpty) {
          headers.accessControlAllowMethods =
              AccessControlAllowMethodsHeader.parse(allowedMethods);
        }
        if (allowedHeaders.isNotEmpty) {
          headers.accessControlAllowHeaders =
              AccessControlAllowHeadersHeader.parse(allowedHeaders);
        }
        if (allowCredentials) headers.accessControlAllowCredentials = true;
        if (exposedHeaders.isNotEmpty) {
          headers.accessControlExposeHeaders =
              AccessControlExposeHeadersHeader.parse(exposedHeaders);
        }
        if (request.method == Method.options && maxAge != null) {
          headers.accessControlMaxAge = maxAge!.inSeconds;
        }
      }),
    );
  }
}
