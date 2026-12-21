import 'package:relic/relic.dart';
import 'package:sarus/src/http/middleware.dart';
import 'package:sarus/src/routing/endpoint.dart';

/// Groups related routes into a feature controller.
abstract class SarusController implements RouterInjectable {
  /// Creates a controller.
  const new();

  /// Mount prefix.
  String get prefix => '';

  /// Middleware scoped to this controller.
  List<SarusMiddleware> get middlewares => const [];

  /// Optional standalone endpoints.
  List<SarusEndpoint> get endpoints => const [];

  /// Registers routes on a native Relic router.
  void routes(RelicRouter router) {}

  @override
  void injectIn(RelicRouter router) {
    final feature = RelicRouter();
    routes(feature);
    endpoints.forEach(feature.inject);
    for (final middleware in middlewares.reversed) {
      feature.use('/', middleware.call);
    }
    router.attach(prefix.isEmpty ? '/' : prefix, feature);
  }
}
