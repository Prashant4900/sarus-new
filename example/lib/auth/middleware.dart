import 'package:sarus/sarus.dart';

/// Request-scoped authenticated user.
final authenticatedUser = ContextProperty<String>();

/// Example authentication middleware protecting private routes/endpoints.
class AuthMiddleware extends SarusMiddleware {
  const new();

  @override
  Future<Result> handle(Request request, NextHandler next) async {
    final header = request.headers['authorization']?.firstOrNull;
    if (header != 'Bearer dev-token') {
      throw const UnauthorizedException('Missing or invalid bearer token.');
    }

    authenticatedUser[request] = 'demo-user';
    return await next(request);
  }
}
