import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:async/async.dart';
import 'package:http_parser/http_parser.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

const Object _unset = Object();

const Set<String> _reservedUpgradeHeaders = {
  'connection',
  'content-length',
  'content-type',
  'sec-websocket-accept',
  'sec-websocket-extensions',
  'sec-websocket-key',
  'sec-websocket-protocol',
  'sec-websocket-version',
  'transfer-encoding',
  'upgrade',
};

/// Callback invoked by [Response.performUpgrade] to take ownership of an
/// incoming [HttpRequest] for WebSocket upgrades or raw socket hijacking.
typedef ResponseUpgradeAction = Future<void> Function(
  HttpRequest rawRequest, {
  required Map<String, List<String>> headers,
  void Function(WebSocket socket)? onWebSocket,
  void Function(Socket socket)? onSocket,
  void Function(Object error, StackTrace stackTrace)? onError,
});

/// An HTTP response returned by route handlers and middlewares.
///
/// Supports string, JSON, HTML, byte array, streamed, and redirect responses,
/// multi-value headers, cookies, `copyWith` cloning, and automatic `HEAD`
/// body omission.
class Response {
  /// Creates a [Response] with an optional string [body], [statusCode],
  /// [headers], [contentType], [cookies], and [bufferOutput].
  const new({
    this.statusCode = HttpStatus.ok,
    String? body,
    Map<String, Object> headers = const {},
    this.contentType,
    this.cookies = const [],
    this.bufferOutput = true,
  }) : _stringBody = body,
       _bytes = null,
       _stream = null,
       _upgrade = null,
       _encoding = utf8,
       _rawHeaders = headers,
       _normalizedHeaders = null,
       contentLength = null;

  const new _raw({
    required this.statusCode,
    required Map<String, List<String>> headers,
    this._stringBody,
    this._bytes,
    this._stream,
    this._upgrade,
    this._encoding = utf8,
    this.contentType,
    this.cookies = const [],
    this.bufferOutput = true,
    this.contentLength,
  }) : _rawHeaders = const {},
       _normalizedHeaders = headers;

  /// Creates a JSON-encoded response with `Content-Type: application/json`.
  factory json(
    Object? data, {
    int statusCode = HttpStatus.ok,
    Map<String, Object> headers = const {},
    List<Cookie> cookies = const [],
  }) {
    return Response._raw(
      statusCode: statusCode,
      headers: _normalizeHeaders(headers),
      stringBody: jsonEncode(data),
      contentType: ContentType.json,
      cookies: List.unmodifiable(cookies),
    );
  }

  /// Creates a plain-text response with `Content-Type: text/plain`.
  factory text(
    String text, {
    int statusCode = HttpStatus.ok,
    Map<String, Object> headers = const {},
    Encoding encoding = utf8,
    List<Cookie> cookies = const [],
  }) {
    return Response._raw(
      statusCode: statusCode,
      headers: _normalizeHeaders(headers),
      stringBody: text,
      encoding: encoding,
      contentType: ContentType('text', 'plain', charset: encoding.name),
      cookies: List.unmodifiable(cookies),
    );
  }

  /// Creates an HTML response with `Content-Type: text/html`.
  factory html(
    String html, {
    int statusCode = HttpStatus.ok,
    Map<String, Object> headers = const {},
    Encoding encoding = utf8,
    List<Cookie> cookies = const [],
  }) {
    return Response._raw(
      statusCode: statusCode,
      headers: _normalizeHeaders(headers),
      stringBody: html,
      encoding: encoding,
      contentType: ContentType('text', 'html', charset: encoding.name),
      cookies: List.unmodifiable(cookies),
    );
  }

