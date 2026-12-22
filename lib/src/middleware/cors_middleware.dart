import 'package:relic/relic.dart';
import 'package:sarus/src/config/cors_config.dart';

/// Middleware that applies [CorsConfig] headers to outgoing responses and
/// optionally answers `OPTIONS` preflight requests with `204 No Content`.
class CorsMiddleware extends MiddlewareObject {
  /// Creates a [CorsMiddleware] backed by [config].
  const new(this.config, {this.handlePreflight = true});

  /// CORS policy applied to responses.
  final CorsConfig config;

  /// Whether `OPTIONS` requests short-circuit before the downstream handler.
  final bool handlePreflight;

  @override
  Handler call(Handler next) => (request) async {
    if (handlePreflight && request.method == Method.options) {
      return config.applyToResponse(request, Response.noContent());
    }
    final response = await next(request);
    return response is Response
        ? config.applyToResponse(request, response)
        : response;
  };
}
