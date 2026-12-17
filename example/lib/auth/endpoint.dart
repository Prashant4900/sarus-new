import 'package:sarus/sarus.dart';

import 'middleware.dart';

/// Optional verb-per-method [SarusEndpoint] mounted inside [AuthController].
class MeEndpoint extends SarusEndpoint {
  const new();

  @override
  String get path => '/me';

  @override
  List<SarusMiddleware> get middlewares => const [AuthMiddleware()];

  @override
  Future<Response> get(Request request) async {
    return Response.json({'user': request.get<String>()});
  }
}