  /// Creates a response backed by raw binary [bytes].
  ///
  /// Defaults [contentType] to `application/octet-stream` unless a
  /// `Content-Type` header is already set in [headers] or [contentType] is
  /// supplied.
  factory bytes(
    List<int> bytes, {
    int statusCode = HttpStatus.ok,
    Map<String, Object> headers = const {},
    ContentType? contentType,
    List<Cookie> cookies = const [],
  }) {
    final normalized = _normalizeHeaders(headers);
    final resolvedType =
        contentType ??
        (_hasHeader(normalized, HttpHeaders.contentTypeHeader)
            ? null
            : ContentType.binary);
    return Response._raw(
      statusCode: statusCode,
      headers: normalized,
      bytes: Uint8List.fromList(bytes),
      contentType: resolvedType,
      cookies: List.unmodifiable(cookies),
    );
  }

  /// Creates a streamed response from a [Stream] of byte chunks.
  ///
  /// Set [bufferOutput] to `false` when streaming Server-Sent Events (SSE) or
  /// low-latency chunks directly over the wire.
  factory stream(
    Stream<List<int>> stream, {
    int statusCode = HttpStatus.ok,
    Map<String, Object> headers = const {},
    ContentType? contentType,
    int? contentLength,
    bool bufferOutput = true,
    List<Cookie> cookies = const [],
  }) {
    return Response._raw(
      statusCode: statusCode,
      headers: _normalizeHeaders(headers),
      stream: stream,
      contentType: contentType,
      contentLength: contentLength,
      bufferOutput: bufferOutput,
      cookies: List.unmodifiable(cookies),
    );
  }

  /// Creates a redirect response (`302 Found` by default) to [location].
  factory redirect(
    String location, {
    int statusCode = HttpStatus.found,
    Map<String, Object> headers = const {},
    String? body,
    List<Cookie> cookies = const [],
  }) {
    final merged = <String, Object>{
      ...headers,
      HttpHeaders.locationHeader: location,
    };
    return Response._raw(
      statusCode: statusCode,
      headers: _normalizeHeaders(merged),
      stringBody: body,
      cookies: List.unmodifiable(cookies),
    );
  }

  /// Creates a `301 Moved Permanently` redirect response to [location].
  factory movedPermanently(
    String location, {
    Map<String, Object> headers = const {},
    String? body,
    List<Cookie> cookies = const [],
  }) {
    return Response.redirect(
      location,
      statusCode: HttpStatus.movedPermanently,
      headers: headers,
      body: body,
      cookies: cookies,
    );
  }

  /// Creates a JSON `404 Not Found` response.
  factory notFound({
    String message = 'Not Found',
    Map<String, Object> headers = const {},
  }) {
    return Response.json(
      {'error': message},
      statusCode: HttpStatus.notFound,
      headers: headers,
    );
  }

  /// Creates an empty `204 No Content` response.
  factory noContent({Map<String, Object> headers = const {}}) {
    return Response._raw(
      statusCode: HttpStatus.noContent,
      headers: _normalizeHeaders(headers),
    );
  }

  /// Creates an empty response (defaults to `204 No Content`).
  const new empty({
    this.statusCode = HttpStatus.noContent,
    Map<String, Object> headers = const {},
    this.cookies = const [],
  }) : _stringBody = null,
       _bytes = null,
       _stream = null,
       _upgrade = null,
       _encoding = utf8,
       _rawHeaders = headers,
       _normalizedHeaders = null,
       contentType = null,
       bufferOutput = true,
       contentLength = null;

