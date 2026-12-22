import 'package:sarus/sarus.dart';

import '../data/mock_database.dart';
import 'controller.dart';

/// Authentication and demo session routes under `/auth`.
class AuthRouter extends SarusRouter {
  const new({required this.database}) : super(prefix: '/auth');

  /// Demo database.
  final MockDatabase database;

  @override
  List<SarusController> get controllers => [AuthController(database)];
}
