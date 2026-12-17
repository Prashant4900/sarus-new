import 'package:sarus/sarus.dart';

import 'controller.dart';

/// Router for the `user` feature module.
class UserRouter extends SarusRouter {
  @override
  String get prefix => '/user';

  @override
  List<SarusController> get controllers => const [UserController()];
}
