import 'package:sarus/sarus.dart';

import '../core/mock_database.dart';
import 'controller.dart';

/// Customer order routes under `/orders`.
class OrdersRouter extends SarusRouter {
  OrdersRouter({required this.database});

  /// Demo database.
  final MockDatabase database;

  @override
  String get prefix => '/orders';

  @override
  List<SarusController> get controllers => [OrdersController(database)];
}
