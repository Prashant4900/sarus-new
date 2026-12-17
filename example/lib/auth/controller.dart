import 'dart:io';

import 'package:sarus/sarus.dart';

import 'endpoint.dart';

/// Auth feature controller grouping login routes and [MeEndpoint].
class AuthController extends SarusController {
  const new();

  @override
  List<SarusEndpoint> get endpoints => const [MeEndpoint()];

  @override
  void routes(SarusRouter router) {
    router.post('/login', _login);
  }

  Future<Response> _login(Request request) async {
    final body = await request.jsonMap();
    final email = body['email'];
    if (email is! String || email.isEmpty) {
      throw const BadRequestException('Field "email" is required.');
    }

    return Response.json({
      'token': 'dev-token',
      'email': email,
    }, statusCode: HttpStatus.ok);
  }
}
