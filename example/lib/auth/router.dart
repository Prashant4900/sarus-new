import 'package:sarus/sarus.dart';

import 'controller.dart';

/// Self-contained class-based router for `/auth`.
class AuthRouter extends SarusRouter {
  @override
  String get prefix => '/auth';

  @override
  List<SarusController> get controllers => const [AuthController()];
}
