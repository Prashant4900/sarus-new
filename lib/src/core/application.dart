import 'dart:async';
import 'dart:io' hide HttpException;

import 'package:relic/relic.dart' hide logRequests;
import 'package:relic/relic.dart' as relic show logRequests;
import 'package:sarus/src/config/cors_config.dart';
import 'package:sarus/src/http/http_exception.dart';
import 'package:sarus/src/http/response.dart' as sarus;
import 'package:sarus/src/routing/controller.dart';
import 'package:sarus/src/routing/router.dart';

/// Configures a Relic application using Sarus project conventions.
abstract class SarusApplication {
  RelicServer? _server;
  Future<Handler>? _handler;
  Future<RelicServer>? _starting;
  Future<void>? _stopping;

  /// Default bind address as a hostname string or [InternetAddress].
  Object get host => InternetAddress.anyIPv4;

  /// Default bind port.
  int get port => 8080;

  /// Optional CORS policy.
  CorsConfig? get cors => null;

  /// Native Relic logger for application and request activity.
  Logger get logger => logMessage;

  /// Whether to log requests.
  bool get logRequests => true;

  /// TLS configuration.
  SecurityContext? get securityContext => null;

  /// Allow multiple isolates to share a port.
  bool get shared => false;

  /// Graceful shutdown deadline. `null` waits for active exchanges to finish.
  Duration? get shutdownGracePeriod => null;

  /// Global application middleware.
  List<MiddlewareObject> get middlewares => const [];

  /// Feature groups.
  List<SarusRouter> get routers => const [];

  /// Root controllers.
  List<SarusController> get controllers => const [];

  /// Whether a network server is running.
  bool get isRunning => _server != null;

  /// Bound network port.
  int get boundPort => _server?.port ?? port;

  /// Initializes application dependencies before building the handler.
  ///
  /// Runs once per application lifecycle, including in-process tests.
  FutureOr<void> setup() {}

  /// Releases application dependencies after the server has closed.
  ///
  /// Also runs when initialization or startup fails, so implementations
  /// should tolerate partially initialized resources. A forced shutdown
  /// may leave application futures running after their connections close.
  FutureOr<void> dispose() {}

  /// Registers root routes using native Relic routing.
  void routes(RelicRouter router) {}

  /// Handles unexpected application errors.
  FutureOr<Response> onError(
    Request request,
    Object error,
    StackTrace stackTrace,
  ) {
    logger(
      'Unhandled error handling ${request.method.value} ${request.url.path}: '
      '$error',
      type: LoggerType.error,
      stackTrace: stackTrace,
    );
    return const InternalServerErrorException().toResponse();
  }

  /// Returns the initialized native Relic handler.
  Future<Handler> buildHandler() async {
    // If startup owns initialization, wait for its success or rollback
    // before handing the handler to another caller.
    final starting = _starting;
    if (_stopping == null && starting != null) await starting;
    if (_stopping != null) {
      throw StateError('Application is stopping.');
    }
    return await _prepareHandler();
  }

  Future<Handler> _prepareHandler() async {
    final pending = _handler ??= _buildHandler();
    try {
      return await pending;
    } on Object {
      if (identical(_handler, pending)) _handler = null;
      rethrow;
    }
  }

  Future<Handler> _buildHandler() async {
    try {
      await setup();
      return _createHandler();
    } on Object {
      await _disposeAfterFailure();
      rethrow;
    }
  }

  Handler _createHandler() {
    final router = RelicRouter();
    routes(router);
    controllers.forEach(router.inject);
    routers.forEach(router.inject);
    if (router.lookup(Method.get, '/health') is! RouterMatch<Handler>) {
      router.get('/health', (_) => sarus.Response.json({'status': 'ok'}));
    }
    router.fallback ??= (_) => const NotFoundException().toResponse();
    final routeHandler = router.asHandler;
    Handler recover(Handler next) => (request) async {
      try {
        return await next(request);
      } on HttpException catch (error) {
        return error.toResponse();
      } on HeaderException {
        rethrow;
      } on FormException {
        rethrow;
      } on MaxBodySizeExceeded {
        rethrow;
      } on Object catch (error, stackTrace) {
        return await onError(request, error, stackTrace);
      }
    };
    final dispatch = recover((request) {
      if (cors != null &&
          request.method == Method.options &&
          router.lookupUri(request.method, request.url)
              is! RouterMatch<Handler>) {
        return Response.noContent();
      }
      return routeHandler(request);
    });
    var pipeline = const Pipeline();
    for (final middleware in middlewares) {
      pipeline = pipeline.addMiddleware(
        (next) => recover(middleware.call(next)),
      );
    }
    final downstream = pipeline.addHandler(dispatch);
    Future<Result> handler(Request request) async {
      final result = await downstream(request);
      if (result is Response) {
        return cors?.applyToResponse(request, result) ?? result;
      }
      return result;
    }

    return logRequests ? relic.logRequests(logger: logger)(handler) : handler;
  }

