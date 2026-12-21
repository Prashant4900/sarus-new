import 'package:sarus/sarus.dart';

import '../core/mock_database.dart';
import 'controller.dart';

/// User profile routes under `/users`.
class UsersRouter extends SarusRouter {
  UsersRouter({required this.database});

  /// Demo database.
  final MockDatabase database;

  @override
  String get prefix => '/users';

  @override
  List<SarusController> get controllers => [UsersController(database)];
}
