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

/// A minimal raw HTTP server built directly on `dart:io`'s [HttpServer].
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
  new({
    Object? host,
    this._port = 8080,
    RequestHandler? handler,
    SarusLogger? logger,
  }) : host = host ?? InternetAddress.loopbackIPv4,
       _handler = handler ?? defaultHandler,
       _logger = logger ?? const SarusLogger();

  /// The address or hostname the server binds to when [start] is called.
  final Object host;

  final int _port;
  final RequestHandler _handler;
  final SarusLogger _logger;
  HttpServer? _server;
  StreamSubscription<HttpRequest>? _subscription;

  /// The configured port, or the actual bound port while [isRunning] is `true`.
  int get port => _server?.port ?? _port;

  /// Whether the server is currently bound and listening for requests.
  bool get isRunning => _server != null;

  /// Binds the underlying [HttpServer] and begins handling incoming requests.
  ///
  /// Throws a [StateError] if the server is already running.
  Future<void> start() async {
    if (_server != null) {
      throw StateError('Server is already running on port $port.');
    }

    final server = await HttpServer.bind(host, _port);
    _server = server;
    _subscription = server.listen(_handleRequest);
  }

  /// Stops listening for new requests and closes the underlying [HttpServer].
  ///
  /// When [force] is `true`, active connections are closed immediately instead
  /// of waiting for in-flight requests to finish. Does nothing if the server is
  /// not running.
  Future<void> stop({bool force = false}) async {
    final server = _server;
    if (server == null) {
      return;
    }

    _server = null;
    await _subscription?.cancel();
    _subscription = null;
    await server.close(force: force);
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
