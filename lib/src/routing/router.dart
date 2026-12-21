import 'package:relic/relic.dart';
import 'package:sarus/src/routing/controller.dart';

/// An optional feature group that registers routes on a native Relic router.
class SarusRouter implements RouterInjectable {
  /// Creates a feature group.
  const new({this._prefix = '', this.middlewares = const []});

  /// Mount prefix.
  String get prefix => _prefix;
  final String _prefix;

  /// Middleware applied to matched routes under the feature's URL prefix.
  ///
  /// Middleware follows declaration order. Groups sharing a URL prefix also
  /// share its middleware, following Relic's native routing semantics.
  final List<MiddlewareObject> middlewares;

  /// Nested feature groups.
  List<SarusRouter> get routers => const [];

  /// Controllers within this feature.
  List<SarusController> get controllers => const [];

  /// Registers feature routes.
  void routes(RelicRouter router) {}

  @override
  void injectIn(RelicRouter router) {
    final feature = router.group(prefix.isEmpty ? '/' : prefix);
    for (final middleware in middlewares) {
      feature.use('/', middleware.call);
    }
    routes(feature);
    routers.forEach(feature.inject);
    controllers.forEach(feature.inject);
  }
}
