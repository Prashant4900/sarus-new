import 'dart:async';
import 'dart:io';

import 'package:sarus/src/config/cors_config.dart';
import 'package:sarus/src/core/server.dart';
import 'package:sarus/src/http/http_exception.dart';
import 'package:sarus/src/http/middleware.dart';
import 'package:sarus/src/http/request.dart';
import 'package:sarus/src/http/response.dart';
import 'package:sarus/src/routing/controller.dart';
import 'package:sarus/src/routing/router.dart';

/// Base class for a Sarus backend application.
///
/// Subclass [SarusApplication] inside `lib/` to wire [routers], [controllers],
/// [routes], and [middlewares], initialize dependencies in [setup], and
/// optionally configure [cors], [host], or [port].
abstract class SarusApplication {
  SarusServer? _server;
  CompiledRouter? _compiledRouter;

  /// The default address or hostname to bind when `HOST` is not set.
  Object get host => InternetAddress.anyIPv4;

  /// The default port to listen on when `PORT` is not set.
  int get port => 8080;

  /// Optional CORS configuration applied automatically to all responses.
  CorsConfig? get cors => null;

  /// Global middlewares applied to every incoming request.
  List<SarusMiddleware> get middlewares => const [];

  /// Feature routers mounted at the root of this application.
  List<SarusRouter> get routers => const [];

  /// Feature controllers mounted directly on the root router.
  List<SarusController> get controllers => const [];

  /// Whether the application server is currently running.
  bool get isRunning => _server?.isRunning ?? false;

  /// The active bound port while [isRunning] is `true`, or [port] otherwise.
  int get boundPort => _server?.port ?? port;

  /// Initializes application dependencies before the server starts listening.
  FutureOr<void> setup() {}

  /// Registers root-level routes directly on [router].
  void routes(SarusRouter router) {}

  /// Handles an incoming raw [HttpRequest].
  ///
  /// Applies [cors], responds to `OPTIONS` preflight requests, runs matched
  /// route/middleware pipelines, converts [HttpException]s into JSON error
  /// responses, and provides built-in `GET /health` and `404` fallback.
  Future<void> handleRequest(HttpRequest rawRequest) async {
    final corsConfig = cors;
    corsConfig?.applyTo(rawRequest.response);

    if (corsConfig != null && rawRequest.method == 'OPTIONS') {
      await const Response.empty().writeTo(rawRequest.response);
      return;
    }

    final request = Request(rawRequest);
    final match = _compiledRouter?.match(request.method, request.uri.path);

    Response response;
    try {
      if (match != null) {
        response = await match.handler(request.withParams(match.params));
      } else {
        final fallback = composeMiddlewares(
          middlewares,
          (_) => Response.json({
            'error': 'Not Found',
          }, statusCode: HttpStatus.notFound),
        );
        response = await fallback(request);
      }
    } on HttpException catch (error) {
      response = error.toResponse();
    }

    await response.writeTo(rawRequest.response);
  }

  /// Runs [setup], compiles the router graph, and binds the underlying
  /// [SarusServer].
  ///
  /// Optional [host] and [port] override the application defaults (for example,
  /// passing `port: 0` in tests). Throws a [StateError] if already running.
  Future<SarusServer> start({Object? host, int? port}) async {
    if (_server != null) {
      throw StateError('Application is already running on port $boundPort.');
    }

    await setup();

    final rootRouter = SarusRouter(middlewares: middlewares);
    routes(rootRouter);
    controllers.forEach(rootRouter.controller);
    routers.forEach(rootRouter.mount);

    var compiled = rootRouter.compile();
    if (!compiled.hasRoute('GET', '/health')) {
      rootRouter.get('/health', (_) => Response.json({'status': 'ok'}));
      compiled = rootRouter.compile();
    }
    _compiledRouter = compiled;

    final server = SarusServer(
      host: host ?? this.host,
      port: port ?? this.port,
      handler: handleRequest,
    );
    await server.start();
    _server = server;
    return server;
  }

  /// Stops the underlying [SarusServer].
  Future<void> stop({bool force = false}) async {
    final server = _server;
    if (server == null) {
      return;
    }

    _server = null;
    _compiledRouter = null;
    await server.stop(force: force);
  }
}

/// Entrypoint runner for starting a [SarusApplication].
abstract final class Sarus {
  /// Starts [application] using `HOST` and `PORT` environment overrides when
  /// present, and shuts down gracefully on `SIGINT` or `SIGTERM`.
  static Future<void> start(SarusApplication application) async {
    final rawPort = Platform.environment['PORT'];
    final envPort = rawPort == null ? null : int.parse(rawPort);
    final envHost = Platform.environment['HOST'];

    final server = await application.start(host: envHost, port: envPort);
    stdout.writeln('Sarus server listening on http://localhost:${server.port}');

    final shutdownCompleter = Completer<void>();

    void onSignal(ProcessSignal _) {
      if (!shutdownCompleter.isCompleted) {
        shutdownCompleter.complete();
      }
    }

    final sigintSub = ProcessSignal.sigint.watch().listen(onSignal);
    StreamSubscription<ProcessSignal>? sigtermSub;
    if (!Platform.isWindows) {
      sigtermSub = ProcessSignal.sigterm.watch().listen(onSignal);
    }

    await shutdownCompleter.future;

    await sigintSub.cancel();
    await sigtermSub?.cancel();
    await application.stop();
    stdout.writeln('Sarus server stopped.');
  }
}
