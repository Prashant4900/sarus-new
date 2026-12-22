import 'package:sarus/sarus.dart';

import '../auth/middleware.dart';
import '../data/mock_database.dart';
import 'endpoint.dart';

/// User collection routes and profile endpoint registration.
class UsersController extends SarusController {
  const new(this.database);

  /// Demo database.
  final MockDatabase database;

  @override
  List<SarusEndpoint> get endpoints => [UserEndpoint(database: database)];

  @override
  void routes(RelicRouter router) {
    router.get('/', (_) => Response.json({'users': database.users}));
    router.get('/me', (request) {
      final user = currentUser.get(request);
      return Response.json({'user': user});
    });
  }

  @override
  List<MiddlewareObject> get middlewares => [AuthMiddleware(database)];
}
