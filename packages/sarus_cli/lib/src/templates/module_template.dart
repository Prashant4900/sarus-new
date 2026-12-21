/// Converts a `snake_case` module name to `PascalCase`.
String toPascalCase(String name) {
  return name
      .split('_')
      .where((part) => part.isNotEmpty)
      .map((part) => '${part[0].toUpperCase()}${part.substring(1)}')
      .join();
}

/// Builds a self-contained feature module file map (`router.dart`,
/// `controller.dart`, and optional `endpoint.dart` / `middleware.dart`) relative
/// to `lib/<name>/`.
Map<String, String> buildModuleTemplate({
  required String name,
  required String prefix,
  bool includeEndpoint = false,
  bool includeMiddleware = false,
}) {
  final pascal = toPascalCase(name);
  final files = <String, String>{};

  if (includeMiddleware) {
    files['middleware.dart'] =
        '''
import 'package:sarus/sarus.dart';

/// Middleware scoped to the `$name` module.
class ${pascal}Middleware extends SarusMiddleware {
  const ${pascal}Middleware();

  @override
  Future<Result> handle(Request request, NextHandler next) async {
    return await next(request);
  }
}
''';
  }

  if (includeEndpoint) {
    final middlewareImport = includeMiddleware
        ? "import 'middleware.dart';\n\n"
        : '';
    final middlewareGetter = includeMiddleware
        ? '''
  @override
  List<SarusMiddleware> get middlewares => const [${pascal}Middleware()];

'''
        : '';
    files['endpoint.dart'] =
        '''
import 'package:sarus/sarus.dart';

$middlewareImport/// Sample [SarusEndpoint] for the `$name` module.
class ${pascal}Endpoint extends SarusEndpoint {
  const ${pascal}Endpoint();

  @override
  String get path => '/ping';

$middlewareGetter  @override
  Map<Method, Handler> get handlers => {Method.get: _get};

  Future<Response> _get(Request request) async {
    return Response.json({'module': '$name', 'pong': true});
  }
}
''';
  }

  final endpointImport = includeEndpoint ? "import 'endpoint.dart';\n\n" : '';
  final controllerMiddlewareImport = includeMiddleware && !includeEndpoint
      ? "import 'middleware.dart';\n\n"
      : '';
  final controllerMiddlewareGetter = includeMiddleware && !includeEndpoint
      ? '''
  @override
  List<SarusMiddleware> get middlewares => const [${pascal}Middleware()];

'''
      : '';
  final endpointsGetter = includeEndpoint
      ? '''
  @override
  List<SarusEndpoint> get endpoints => const [${pascal}Endpoint()];

'''
      : '';

  files['controller.dart'] =
      '''
import 'package:sarus/sarus.dart';

$endpointImport$controllerMiddlewareImport/// Controller for the `$name` feature module.
class ${pascal}Controller extends SarusController {
  const ${pascal}Controller();

$endpointsGetter$controllerMiddlewareGetter  @override
  void routes(RelicRouter router) {
    router.get('/', _index);
  }

  Response _index(Request request) {
    return Response.json({'module': '$name'});
  }
}
''';

  final prefixGetter = prefix.isEmpty
      ? ''
      : '''
  @override
  String get prefix => '$prefix';

''';

  files['router.dart'] =
      '''
import 'package:sarus/sarus.dart';

import 'controller.dart';

/// Router for the `$name` feature module.
class ${pascal}Router extends SarusRouter {
$prefixGetter  @override
  List<SarusController> get controllers => const [${pascal}Controller()];
}
''';

  return files;
}