  /// Creates an upgraded `101 Switching Protocols` response that upgrades the
  /// underlying `dart:io` connection via [WebSocketTransformer.upgrade] and
  /// wraps it in a [WebSocketChannel] (`IOWebSocketChannel`).
  ///
  /// The negotiated subprotocol is passed to [onConnection] (or `null` if none
  /// was negotiated). Active sockets are registered with `SarusServer` for
  /// graceful shutdown when `onWebSocket` is provided by the server runtime.
  factory webSocket(
    FutureOr<void> Function(WebSocketChannel channel, String? protocol)
    onConnection, {
    String? protocol,
    Duration? pingInterval,
    CompressionOptions compression = CompressionOptions.compressionOff,
    Map<String, Object> headers = const {},
  }) {
    Future<void> upgrade(
      HttpRequest rawRequest, {
      required Map<String, List<String>> headers,
      void Function(WebSocket socket)? onWebSocket,
      void Function(Socket socket)? onSocket,
      void Function(Object error, StackTrace stackTrace)? onError,
    }) async {
      headers.forEach((name, values) {
        if (_reservedUpgradeHeaders.contains(name.toLowerCase())) {
          return;
        }
        rawRequest.response.headers.removeAll(name);
        for (final value in values) {
          rawRequest.response.headers.add(name, value);
        }
      });

      final socket = await WebSocketTransformer.upgrade(
        rawRequest,
        protocolSelector: protocol == null ? null : (_) => protocol,
        compression: compression,
      );
      if (pingInterval != null) {
        socket.pingInterval = pingInterval;
      }
      onWebSocket?.call(socket);
      final channel = IOWebSocketChannel(socket);
      unawaited(
        Future<void>.sync(() => onConnection(channel, protocol))
            .catchError((Object error, StackTrace stackTrace) {
              if (onError != null) {
                onError(error, stackTrace);
              } else {
                Zone.current.handleUncaughtError(error, stackTrace);
              }
            }),
      );
    }

    return Response._raw(
      statusCode: HttpStatus.switchingProtocols,
      headers: _normalizeHeaders(headers),
      upgrade: upgrade,
    );
  }

  /// Creates an upgraded response that detaches the raw TCP socket via
  /// `rawRequest.response.detachSocket(writeHeaders: false)` and transfers
  /// ownership to [onHijack] as a [StreamChannel].
  factory hijack(
    FutureOr<void> Function(StreamChannel<List<int>> channel) onHijack, {
    int statusCode = HttpStatus.switchingProtocols,
    Map<String, Object> headers = const {},
  }) {
    Future<void> upgrade(
      HttpRequest rawRequest, {
      required Map<String, List<String>> headers,
      void Function(WebSocket socket)? onWebSocket,
      void Function(Socket socket)? onSocket,
      void Function(Object error, StackTrace stackTrace)? onError,
    }) async {
      final socket = await rawRequest.response.detachSocket(
        writeHeaders: false,
      );
      onSocket?.call(socket);
      final channel = StreamChannel<List<int>>(socket, socket);
      unawaited(
        Future<void>.sync(() => onHijack(channel))
            .catchError((Object error, StackTrace stackTrace) {
              if (onError != null) {
                onError(error, stackTrace);
              } else {
                Zone.current.handleUncaughtError(error, stackTrace);
              }
            }),
      );
    }

    return Response._raw(
      statusCode: statusCode,
      headers: _normalizeHeaders(headers),
      upgrade: upgrade,
    );
  }

  /// HTTP status code for the response.
  final int statusCode;

  /// Optional `Content-Type` header value.
  final ContentType? contentType;

  /// Cookies written via `Set-Cookie` when sending the response.
  final List<Cookie> cookies;

  /// Whether `dart:io`'s [HttpResponse.bufferOutput] is enabled.
  final bool bufferOutput;

  /// Optional explicit byte length for streamed responses.
  final int? contentLength;

  final String? _stringBody;
  final Uint8List? _bytes;
  final Stream<List<int>>? _stream;
  final ResponseUpgradeAction? _upgrade;
  final Encoding _encoding;
  final Map<String, Object> _rawHeaders;
  final Map<String, List<String>>? _normalizedHeaders;

  /// Whether this response upgrades or hijacks the underlying connection
  /// instead of writing a standard HTTP body via [writeTo].
  bool get isUpgraded => _upgrade != null;

  /// Executes the upgrade or hijack action attached to this response.
  ///
  /// Throws a [StateError] if [isUpgraded] is `false`.
  Future<void> performUpgrade(
    HttpRequest rawRequest, {
    void Function(WebSocket socket)? onWebSocket,
    void Function(Socket socket)? onSocket,
    void Function(Object error, StackTrace stackTrace)? onError,
  }) async {
    final upgrade = _upgrade;
    if (upgrade == null) {
      throw StateError('Response does not represent a connection upgrade.');
    }
    await upgrade(
      rawRequest,
      headers: headersAll,
      onWebSocket: onWebSocket,
      onSocket: onSocket,
      onError: onError,
    );
  }

