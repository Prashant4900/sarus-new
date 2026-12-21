import 'package:sarus/sarus.dart';

import '../core/mock_database.dart';
import 'endpoint.dart';

/// Public product listing and detail routes.
class CatalogController extends SarusController {
  const new(this.database);

  /// Demo database.
  final MockDatabase database;

  @override
  List<SarusEndpoint> get endpoints => [ProductEndpoint(database: database)];

  @override
  void routes(RelicRouter router) {
    router.get('/', (request) {
      final category = request.url.queryParameters['category'];
      final products = category == null
          ? database.products
          : database.products.where((item) => item['category'] == category);
      return Response.json({'products': products.toList()});
    });
  }
}
