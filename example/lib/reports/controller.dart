import 'dart:convert';
import 'dart:typed_data';

import 'package:sarus/sarus.dart';

import '../auth/middleware.dart';
import '../data/mock_database.dart';
import 'endpoint.dart';

/// Sales report route and per-period endpoint.
class ReportsController extends SarusController {
  const new(this.database);

  /// Demo database.
  final MockDatabase database;

  @override
  List<SarusEndpoint> get endpoints => [SalesEndpoint(database: database)];

  @override
  List<MiddlewareObject> get middlewares => [
    AuthMiddleware(database, adminOnly: true),
  ];

  @override
  void routes(RelicRouter router) {
    router.get('/', (_) => Response.json({'orders': database.orders.length}));
    router.get('/export', (_) {
      final orders = database.orders.toList();
      return Response.stream(
        _export(orders),
        mimeType: const MimeType('application', 'x-ndjson'),
        headers: Headers.fromMap({
          'content-disposition': ['attachment; filename="orders.ndjson"'],
        }),
      );
    });
  }

  Stream<Uint8List> _export(List<Map<String, Object?>> orders) async* {
    for (final order in orders) {
      yield Uint8List.fromList(utf8.encode('${jsonEncode(order)}\n'));
    }
  }
}
