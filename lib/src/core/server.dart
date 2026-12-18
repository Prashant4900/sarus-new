import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:sarus/src/logging/sarus_logger.dart';

/// A callback that processes an incoming raw [HttpRequest].
///
/// Handlers are responsible for writing the response status, headers, and body,
/// and closing `request.response`. Uncaught errors are caught by [SarusServer]
/// and answered with `500 Internal Server Error` when possible.
typedef RequestHandler = FutureOr<void> Function(HttpRequest request);

/// A minimal raw HTTP/HTTPS server built directly on `dart:io`'s [HttpServer].
///
/// By default, [SarusServer] binds to [InternetAddress.loopbackIPv4] on port
/// `8080` and responds to `GET /` and `GET /health`. Supply a custom `handler`
/// to [SarusServer.new] to take full control over request routing and response
/// generation.
class SarusServer {
  /// Creates a [SarusServer] bound to [host] and [port].
  ///
  /// Defaults [host] to [InternetAddress.loopbackIPv4] and [port] to `8080`.
  /// Pass `port: 0` to let the operating system assign an ephemeral port.
  /// Provide [securityContext] to serve HTTPS via [HttpServer.bindSecure], and
  /// set [shared] to `true` for multi-isolate binding.
  new({
    Object? host,
    this._port = 8080,
    RequestHandler? handler,
    SarusLogger? logger,
    this.securityContext,
    this.shared = false,
    this.backlog = 0,
    this.idleTimeout,
    this.autoCompress = false,
    this.poweredByHeader,
  }) : host = host ?? InternetAddress.loopbackIPv4,
       _handler = handler ?? defaultHandler,
       _logger = logger ?? const SarusLogger();

  /// The address or hostname the server binds to when [start] is called.
  final Object host;

  /// Optional TLS context enabling HTTPS via [HttpServer.bindSecure].
  final SecurityContext? securityContext;

  /// Whether multiple isolates/servers may bind to the same address and port.
  final bool shared;

  /// OS socket accept queue backlog (`0` uses the platform default).
  final int backlog;

  /// Optional connection idle timeout applied to the underlying [HttpServer].
  final Duration? idleTimeout;

  /// Whether automatic gzip response compression is enabled.
  final bool autoCompress;

  /// Optional `X-Powered-By` default response header (`null` omits it).
  final String? poweredByHeader;

  final int _port;
  final RequestHandler _handler;
  final SarusLogger _logger;
  HttpServer? _server;
  StreamSubscription<HttpRequest>? _subscription;
  final Set<WebSocket> _webSockets = {};
  final Set<Socket> _hijackedSockets = {};

  /// Number of active upgraded WebSocket connections tracked by this server.
  int get activeWebSocketCount => _webSockets.length;

  /// Number of active hijacked raw TCP sockets tracked by this server.
  int get activeHijackedSocketCount => _hijackedSockets.length;

  /// Registers an upgraded [WebSocket] so [stop] sends a `1001 Going Away`
  /// close frame during shutdown.
  void trackWebSocket(WebSocket socket) {
    _track(_webSockets, socket, socket.done);
  }

  /// Registers a hijacked raw [Socket] so [stop] closes (or destroys) it during
  /// shutdown.
  void trackSocket(Socket socket) {
    _track(_hijackedSockets, socket, socket.done);
  }

  static void _track<T>(Set<T> set, T item, Future<dynamic> done) {
    if (set.add(item)) {
      unawaited(_ignoreErrors(done).whenComplete(() => set.remove(item)));
    }
  }

  /// The configured port, or the actual bound port while [isRunning] is `true`.
  int get port => _server?.port ?? _port;

  /// Whether the server is currently bound and listening for requests.
  bool get isRunning => _server != null;

  /// Whether this server is configured to serve HTTPS.
  bool get isSecure => securityContext != null;

  /// Canonical URL for this server (uses `localhost` for loopback bindings
  /// and brackets IPv6 addresses).
  Uri get url {
    final scheme = isSecure ? 'https' : 'http';
    final server = _server;
    if (server != null) {
      final address = server.address;
      if (address.isLoopback) {
        return Uri(scheme: scheme, host: 'localhost', port: server.port);
      }
      if (address.type == InternetAddressType.IPv6) {
        return Uri(
          scheme: scheme,
          host: '[${address.address}]',
          port: server.port,
        );
      }
      return Uri(scheme: scheme, host: address.address, port: server.port);
    }
    return Uri(scheme: scheme, host: '$host', port: _port);
  }

  /// Active connection counters while [isRunning] is `true`, or `null`.
  HttpConnectionsInfo? connectionsInfo() => _server?.connectionsInfo();

