import 'package:relic/relic.dart';

/// Groups handlers for a single endpoint path.
abstract class SarusEndpoint implements RouterInjectable {
  /// Creates an endpoint.
  const new();

  /// Endpoint path relative to its controller.
  String get path;

  /// Explicitly registered methods and handlers.
  Map<Method, Handler> get handlers;

  /// Middleware applied only to handlers declared by this endpoint.
  ///
  /// Relic composes middleware in declaration order.
  List<MiddlewareObject> get middlewares => const [];

  @override
  void injectIn(RelicRouter router) {
    var pipeline = const Pipeline();
    for (final middleware in middlewares) {
      pipeline = pipeline.addMiddleware(middleware.call);
    }
    handlers.forEach((method, handler) {
      router.add(method, path, pipeline.addHandler(handler));
    });
  }
}
