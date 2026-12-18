import 'dart:async';
import 'dart:io';

import 'package:sarus/src/http/http_exception.dart';
import 'package:sarus/src/http/request.dart';
import 'package:sarus/src/http/response.dart';
import 'package:sarus/src/routing/router.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

/// Callback invoked once an HTTP request has been upgraded to a
/// [WebSocketChannel].
///
/// The negotiated subprotocol is passed as `protocol` (or `null` when none was
/// negotiated).
typedef WebSocketConnectionHandler = FutureOr<void> Function(
  WebSocketChannel channel,
  String? protocol,
);

/// Callback invoked once an HTTP connection has been hijacked into a raw
/// [StreamChannel].
typedef HijackHandler = FutureOr<void> Function(
  StreamChannel<List<int>> channel,
);

/// Creates a [RouteHandler] that validates and upgrades incoming HTTP requests
/// to WebSocket connections using `dart:io`'s [WebSocketTransformer].
///
/// Validation behavior (RFC 6455):
/// - Non-`GET` requests throw [MethodNotAllowedException] (`405`,
///   `Allow: GET`).
/// - Requests failing WebSocket handshake validation throw
///   [BadRequestException] (`400`).
/// - When [allowedOrigins] is provided and a request carries an `Origin` header
///   that does not match any entry, throws [ForbiddenException] (`403`).
///   Requests without an `Origin` header (non-browser clients) are permitted.
/// - Negotiates the first client-requested subprotocol also listed in
///   [protocols], passing `null` when none match.
/// - Applies [pingInterval] to the upgraded WebSocket when provided.
///
/// Active upgraded connections are tracked by `SarusServer` and closed with
/// status `1001 Going Away` during server shutdown.
RouteHandler webSocketHandler(
  WebSocketConnectionHandler onConnection, {
  Iterable<String>? protocols,
  Iterable<String>? allowedOrigins,
  Duration? pingInterval,
  CompressionOptions compression = CompressionOptions.compressionOff,
}) {
  final allowedProtocolSet = protocols?.map((p) => p.trim()).toSet();
  final originPolicy = allowedOrigins == null
      ? null
      : _OriginPolicy(allowedOrigins);

  return (Request request) {
    if (request.method != 'GET') {
      throw const MethodNotAllowedException('Method Not Allowed', null, [
        'GET',
      ]);
    }

    if (!_isValidWebSocketHandshake(request)) {
      throw const BadRequestException('Not a valid WebSocket upgrade request.');
    }

    if (originPolicy != null) {
      final origin = request.header('origin');
      if (!originPolicy.isAllowed(origin)) {
        throw const ForbiddenException('Origin not allowed.');
      }
    }

    final selectedProtocol = _negotiateProtocol(request, allowedProtocolSet);

    return Response.webSocket(
      onConnection,
      protocol: selectedProtocol,
      pingInterval: pingInterval,
      compression: compression,
    );
  };
}

bool _isValidWebSocketHandshake(Request request) {
  final raw = request.rawOrNull;
  if (raw != null) {
    if (!WebSocketTransformer.isUpgradeRequest(raw)) {
      return false;
    }
  } else {
    final upgrade = request.header('upgrade')?.toLowerCase();
    final connection = request.header('connection')?.toLowerCase() ?? '';
    final hasUpgradeToken = connection
        .split(',')
        .any((token) => token.trim() == 'upgrade');
    if (upgrade != 'websocket' || !hasUpgradeToken) {
      return false;
    }
  }
  final key = request.header('sec-websocket-key')?.trim();
  final version = request.header('sec-websocket-version')?.trim();
  return key != null && key.isNotEmpty && version == '13';
}

String? _negotiateProtocol(Request request, Set<String>? allowedProtocols) {
  if (allowedProtocols == null || allowedProtocols.isEmpty) {
    return null;
  }
  final values = request.headersAll.entries
      .where((entry) => entry.key.toLowerCase() == 'sec-websocket-protocol')
      .expand((entry) => entry.value);
  for (final header in values) {
    for (final candidate in header.split(',')) {
      final trimmed = candidate.trim();
      if (allowedProtocols.contains(trimmed)) {
        return trimmed;
      }
    }
  }
  return null;
}

final class _OriginPolicy {
  new(Iterable<String> allowedOrigins) {
    for (final raw in allowedOrigins) {
      final trimmed = raw.trim();
      if (trimmed.isEmpty) {
        continue;
      }
      if (trimmed == '*') {
        _allowAll = true;
        return;
      }
      if (trimmed.contains('://')) {
        final uri = Uri.tryParse(trimmed);
        final normalized = uri == null ? null : _normalizeOrigin(uri);
        if (normalized != null) {
          _exactOrigins.add(normalized);
        }
      } else {
        _exactHosts.add(trimmed.toLowerCase());
      }
    }
  }

  bool _allowAll = false;
  final Set<String> _exactOrigins = {};
  final Set<String> _exactHosts = {};

  bool isAllowed(String? rawOrigin) {
    if (_allowAll) {
      return true;
    }
    if (rawOrigin == null || rawOrigin.trim().isEmpty) {
      return true;
    }
    final uri = Uri.tryParse(rawOrigin.trim());
    if (uri == null || uri.scheme.isEmpty || uri.host.isEmpty) {
      return false;
    }
    final normalized = _normalizeOrigin(uri);
    if (normalized != null && _exactOrigins.contains(normalized)) {
      return true;
    }
    return _exactHosts.contains(uri.host.toLowerCase());
  }

  static String? _normalizeOrigin(Uri uri) {
    if (uri.scheme.isEmpty || uri.host.isEmpty) {
      return null;
    }
    final scheme = uri.scheme.toLowerCase();
    final host = uri.host.toLowerCase();
    final defaultPort = switch (scheme) {
      'http' || 'ws' => 80,
      'https' || 'wss' => 443,
      _ => null,
    };
    final effectivePort = uri.hasPort ? uri.port : defaultPort;
    if (effectivePort == null || effectivePort == defaultPort) {
      return '$scheme://$host';
    }
    return '$scheme://$host:$effectivePort';
  }
}
