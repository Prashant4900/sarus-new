import 'package:sarus/sarus.dart';

import '../core/mock_database.dart';
import 'controller.dart';

/// Authentication and demo session routes under `/auth`.
class AuthRouter extends SarusRouter {
  AuthRouter({required this.database});

  /// Demo database.
  final MockDatabase database;

  @override
  String get prefix => '/auth';

  @override
  List<SarusController> get controllers => [AuthController(database)];
}
