import 'package:sarus/sarus.dart';

import '../auth/middleware.dart';
import '../data/mock_database.dart';

/// Protected administrative summary and product stock update routes.
class AdminController extends SarusController {
  const new(this.database);

  /// Demo database.
  final MockDatabase database;

  @override
  List<MiddlewareObject> get middlewares => [
    AuthMiddleware(database, adminOnly: true),
  ];

  @override
  void routes(RelicRouter router) {
    router.get('/summary', (_) {
      final lowStock = database.products
          .where((product) => (product['stock'] as int) < 10)
          .length;
      return Response.json({
        'users': database.users.length,
        'products': database.products.length,
        'orders': database.orders.length,
        'lowStockProducts': lowStock,
      });
    });
    router.patch('/products/:id/stock', _updateStock);
  }

  Future<Response> _updateStock(Request request) async {
    final product = database.findById(
      database.products,
      request.pathParameters.raw[#id] as String,
    );
    if (product == null) throw const NotFoundException('Product not found.');
    final body = await request.jsonMap();
    final stock = body['stock'];
    if (stock is! int || stock < 0) {
      throw const BadRequestException(
        'Field "stock" must be a non-negative integer.',
      );
    }
    product['stock'] = stock;
    return Response.json({'product': product});
  }
}
