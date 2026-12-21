import 'dart:io';
import 'dart:isolate';

import 'package:sarus/sarus.dart';

import 'admin/router.dart';
import 'assets/router.dart';
import 'auth/router.dart';
import 'catalog/router.dart';
import 'config/app_config.dart';
import 'core/mock_database.dart';
import 'orders/router.dart';
import 'reports/router.dart';
import 'users/router.dart';

/// Example store API showing a typical Sarus project structure.
class App extends SarusApplication {
  new({AppConfig? config, MockDatabase? database, UploadStorage? uploadStorage})
    : config = config ?? AppConfig(),
      database = database ?? MockDatabase.empty(),
      uploadStorage = uploadStorage ?? TempUploadStorage();

  /// Environment-backed application configuration.
  final AppConfig config;

  /// Mutable process-local data used by the example modules.
  final MockDatabase database;

  /// Native upload storage, configurable for tests.
  final UploadStorage uploadStorage;
  late Directory _publicAssets;

  @override
  Object get host => config.host;

  @override
  int get port => config.port;

  @override
  CorsConfig? get cors => config.cors;

  @override
  List<MiddlewareObject> get middlewares => const [
    RequestIdMiddleware(),
    SecurityHeadersMiddleware(),
  ];

  @override
  List<SarusRouter> get routers => [
    AuthRouter(database: database),
    UsersRouter(database: database),
    CatalogRouter(database: database),
    OrdersRouter(database: database),
    AdminRouter(database: database),
    ReportsRouter(database: database),
    AssetsRouter(
      database: database,
      publicDirectory: _publicAssets,
      uploadStorage: uploadStorage,
    ),
  ];

  @override
  Future<void> setup() async {
    await database.loadSeedData();
    final uri = await Isolate.resolvePackageUri(
      Uri.parse('package:example/assets/public/store-info.txt'),
    );
    if (uri == null) throw StateError('Could not resolve public assets.');
    _publicAssets = File.fromUri(uri).parent;
  }

  @override
  Future<void> dispose() => database.clear();

  @override
  void routes(RelicRouter router) {
    router.get('/', (_) {
      return Response.json({
        'name': 'Sarus Store API',
        'environment': config.env.appEnv,
        'modules': [
          'auth',
          'users',
          'catalog',
          'orders',
          'admin',
          'reports',
          'assets',
        ],
      });
    });
  }
}
