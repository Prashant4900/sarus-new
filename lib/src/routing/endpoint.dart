import 'package:relic/relic.dart';
import 'package:sarus/src/http/middleware.dart';

/// Groups handlers for a single endpoint path.
abstract class SarusEndpoint implements RouterInjectable {
  /// Creates an endpoint.
  const new();

  /// Endpoint path relative to its controller.
  String get path;

  /// Explicitly registered methods and handlers.
  Map<Method, Handler> get handlers;

  /// Middleware scoped to the endpoint.
  List<SarusMiddleware> get middlewares => const [];

  @override
  void injectIn(RelicRouter router) {
    final endpoint = RelicRouter();
    handlers.forEach((method, handler) => endpoint.add(method, '/', handler));
    for (final middleware in middlewares.reversed) {
      endpoint.use('/', middleware.call);
    }
    router.attach(path, endpoint);
  }
}
