import 'package:sarus/sarus.dart';

import '../data/mock_database.dart';

/// Product detail endpoint.
class ProductEndpoint extends SarusEndpoint {
  const new({required this.database});

  /// Demo database.
  final MockDatabase database;

  @override
  String get path => '/:id';

  @override
  Map<Method, Handler> get handlers => {Method.get: _get};

  Response _get(Request request) {
    final product = database.findById(
      database.products,
      request.pathParameters.raw[#id] as String,
    );
    if (product == null) throw const NotFoundException('Product not found.');
    return Response.json({'product': product});
  }
}
