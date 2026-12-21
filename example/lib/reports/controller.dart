import 'package:sarus/sarus.dart';

import '../core/auth.dart';
import '../core/mock_database.dart';
import 'endpoint.dart';

/// Sales report route and per-period endpoint.
class ReportsController extends SarusController {
  const new(this.database);

  /// Demo database.
  final MockDatabase database;

  @override
  List<SarusEndpoint> get endpoints => [SalesEndpoint(database: database)];

  @override
  List<MiddlewareObject> get middlewares => [
    AuthMiddleware(database, adminOnly: true),
  ];

  @override
  void routes(RelicRouter router) {
    router.get('/', (_) => Response.json({'orders': database.orders.length}));
  }
}
