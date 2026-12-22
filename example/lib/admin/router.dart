import 'package:sarus/sarus.dart';

import '../data/mock_database.dart';
import 'controller.dart';

/// Administrator operations under `/admin`.
class AdminRouter extends SarusRouter {
  const new({required this.database}) : super(prefix: '/admin');

  /// Demo database.
  final MockDatabase database;

  @override
  List<SarusController> get controllers => [AdminController(database)];
}
