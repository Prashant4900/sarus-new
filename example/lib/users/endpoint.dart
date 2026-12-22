import 'package:sarus/sarus.dart';

import '../data/mock_database.dart';

/// Read one user profile by its ID.
class UserEndpoint extends SarusEndpoint {
  const new({required this.database});

  /// Demo database.
  final MockDatabase database;

  @override
  String get path => '/:id';

  @override
  Map<Method, Handler> get handlers => {Method.get: _get};

  Response _get(Request request) {
    final user = database.findById(
      database.users,
      request.pathParameters.raw[#id] as String,
    );
    if (user == null) throw const NotFoundException('User not found.');
    return Response.json({'user': user});
  }
}
