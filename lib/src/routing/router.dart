import 'package:relic/relic.dart';
import 'package:sarus/src/http/middleware.dart';
import 'package:sarus/src/routing/controller.dart';

/// An optional feature group that registers routes on a native Relic router.
class SarusRouter implements RouterInjectable {
  /// Creates a feature group.
  const new({this._prefix = '', this.middlewares = const []});

  /// Mount prefix.
  String get prefix => _prefix;
  final String _prefix;

  /// Middleware scoped to the feature.
  final List<SarusMiddleware> middlewares;

  /// Nested feature groups.
  List<SarusRouter> get routers => const [];

  /// Controllers within this feature.
  List<SarusController> get controllers => const [];

  /// Registers feature routes.
  void routes(RelicRouter router) {}

  @override
  void injectIn(RelicRouter router) {
    final feature = RelicRouter();
    routes(feature);
    routers.forEach(feature.inject);
    controllers.forEach(feature.inject);
    for (final middleware in middlewares.reversed) {
      feature.use('/', middleware.call);
    }
    router.attach(prefix.isEmpty ? '/' : prefix, feature);
  }
}
