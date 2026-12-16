import 'dart:async';
import 'dart:io';

import 'package:sarus/src/config/cors_config.dart';
import 'package:sarus/src/core/server.dart';
import 'package:sarus/src/http/response.dart';
import 'package:sarus/src/http/router.dart';

/// Base class for a Sarus backend application.
///
/// Subclass [SarusApplication] inside `lib/` to register [routes], configure
/// dependencies in [setup], and optionally set [cors], [host], or [port].
/// Low-level server binding, JSON/response writing, CORS headers, `/health`,
/// and `404` fallback are handled automatically.
abstract class SarusApplication {
  SarusServer? _server;
  SarusRouter? _router;

  /// The default address or hostname to bind when `HOST` is not set.
  Object get host => InternetAddress.anyIPv4;

  /// The default port to listen on when `PORT` is not set.
  int get port => 8080;

  /// Optional CORS configuration applied automatically to all responses.
  CorsConfig? get cors => null;

  /// Whether the application server is currently running.
  bool get isRunning => _server?.isRunning ?? false;

  /// The active bound port while [isRunning] is `true`, or [port] otherwise.
  int get boundPort => _server?.port ?? port;

  /// Initializes application dependencies before the server starts listening.
  FutureOr<void> setup() {}

  /// Registers application routes on [router].
  void routes(SarusRouter router) {}

  /// Handles an incoming [HttpRequest].
  ///
  /// By default applies [cors], responds to preflight `OPTIONS` requests,
  /// dispatches matched [routes] (plus built-in `GET /health`), and returns
  /// `404 Not Found` for unmatched routes.
  Future<void> handleRequest(HttpRequest request) async {
    final corsConfig = cors;
    corsConfig?.applyTo(request.response);

    if (corsConfig != null && request.method == 'OPTIONS') {
      await const Response.empty().writeTo(request.response);
      return;
    }

    final router = _router;
    final routeHandler = router?.match(request.method, request.uri.path);
    if (routeHandler != null) {
      final response = await routeHandler(request);
      await response.writeTo(request.response);
      return;
    }

    await Response.json({
      'error': 'Not Found',
    }, statusCode: HttpStatus.notFound).writeTo(request.response);
  }

  /// Runs [setup], builds [routes], and binds the underlying [SarusServer].
  ///
  /// Optional [host] and [port] override the application defaults (for example,
  /// passing `port: 0` in tests). Throws a [StateError] if already running.
  Future<SarusServer> start({Object? host, int? port}) async {
    if (_server != null) {
      throw StateError('Application is already running on port $boundPort.');
    }

    await setup();

    final router = SarusRouter();
    routes(router);
    if (!router.hasRoute('GET', '/health')) {
      router.get('/health', (_) => Response.json({'status': 'ok'}));
    }
    _router = router;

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
    _router = null;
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
