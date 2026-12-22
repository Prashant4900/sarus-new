import 'package:sarus/sarus.dart';

import '../data/mock_database.dart';
import 'controller.dart';

/// Read-only sales reporting module under `/reports`.
class ReportsRouter extends SarusRouter {
  const new({required this.database}) : super(prefix: '/reports');

  /// Demo database.
  final MockDatabase database;

  @override
  List<SarusController> get controllers => [ReportsController(database)];
}
