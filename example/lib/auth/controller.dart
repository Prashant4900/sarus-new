import 'package:sarus/sarus.dart';

import '../core/mock_database.dart';
import 'endpoint.dart';

/// Login and token issuance routes for the demo identity provider.
class AuthController extends SarusController {
  const new(this.database);

  /// Example data source.
  final MockDatabase database;

  @override
  List<SarusEndpoint> get endpoints => [SessionEndpoint(database: database)];

  @override
  void routes(RelicRouter router) {
    router.post('/login', _login);
  }

  Future<Response> _login(Request request) async {
    final body = await request.jsonMap();
    final email = body['email'];
    if (email is! String || email.isEmpty) {
      throw const BadRequestException('Field "email" is required.');
    }
    final user = database.users
        .where((item) => item['email'] == email)
        .firstOrNull;
    if (user == null) {
      throw const UnauthorizedException('No demo user has that email.');
    }
    final token = user['role'] == 'admin'
        ? 'demo-admin-token'
        : 'demo-user-token';
    return Response.json({'token': token, 'user': user});
  }
}
