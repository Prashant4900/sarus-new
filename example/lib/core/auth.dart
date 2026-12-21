import 'package:sarus/sarus.dart';

import 'mock_database.dart';

/// Current demo identity attached by [AuthMiddleware].
final currentUser = ContextProperty<Map<String, Object?>>();

/// Requires the example bearer token and stores its user in request context.
class AuthMiddleware extends MiddlewareObject {
  const new(this.database, {this.adminOnly = false});

  /// Example data source used to resolve the token's user.
  final MockDatabase database;

  /// Whether the request must belong to the seeded administrator.
  final bool adminOnly;

  @override
  Handler call(Handler next) =>
      createMiddleware(onRequest: _authenticate)(next);

  RelicResponse? _authenticate(Request request) {
    final authorization = request.headers.tryGet(Headers.authorization);
    final userId = switch (authorization) {
      BearerAuthorizationHeader(token: 'demo-admin-token') => 'usr_001',
      BearerAuthorizationHeader(token: 'demo-user-token') => 'usr_002',
      _ => null,
    };
    if (userId == null) {
      throw const UnauthorizedException(
        'A valid demo bearer token is required.',
      );
    }

    final user = database.findById(database.users, userId);
    if (user == null) {
      throw const UnauthorizedException('The token user does not exist.');
    }
    if (adminOnly && user['role'] != 'admin') {
      throw const ForbiddenException('Administrator access is required.');
    }
    currentUser[request] = user;
    return null;
  }
}
