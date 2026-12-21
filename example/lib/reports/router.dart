import 'package:sarus/sarus.dart';

import '../core/mock_database.dart';
import 'controller.dart';

/// Read-only sales reporting module under `/reports`.
class ReportsRouter extends SarusRouter {
  ReportsRouter({required this.database});

  /// Demo database.
  final MockDatabase database;

  @override
  String get prefix => '/reports';

  @override
  List<SarusController> get controllers => [ReportsController(database)];
}
