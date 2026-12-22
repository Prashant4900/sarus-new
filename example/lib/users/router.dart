import 'package:sarus/sarus.dart';

import '../data/mock_database.dart';
import 'controller.dart';

/// User profile routes under `/users`.
class UsersRouter extends SarusRouter {
  const new({required this.database}) : super(prefix: '/users');

  /// Demo database.
  final MockDatabase database;

  @override
  List<SarusController> get controllers => [UsersController(database)];
}
