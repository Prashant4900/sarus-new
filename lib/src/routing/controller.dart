import 'package:relic/relic.dart';
import 'package:sarus/src/routing/endpoint.dart';

/// Groups related routes into a feature controller.
abstract class SarusController implements RouterInjectable {
  /// Creates a controller.
  const new();

  /// Mount prefix.
  String get prefix => '';

  /// Middleware applied to matched routes under this URL prefix.
  ///
  /// Controllers sharing a URL prefix also share its middleware. Attach
  /// middleware to an endpoint for narrower scope.
  List<MiddlewareObject> get middlewares => const [];

  /// Optional standalone endpoints.
  List<SarusEndpoint> get endpoints => const [];

  /// Registers routes on a native Relic router.
  void routes(RelicRouter router) {}

  @override
  void injectIn(RelicRouter router) {
    final feature = router.group(prefix.isEmpty ? '/' : prefix);
    for (final middleware in middlewares) {
      feature.use('/', middleware.call);
    }
    routes(feature);
    endpoints.forEach(feature.inject);
  }
}
