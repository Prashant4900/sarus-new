import 'dart:io';

import 'package:sarus/sarus.dart';

import '../core/auth.dart';
import '../core/mock_database.dart';

/// Authenticated order listing and in-memory order creation.
class OrdersController extends SarusController {
  const new(this.database);

  /// Demo database.
  final MockDatabase database;

  @override
  List<MiddlewareObject> get middlewares => [AuthMiddleware(database)];

  @override
  void routes(RelicRouter router) {
    router.get('/', (request) {
      final user = currentUser.get(request);
      final userId = user['id'];
      final orders = user['role'] == 'admin'
          ? database.orders
          : database.orders.where((order) => order['userId'] == userId);
      return Response.json({'orders': orders.toList()});
    });
    router.post('/', _create);
  }

  Future<Response> _create(Request request) async {
    final user = currentUser.get(request);
    final body = await request.jsonMap();
    final productId = body['productId'];
    final quantity = body['quantity'];
    if (productId is! String || quantity is! int || quantity < 1) {
      throw const BadRequestException(
        'Fields "productId" and positive integer "quantity" are required.',
      );
    }
    final product = database.findById(database.products, productId);
    if (product == null) throw const NotFoundException('Product not found.');
    final stock = product['stock'] as int;
    if (stock < quantity) {
      throw const BadRequestException('Requested quantity is out of stock.');
    }
    product['stock'] = stock - quantity;
    final order = <String, Object?>{
      'id': 'ord_${(database.orders.length + 1).toString().padLeft(3, '0')}',
      'userId': user['id'],
      'items': [
        {'productId': productId, 'quantity': quantity},
      ],
      'total': (product['price'] as num) * quantity,
      'status': 'processing',
      'createdAt': DateTime.now().toUtc().toIso8601String(),
    };
    database.orders.add(order);
    return Response.json({'order': order}, statusCode: HttpStatus.created);
  }
}
