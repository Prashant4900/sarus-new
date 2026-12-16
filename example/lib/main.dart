import 'package:sarus/sarus.dart';

import 'config/app_config.dart';

/// Example Sarus application.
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
  Future<void> setup() async {
    // Initialize dependencies, database connections, or custom configs here.
  }

  @override
  void routes(SarusRouter router) {
    router.get('/', (request) {
      return Response.json({
        'message': 'Hello from Sarus!',
        'env': config.env.appEnv,
      });
    });
  }
}
