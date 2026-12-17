import 'package:sarus/sarus.dart';

import 'auth/router.dart';
import 'config/app_config.dart';

/// Example Sarus application.
class App extends SarusApplication {
  new({AppConfig? config}) : config = config ?? AppConfig();

  final AppConfig config;

  @override
  Object get host => config.host;

  @override
  int get port => config.port;

  @override
  CorsConfig? get cors => config.cors;

  @override
  List<SarusRouter> get routers => [AuthRouter()];

  @override
  void routes(SarusRouter router) {
    router.get('/', (_) {
      return Response.json({
        'message': 'Hello from Sarus!',
        'env': config.env.appEnv,
      });
    });
  }
}
