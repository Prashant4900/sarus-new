import 'package:sarus/sarus.dart';

import '../data/mock_database.dart';

/// Sales total endpoint, scoped to the reports controller.
class SalesEndpoint extends SarusEndpoint {
  const new({required this.database});

  /// Demo database.
  final MockDatabase database;

  @override
  String get path => '/sales';

  @override
  Map<Method, Handler> get handlers => {Method.get: _get};

  Response _get(Request request) {
    final total = database.orders.fold<num>(
      0,
      (sum, order) => sum + (order['total'] as num),
    );
    return Response.json({'orders': database.orders.length, 'revenue': total});
  }
}
