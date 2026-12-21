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
  Future<void>? _initFuture;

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

  /// Maximum allowed incoming request body size in bytes (`null` for
  /// unlimited). Defaults to [Request.defaultMaxBodyBytes] (`10 MB`).
  int? get maxBodyBytes => Request.defaultMaxBodyBytes;

  /// Optional TLS context enabling HTTPS on the underlying [SarusServer].
  SecurityContext? get securityContext => null;

  /// Whether multiple isolates may bind to the same address and port.
  bool get shared => false;

  /// OS socket accept queue backlog (`0` uses the platform default).
  int get backlog => 0;

  /// Optional HTTP connection idle timeout.
  Duration? get idleTimeout => null;

  /// Whether automatic gzip response compression is enabled.
  bool get autoCompress => false;

  /// Optional `X-Powered-By` response header (`null` omits it).
  String? get poweredByHeader => null;

  /// Optional timeout for graceful shutdown before forcing active sockets
  /// closed.
  Duration? get shutdownGracePeriod => null;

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

  /// Handles unexpected non-[HttpException] errors thrown while processing
  /// [request].
  ///
  /// Defaults to logging the error via [logger] and returning a generic JSON
  /// `500 Internal Server Error` response.
  FutureOr<Response> onError(
    Request request,
    Object error,
    StackTrace stackTrace,
  ) {
    logger.error(
      'Unhandled error handling ${request.method} ${request.uri}',
      error,
      stackTrace,
    );
    return const InternalServerErrorException().toResponse();
  }

  /// Processes a [Request] through the compiled router, middleware pipeline,
  /// [cors], [HttpException] mapping, and [onError], returning the resulting
  /// [Response] directly without requiring a network socket.
  ///
  /// Lazily runs [setup] and compiles routes on first call if [start] has not
  /// been invoked yet. For `HEAD` requests returning a non-upgraded response,
  /// strips the response body while preserving headers and known
  /// `contentLength`.
  Future<Response> handle(Request request) async {
    await _ensureInitialized();
    final effectiveRequest = request.hasExplicitMaxBodyBytes
        ? request
        : request.copyWith(maxBodyBytes: maxBodyBytes);
    final corsConfig = cors;

    Future<Response> dispatch(Request req) async {
      Response response;
      try {
        final match = _compiledRouter?.match(req.method, req.uri.path);
        if (match != null && !match.isMethodNotAllowed) {
          response = await match.handler(
            req.withParams(match.params, remaining: match.remaining),
          );
          if (response.isUpgraded && req.method == 'HEAD') {
            response = const MethodNotAllowedException(
              'Method Not Allowed',
              null,
              ['GET'],
            ).toResponse();
          }
        } else if (corsConfig != null && req.method == 'OPTIONS') {
          final fallback = composeMiddlewares(
            middlewares,
            (_) => const Response.empty(),
          );
          response = await fallback(req);
        } else if (match != null && match.isMethodNotAllowed) {
          final fallback = composeMiddlewares(
            middlewares,
            (_) => throw MethodNotAllowedException(
              'Method Not Allowed',
              null,
              match.allowedMethods,
            ),
          );
          response = await fallback(req);
        } else {
          final fallback = composeMiddlewares(
            middlewares,
            (_) => Response.notFound(),
          );
          response = await fallback(req);
        }
      } on HttpException catch (error) {
        response = error.toResponse();
      } on Object catch (error, stackTrace) {
        response = await onError(req, error, stackTrace);
      }

      return corsConfig == null
          ? response
          : corsConfig.applyToResponse(req, response);
    }

    final pipeline = logRequests
        ? LoggingMiddleware(logger: logger).handle(effectiveRequest, dispatch)
        : dispatch(effectiveRequest);

    final response = await pipeline;
    if (effectiveRequest.method == 'HEAD' && !response.isUpgraded) {
      return response.withoutBody();
    }
    return response;
  }

  /// Handles an incoming raw [HttpRequest].
  ///
  /// Delegates request execution to [handle] and either upgrades the
  /// connection (`101` / hijack) or writes the HTTP response via
  /// [Response.writeTo].
  Future<void> handleRequest(HttpRequest rawRequest) async {
    final Request request;
    try {
      request = Request(rawRequest, maxBodyBytes: maxBodyBytes);
    } on FormatException {
      await const BadRequestException('Invalid request headers.')
          .toResponse()
          .writeTo(
            rawRequest.response,
            isHeadRequest: rawRequest.method == 'HEAD',
          );
      return;
    }
    final response = await handle(request);
    if (response.isUpgraded) {
      await response.performUpgrade(
        rawRequest,
        onWebSocket: _server?.trackWebSocket,
        onSocket: _server?.trackSocket,
        onError: (error, stackTrace) {
          logger.error(
            'Unhandled error in upgraded connection '
            '${request.method} ${request.uri}',
            error,
            stackTrace,
          );
        },
      );
      return;
    }
    await response.writeTo(
      rawRequest.response,
      isHeadRequest: request.method == 'HEAD',
    );
  }

  Future<void> _ensureInitialized() async {
    if (_compiledRouter != null) {
      return;
    }
    final existing = _initFuture;
    if (existing != null) {
      await existing;
      return;
    }

    final init = () async {
      await setup();

      final rootRouter = SarusRouter(middlewares: middlewares);
      routes(rootRouter);
      controllers.forEach(rootRouter.controller);
      routers.forEach(rootRouter.mount);

      _compiledRouter = rootRouter.compile(
        defaultHealthHandler: (_) => Response.json({'status': 'ok'}),
      );
    }();

    _initFuture = init;
    try {
      await init;
    } on Object {
      _initFuture = null;
      rethrow;
    }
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

    await _ensureInitialized();

    final server = SarusServer(
      host: host ?? this.host,
      port: port ?? this.port,
      handler: handleRequest,
      logger: logger,
      securityContext: securityContext,
      shared: shared,
      backlog: backlog,
      idleTimeout: idleTimeout,
      autoCompress: autoCompress,
      poweredByHeader: poweredByHeader,
    );
    _server = server;
    try {
      await server.start();
    } on Object {
      _server = null;
      _compiledRouter = null;
      _initFuture = null;
      rethrow;
    }
    return server;
  }

  /// Stops the underlying [SarusServer] and clears initialized router state.
  Future<void> stop({bool force = false, Duration? grace}) async {
    final server = _server;
    _server = null;
    _compiledRouter = null;
    _initFuture = null;
    if (server != null) {
      await server.stop(force: force, grace: grace ?? shutdownGracePeriod);
    }
  }
}

