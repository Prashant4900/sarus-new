import 'package:sarus/sarus.dart';

import '../core/auth.dart';
import '../core/mock_database.dart';

/// Current authenticated user endpoint, protected by [AuthMiddleware].
class SessionEndpoint extends SarusEndpoint {
  const new({required this.database});

  /// Demo database.
  final MockDatabase database;

  @override
  String get path => '/me';

  @override
  List<MiddlewareObject> get middlewares => [AuthMiddleware(database)];

  @override
  Map<Method, Handler> get handlers => {Method.get: _get};

  Future<Response> _get(Request request) async {
    return Response.json({'user': currentUser.get(request)});
  }
}
