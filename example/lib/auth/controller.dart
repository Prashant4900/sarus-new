import 'package:sarus/sarus.dart';

import '../data/mock_database.dart';
import 'demo_tokens.dart';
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
    router.post('/login/form', _formLogin);
  }

  Future<Response> _login(Request request) async {
    final body = await request.jsonMap();
    return _issueToken(body['email']);
  }

  Future<Response> _formLogin(Request request) async {
    final form = await request.urlEncodedForm(
      limits: const FormLimits(maxBodySize: 4096, maxFieldSize: 1024),
    );
    return _issueToken(form.fields.get(const StringFormField('email')));
  }

  Response _issueToken(Object? email) {
    if (email is! String || email.isEmpty) {
      throw const BadRequestException('Field "email" is required.');
    }
    final user = database.users
        .where((item) => item['email'] == email)
        .firstOrNull;
    if (user == null) {
      throw const UnauthorizedException('No demo user has that email.');
    }
    final token = user['role'] == 'admin' ? demoAdminToken : demoUserToken;
    return Response.json({'token': token, 'user': user});
  }
}