/// Entrypoint runner for starting a [SarusApplication].
abstract final class Sarus {
  /// Parses a `PORT` environment value (`0..65535`), returning `null` when
  /// [rawPort] is absent or blank.
  ///
  /// Throws a [FormatException] with an actionable message for invalid values.
  static int? parsePort(String? rawPort) {
    final trimmed = rawPort?.trim();
    if (trimmed == null || trimmed.isEmpty) {
      return null;
    }
    final parsed = int.tryParse(trimmed);
    if (parsed == null || parsed < 0 || parsed > 65535) {
      throw FormatException(
        'Invalid PORT environment variable "$rawPort". '
        'Expected an integer between 0 and 65535.',
      );
    }
    return parsed;
  }

  /// Starts [application] using `HOST` and `PORT` environment overrides when
  /// present, and shuts down gracefully on `SIGINT` or `SIGTERM`.
  static Future<void> start(SarusApplication application) async {
    final envPort = parsePort(Platform.environment['PORT']);
    final rawHost = Platform.environment['HOST']?.trim();
    final envHost = (rawHost == null || rawHost.isEmpty) ? null : rawHost;

    final server = await application.start(host: envHost, port: envPort);
    application.logger.info('Sarus server listening on ${server.url}');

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
    await application.stop(grace: application.shutdownGracePeriod);
    application.logger.info('Sarus server stopped.');
  }
}
