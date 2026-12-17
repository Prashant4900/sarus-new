import 'package:sarus/src/http/middleware.dart';
import 'package:sarus/src/routing/endpoint.dart';
import 'package:sarus/src/routing/router.dart';

/// Base class for feature controllers grouping related routes and endpoints.
abstract class SarusController {
  /// Creates a [SarusController].
  const new();

  /// Optional path prefix prepended to all routes and [endpoints] in this
  /// controller.
  String get prefix => '';

  /// Middlewares applied to every route and endpoint in this controller.
  List<SarusMiddleware> get middlewares => const [];

  /// Optional standalone [SarusEndpoint] instances mounted under [prefix].
  List<SarusEndpoint> get endpoints => const [];

  /// Registers controller routes directly on [router].
  void routes(SarusRouter router) {}
}
