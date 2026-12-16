import 'dart:async';
import 'dart:io';

import 'package:sarus/src/server.dart';

/// Base class for a Sarus backend application.
///
/// Subclass [SarusApplication] inside `lib/` to configure dependencies in
/// [setup] and handle requests in [handleRequest]. Low-level server binding
/// and lifecycle management are handled automatically.
abstract class SarusApplication {
  SarusServer? _server;

  /// The default address or hostname to bind when `HOST` is not set.
  Object get host => InternetAddress.anyIPv4;

  /// The default port to listen on when `PORT` is not set.
  int get port => 8080;

  /// Whether the application server is currently running.
  bool get isRunning => _server?.isRunning ?? false;

  /// The active bound port while [isRunning] is `true`, or [port] otherwise.
  int get boundPort => _server?.port ?? port;

  /// Initializes application dependencies before the server starts listening.
  FutureOr<void> setup() {}

  /// Handles an incoming [HttpRequest].
  ///
  /// Defaults to [SarusServer.defaultHandler] until overridden.
  FutureOr<void> handleRequest(HttpRequest request) {
    return SarusServer.defaultHandler(request);
  }

  /// Runs [setup] and binds the underlying [SarusServer].
  ///
  /// Optional [host] and [port] override the application defaults (for example,
  /// passing `port: 0` in tests). Throws a [StateError] if already running.
  Future<SarusServer> start({Object? host, int? port}) async {
    if (_server != null) {
      throw StateError('Application is already running on port $boundPort.');
    }

    await setup();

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
