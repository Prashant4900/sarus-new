import 'package:sarus/sarus.dart';

import '../data/mock_database.dart';
import 'controller.dart';

/// Customer order routes under `/orders`.
class OrdersRouter extends SarusRouter {
  const new({required this.database}) : super(prefix: '/orders');

  /// Demo database.
  final MockDatabase database;

  @override
  List<SarusController> get controllers => [OrdersController(database)];
}
