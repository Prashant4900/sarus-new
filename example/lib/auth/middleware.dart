import 'dart:io';

import 'package:sarus/sarus.dart';

/// Example authentication middleware protecting private routes/endpoints.
class AuthMiddleware extends SarusMiddleware {
  const new();

  @override
  Future<Response> handle(Request request, NextHandler next) async {
    final header = request.headers.value(HttpHeaders.authorizationHeader);
    if (header != 'Bearer dev-token') {
      throw const UnauthorizedException('Missing or invalid bearer token.');
    }

    request.set<String>('demo-user');
    return await next(request);
  }
}
