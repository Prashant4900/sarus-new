import 'package:sarus/sarus.dart';

import 'config/app_config.dart';
import 'user/router.dart';

/// Root Sarus application.
class App extends SarusApplication {
  App({AppConfig? config}) : config = config ?? AppConfig();

  final AppConfig config;

  @override
  Object get host => config.host;

  @override
  int get port => config.port;

  @override
  CorsConfig? get cors => config.cors;

  @override
  List<SarusRouter> get routers => [UserRouter()];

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
