import 'dart:async';
import 'dart:io';

import 'package:sarus/src/config/cors_config.dart';
import 'package:sarus/src/core/server.dart';
import 'package:sarus/src/http/http_exception.dart';
import 'package:sarus/src/http/middleware.dart';
import 'package:sarus/src/http/request.dart';
import 'package:sarus/src/http/response.dart';
import 'package:sarus/src/logging/logging_middleware.dart';
import 'package:sarus/src/logging/sarus_logger.dart';
import 'package:sarus/src/routing/controller.dart';
import 'package:sarus/src/routing/router.dart';

/// Base class for a Sarus backend application.
///
/// Subclass [SarusApplication] inside `lib/` to wire [routers], [controllers],
/// [routes], and [middlewares], initialize dependencies in [setup], and
/// optionally configure [cors], [logger], [logRequests], [host], or [port].
abstract class SarusApplication {
  SarusServer? _server;
  CompiledRouter? _compiledRouter;

  /// The default address or hostname to bind when `HOST` is not set.
  Object get host => InternetAddress.anyIPv4;

  /// The default port to listen on when `PORT` is not set.
  int get port => 8080;

  /// Optional CORS configuration applied automatically to all responses.
  CorsConfig? get cors => null;

  /// Logger used for server lifecycle, request activity, and error logs.
  SarusLogger get logger => const SarusLogger();

  /// Whether incoming requests are automatically logged via
  /// [LoggingMiddleware].
  bool get logRequests => true;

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
  /// Applies [cors], logs request activity when [logRequests] is `true`,
  /// responds to `OPTIONS` preflight requests, runs matched route/middleware
  /// pipelines, converts [HttpException]s into JSON error responses, and
  /// provides built-in `GET /health` and `404` fallback.
  Future<void> handleRequest(HttpRequest rawRequest) async {
    final corsConfig = cors;
    corsConfig?.applyTo(rawRequest.response);

    final request = Request(rawRequest);
    final match = _compiledRouter?.match(request.method, request.uri.path);

    Future<Response> dispatch(Request req) async {
      try {
        if (corsConfig != null && req.method == 'OPTIONS') {
          return const Response.empty();
        }
        if (match != null) {
          return await match.handler(req.withParams(match.params));
        }
        final fallback = composeMiddlewares(
          middlewares,
          (_) => Response.json({
            'error': 'Not Found',
          }, statusCode: HttpStatus.notFound),
        );
        return await fallback(req);
      } on HttpException catch (error) {
        return error.toResponse();
      }
    }

    final pipeline = logRequests
        ? LoggingMiddleware(logger: logger).handle(request, dispatch)
        : dispatch(request);

    final response = await pipeline;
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
      logger: logger,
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
    final rawPort = Platform.environment['PORT']?.trim();
    final envPort = (rawPort == null || rawPort.isEmpty)
        ? null
        : int.parse(rawPort);
    final rawHost = Platform.environment['HOST']?.trim();
    final envHost = (rawHost == null || rawHost.isEmpty) ? null : rawHost;

    final server = await application.start(host: envHost, port: envPort);
    application.logger.info(
      'Sarus server listening on http://localhost:${server.port}',
    );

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
    application.logger.info('Sarus server stopped.');
  }
}