  /// Binds the underlying [HttpServer] and begins handling incoming requests
  /// inside a guarded zone so stray async errors do not crash the process.
  ///
  /// Throws a [StateError] if the server is already running.
  Future<void> start() async {
    if (_server != null) {
      throw StateError('Server is already running on port $port.');
    }

    final tls = securityContext;
    final server =
        (tls == null
              ? await HttpServer.bind(
                  host,
                  _port,
                  backlog: backlog,
                  shared: shared,
                )
              : await HttpServer.bindSecure(
                  host,
                  _port,
                  tls,
                  backlog: backlog,
                  shared: shared,
                ))
          ..autoCompress = autoCompress
          ..idleTimeout = idleTimeout;
    final poweredBy = poweredByHeader;
    if (poweredBy != null && poweredBy.isNotEmpty) {
      server.defaultResponseHeaders.set('X-Powered-By', poweredBy);
    }

    _server = server;
    runZonedGuarded(
      () {
        _subscription = server.listen(
          _handleRequest,
          onError: (Object error, StackTrace stackTrace) {
            _logger.error('Server stream error', error, stackTrace);
          },
        );
      },
      (error, stackTrace) {
        _logger.error('Asynchronous server error', error, stackTrace);
      },
    );
  }

  /// Stops listening for new requests, closes tracked WebSockets and hijacked
  /// sockets, and shuts down the underlying [HttpServer].
  ///
  /// When [force] is `true`, active connections and hijacked sockets are closed
  /// immediately. When [grace] is provided and `force` is `false`, waits up to
  /// [grace] for in-flight connections and close handshakes to finish before
  /// forcing closure.
  Future<void> stop({bool force = false, Duration? grace}) async {
    final server = _server;
    if (server == null) {
      return;
    }

    _server = null;
    await _subscription?.cancel();
    _subscription = null;

    if (force) {
      await _forceCloseConnections(server);
      return;
    }

    final closeAll = _gracefulCloseConnections(server);
    if (grace == null) {
      await closeAll;
      return;
    }

    try {
      await closeAll.timeout(grace);
    } on TimeoutException {
      await _forceCloseConnections(server);
    }
  }

  Future<void> _gracefulCloseConnections(HttpServer server) async {
    final pending = <Future<void>>[
      for (final ws in _webSockets.toList())
        _ignoreErrors(
          ws.close(WebSocketStatus.goingAway, 'Server shutting down'),
        ),
      for (final socket in _hijackedSockets.toList())
        _ignoreErrors(socket.close()),
      _ignoreErrors(server.close()),
    ];
    await Future.wait(pending);
  }

  Future<void> _forceCloseConnections(HttpServer server) async {
    // dart:io's WebSocket API does not expose raw socket destroy(), so send a
    // best-effort 1001 close frame without blocking forced shutdown.
    for (final ws in _webSockets.toList()) {
      unawaited(
        _ignoreErrors(
          ws.close(WebSocketStatus.goingAway, 'Server shutting down'),
        ),
      );
    }
    for (final socket in _hijackedSockets.toList()) {
      try {
        socket.destroy();
      } on Object {
        // Socket may already be destroyed.
      }
    }
    await server.close(force: true);
  }

  static Future<void> _ignoreErrors(Future<dynamic> future) {
    return future.then<void>((_) {}, onError: (_) {});
  }

  Future<void> _handleRequest(HttpRequest request) async {
    try {
      await _handler(request);
    } on Object catch (error, stackTrace) {
      _logger.error(
        'Unhandled error handling ${request.method} ${request.uri}',
        error,
        stackTrace,
      );

      try {
        request.response
          ..statusCode = HttpStatus.internalServerError
          ..headers.contentType = ContentType.json
          ..write(jsonEncode({'error': 'Internal Server Error'}));
        await request.response.close();
      } on Object {
        // Response may already be closed or partially written.
      }
    }
  }

  /// Default fallback handler responding to `GET /`, `GET /health`, and `404`.
  static Future<void> defaultHandler(HttpRequest request) async {
    final path = request.uri.path;
    final method = request.method;

    if (method == 'GET' && path == '/') {
      request.response
        ..statusCode = HttpStatus.ok
        ..headers.contentType = ContentType.text
        ..write('Hello from Sarus!');
    } else if (method == 'GET' && path == '/health') {
      request.response
        ..statusCode = HttpStatus.ok
        ..headers.contentType = ContentType.json
        ..write(jsonEncode({'status': 'ok'}));
    } else {
      request.response
        ..statusCode = HttpStatus.notFound
        ..headers.contentType = ContentType.json
        ..write(jsonEncode({'error': 'Not Found'}));
    }

    await request.response.close();
  }
}