  /// Original string body when constructed from string/JSON/text/HTML, or `null`.
  String? get body => _stringBody;

  /// Multi-value response headers keyed by header name (case-insensitive lookup
  /// is preserved when merging via [copyWith]).
  Map<String, List<String>> get headersAll {
    return _normalizedHeaders ?? _normalizeHeaders(_rawHeaders);
  }

  /// Flattened case-insensitive view of response headers (`values.join(', ')`).
  Map<String, String> get headers {
    final flat = CaseInsensitiveMap<String>();
    headersAll.forEach((key, values) {
      if (values.isNotEmpty) {
        flat[key] = values.join(', ');
      }
    });
    return UnmodifiableMapView(flat);
  }

  /// Streams the response body as bytes.
  ///
  /// For non-stream responses, emits a single chunk when a body is present.
  Stream<List<int>> byteStream() {
    final stream = _stream;
    if (stream != null) {
      return stream;
    }
    final bytes = _encodedBytes();
    if (bytes == null || bytes.isEmpty) {
      return const Stream.empty();
    }
    return Stream<List<int>>.value(bytes);
  }

  /// Reads the response body as bytes.
  Future<Uint8List> readAsBytes() async {
    final buffered = _encodedBytes();
    if (buffered != null) {
      return buffered;
    }
    final stream = _stream;
    if (stream == null) {
      return Uint8List(0);
    }
    return await collectBytes(stream);
  }

  /// Decodes the response body as a string using [encoding].
  Future<String> readAsString({Encoding? encoding}) async {
    if (_stringBody != null && (encoding == null || encoding == _encoding)) {
      return _stringBody;
    }
    final bytes = await readAsBytes();
    return (encoding ?? _encoding).decode(bytes);
  }

  /// Decodes the response body as JSON using [encoding].
  ///
  /// Throws a [FormatException] when the body is empty or invalid JSON.
  Future<Object?> readAsJson({Encoding? encoding}) async {
    return jsonDecode(await readAsString(encoding: encoding));
  }

  /// Returns a copy of this response with no message body while preserving
  /// headers, [contentType], and known [contentLength] (used for `HEAD`
  /// responses).
  Response withoutBody() {
    final knownLength = _encodedBytes()?.length ?? contentLength;
    return Response._raw(
      statusCode: statusCode,
      headers: headersAll,
      upgrade: _upgrade,
      encoding: _encoding,
      contentType: contentType,
      cookies: cookies,
      bufferOutput: bufferOutput,
      contentLength: knownLength,
    );
  }

  /// Returns a copy of this response with overridden fields.
  ///
  /// Keys in [headers] merge case-insensitively: passing `null` removes an
  /// existing header, passing a `String` replaces it, and passing an
  /// `Iterable<String>` sets multiple values.
  Response copyWith({
    int? statusCode,
    Map<String, Object?>? headers,
    Object? body = _unset,
    Object? contentType = _unset,
    bool? bufferOutput,
    List<Cookie>? cookies,
  }) {
    final mergedHeaders = _mergeHeaders(headersAll, headers);

    var nextStringBody = _stringBody;
    var nextBytes = _bytes;
    var nextStream = _stream;
    var nextLength = contentLength;

    if (!identical(body, _unset)) {
      nextStringBody = null;
      nextBytes = null;
      nextStream = null;
      nextLength = null;
      switch (body) {
        case null:
          break;
        case final String text:
          nextStringBody = text;
        case final Uint8List data:
          nextBytes = data;
        case final List<int> data:
          nextBytes = Uint8List.fromList(data);
        case final Stream<List<int>> stream:
          nextStream = stream;
        default:
          throw ArgumentError.value(
            body,
            'body',
            'Expected String, List<int>, Stream<List<int>>, or null.',
          );
      }
    }

    final nextContentType = identical(contentType, _unset)
        ? this.contentType
        : contentType as ContentType?;

    return Response._raw(
      statusCode: statusCode ?? this.statusCode,
      headers: mergedHeaders,
      stringBody: nextStringBody,
      bytes: nextBytes,
      stream: nextStream,
      upgrade: _upgrade,
      encoding: _encoding,
      contentType: nextContentType,
      cookies: cookies == null ? this.cookies : List.unmodifiable(cookies),
      bufferOutput: bufferOutput ?? this.bufferOutput,
      contentLength: nextLength,
    );
  }