  /// Handles a native request through the same pipeline used by the server.
  Future<Result> handle(Request request) async =>
      await (await buildHandler())(request);

  /// Starts the native Relic server.
  Future<RelicServer> start({Object? host, int? port}) async {
    if (_server != null || _starting != null || _stopping != null) {
      throw StateError('Application is already starting, running or stopping.');
    }
    final starting = _starting = _start(host ?? this.host, port ?? this.port);
    try {
      return await starting;
    } finally {
      _starting = null;
    }
  }

  Future<RelicServer> _start(Object host, int port) async {
    final handler = await _prepareHandler();
    try {
      final context = securityContext;
      // Relic's IOAdapter.bind accepts InternetAddress only. Dart also
      // resolves hostname strings and scoped addresses for HOST overrides.
      final socket = context == null
          ? await HttpServer.bind(host, port, shared: shared)
          : await HttpServer.bindSecure(host, port, context, shared: shared);
      final server = RelicServer(() => IOAdapter(socket));
      try {
        await server.mountAndStart(handler);
      } on Object {
        await server.close(force: true);
        rethrow;
      }
      return _server = server;
    } on Object {
      await _disposeAfterFailure();
      _handler = null;
      rethrow;
    }
  }

  Future<void> _disposeAfterFailure() async {
    try {
      await dispose();
    } on Object catch (error, stackTrace) {
      logger(
        'Failed to dispose application: $error',
        type: LoggerType.error,
        stackTrace: stackTrace,
      );
    }
  }

  /// Closes the native Relic server and disposes application resources.
  ///
  /// Concurrent calls wait for the same shutdown. The first call selects
  /// the shutdown policy. Wait for shutdown to complete before restarting.
  /// Finish any in-process requests before calling this method.
  Future<void> stop({bool force = false, Duration? grace}) async {
    final existing = _stopping;
    if (existing != null) return await existing;
    final stopping = _stopping = _stop(force: force, grace: grace);
    try {
      await stopping;
    } finally {
      _stopping = null;
    }
  }

  Future<void> _stop({required bool force, Duration? grace}) async {
    final starting = _starting;
    if (starting != null) {
      try {
        await starting;
      } on Object {
        // Startup already rolled back and reports its error to its caller.
        return;
      }
    }
    final server = _server;
    if (server != null) {
      await server.close(force: force, grace: grace ?? shutdownGracePeriod);
      _server = null;
    }
    final handler = _handler;
    if (handler != null) {
      try {
        await handler;
      } on Object {
        // Handler initialization already disposed any partial resources.
        return;
      }
      try {
        await dispose();
      } finally {
        _handler = null;
      }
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

    final shutdownCompleter = Completer<void>();

    void onSignal(ProcessSignal _) {
      if (!shutdownCompleter.isCompleted) {
        shutdownCompleter.complete();
      }
    }

    final sigintSub = ProcessSignal.sigint.watch().listen(onSignal);
    StreamSubscription<ProcessSignal>? sigtermSub;
    try {
      if (!Platform.isWindows) {
        sigtermSub = ProcessSignal.sigterm.watch().listen(onSignal);
      }
      final server = await application.start(host: envHost, port: envPort);
      try {
        application.logger(
          'Sarus server listening on '
          '${envHost ?? application.host}:${server.port}',
        );
        await shutdownCompleter.future;
      } finally {
        await application.stop();
        application.logger('Sarus server stopped.');
      }
    } finally {
      await sigintSub.cancel();
      await sigtermSub?.cancel();
    }
  }
}
