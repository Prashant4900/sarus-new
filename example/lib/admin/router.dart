import 'package:sarus/sarus.dart';

import '../core/mock_database.dart';
import 'controller.dart';

/// Administrator operations under `/admin`.
class AdminRouter extends SarusRouter {
  AdminRouter({required this.database});

  /// Demo database.
  final MockDatabase database;

  @override
  String get prefix => '/admin';

  @override
  List<SarusController> get controllers => [AdminController(database)];
}