  /// Writes this response to [httpResponse] and closes it.
  ///
  /// When [isHeadRequest] is `true`, headers and known `Content-Length` are
  /// written without a message body.
  Future<void> writeTo(
    HttpResponse httpResponse, {
    bool isHeadRequest = false,
  }) async {
    httpResponse
      ..statusCode = statusCode
      ..bufferOutput = bufferOutput;

    final allHeaders = headersAll;
    if (contentType != null &&
        !_hasHeader(allHeaders, HttpHeaders.contentTypeHeader)) {
      httpResponse.headers.contentType = contentType;
    }

    allHeaders.forEach((name, values) {
      httpResponse.headers.removeAll(name);
      for (final value in values) {
        httpResponse.headers.add(name, value);
      }
    });

    if (cookies.isNotEmpty) {
      httpResponse.cookies.addAll(cookies);
    }

    final bodyForbidden =
        statusCode < 200 ||
        statusCode == HttpStatus.noContent ||
        statusCode == HttpStatus.notModified;
    final hasTransferEncoding = _hasHeader(
      allHeaders,
      HttpHeaders.transferEncodingHeader,
    );

    final buffered = _encodedBytes();
    final knownLength = buffered?.length ?? contentLength;
    if (!bodyForbidden && !hasTransferEncoding && knownLength != null) {
      httpResponse.contentLength = knownLength;
    }

    if (!isHeadRequest && !bodyForbidden) {
      if (buffered != null && buffered.isNotEmpty) {
        httpResponse.add(buffered);
      } else if (_stream != null) {
        await httpResponse.addStream(_stream);
      }
    }

    await httpResponse.close();
  }

  Uint8List? _encodedBytes() {
    if (_bytes != null) {
      return _bytes;
    }
    if (_stringBody != null) {
      return Uint8List.fromList(_encoding.encode(_stringBody));
    }
    return null;
  }

  static bool _hasHeader(Map<String, List<String>> headers, String name) {
    return headers.containsKey(name) ||
        headers.keys.any((key) => key.toLowerCase() == name.toLowerCase());
  }

  static Map<String, List<String>> _normalizeHeaders(Map<String, Object> raw) {
    if (raw.isEmpty) {
      return const {};
    }
    final result = CaseInsensitiveMap<List<String>>();
    raw.forEach((key, value) {
      result[key] = _coerceHeaderValues(value);
    });
    return UnmodifiableMapView(result);
  }

  static Map<String, List<String>> _mergeHeaders(
    Map<String, List<String>> existing,
    Map<String, Object?>? updates,
  ) {
    if (updates == null || updates.isEmpty) {
      return existing;
    }
    final result = CaseInsensitiveMap<List<String>>();
    existing.forEach((key, values) {
      result[key] = List.unmodifiable(values);
    });
    updates.forEach((key, value) {
      result.remove(key);
      if (value != null) {
        result[key] = _coerceHeaderValues(value);
      }
    });
    return UnmodifiableMapView(result);
  }

  static List<String> _coerceHeaderValues(Object value) {
    if (value is Iterable<String>) {
      return List.unmodifiable(value);
    }
    if (value is Iterable<Object?>) {
      return List.unmodifiable(value.map((item) => '$item'));
    }
    return List.unmodifiable(['$value']);
  }
}
