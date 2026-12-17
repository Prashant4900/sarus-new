import 'package:sarus/sarus.dart';

/// Controller for the `user` feature module.
class UserController extends SarusController {
  const UserController();

  @override
  void routes(SarusRouter router) {
    router.get('/', _index);
  }

  Response _index(Request request) {
    return Response.json({'module': 'user'});
  }
}
