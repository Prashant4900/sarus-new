import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http_parser/http_parser.dart';
import 'package:relic/relic.dart' as relic;
import 'package:sarus/src/http/header_utils.dart';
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
       _relicBody = null,
       _upgrade = null,
       _encoding = utf8,
       _rawHeaders = headers,
       _relicHeaders = null,
       _bodyOmitted = false,
       contentLength = null;

  new _raw({
    required this.statusCode,
    required relic.Headers headers,
    String? stringBody,
    Uint8List? bytes,
    Stream<List<int>>? stream,
    relic.Body? body,
    this._upgrade,
    this._bodyOmitted = false,
    Encoding encoding = utf8,
    this.contentType,
    this.cookies = const [],
    this.bufferOutput = true,
    this.contentLength,
  }) : _stringBody = stringBody,
       _relicBody =
           body ??
           _createBody(
             headers: headers,
             contentType: contentType,
             encoding: encoding,
             stringBody: stringBody,
             bytes: bytes,
             stream: stream,
             contentLength: contentLength,
           ),
       _encoding = encoding,
       _rawHeaders = const {},
       _relicHeaders = headers;

  /// Wraps a Relic HTTP response, sharing its body and headers.
  new fromRelic(relic.Response response)
    : this._raw(
        statusCode: response.statusCode,
        headers: response.headers,
        body: response.body,
        contentType: response.body.bodyType == null
            ? null
            : ContentType.parse(response.body.bodyType!.toHeaderValue()),
        encoding: response.body.bodyType?.encoding ?? utf8,
        contentLength: response.body.contentLength,
      );

  /// Creates a JSON-encoded response with `Content-Type: application/json`.
  factory json(
    Object? data, {
    int statusCode = HttpStatus.ok,
    Map<String, Object> headers = const {},
    List<Cookie> cookies = const [],
  }) {
    return Response._raw(
      statusCode: statusCode,
      headers: buildHeaders(headers),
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
      headers: buildHeaders(headers),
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
      headers: buildHeaders(headers),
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
    final normalized = buildHeaders(headers);
    final resolvedType =
        contentType ??
        (normalized[HttpHeaders.contentTypeHeader] != null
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
      headers: buildHeaders(headers),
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
      headers: buildHeaders(merged),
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
      headers: buildHeaders(headers),
    );
  }

  /// Creates an empty response (defaults to `204 No Content`).
  const new empty({
    this.statusCode = HttpStatus.noContent,
    Map<String, Object> headers = const {},
    this.cookies = const [],
  }) : _stringBody = null,
       _relicBody = null,
       _upgrade = null,
       _encoding = utf8,
       _rawHeaders = headers,
       _relicHeaders = null,
       _bodyOmitted = false,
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
      _runUpgradeCallback(() => onConnection(channel, protocol), onError);
    }

    return Response._raw(
      statusCode: HttpStatus.switchingProtocols,
      headers: buildHeaders(headers),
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
      _runUpgradeCallback(() => onHijack(channel), onError);
    }

    return Response._raw(
      statusCode: statusCode,
      headers: buildHeaders(headers),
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
  final relic.Body? _relicBody;
  final ResponseUpgradeAction? _upgrade;
  final Encoding _encoding;
  final Map<String, Object> _rawHeaders;
  final relic.Headers? _relicHeaders;
  final bool _bodyOmitted;

  relic.Headers get _headerStore => _relicHeaders ?? buildHeaders(_rawHeaders);

  relic.Body get _messageBody =>
      _relicBody ??
      _createBody(
        headers: _headerStore,
        contentType: contentType,
        encoding: _encoding,
        stringBody: _stringBody,
      );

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
    return headerMap(_headerStore);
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

  /// Streams the response body as bytes. Buffered responses can be replayed;
  /// a streamed response can be consumed only once.
  Stream<List<int>> byteStream() {
    final body = _messageBody;
    final buffered = body.bytes;
    return buffered == null
        ? body.read()
        : buffered.isEmpty
        ? const Stream.empty()
        : Stream<List<int>>.value(buffered);
  }

  /// Reads the response body as bytes.
  Future<Uint8List> readAsBytes() async {
    final body = _messageBody;
    final bytes = body.bytes;
    if (bytes == null) return await body.readAll();
    return _stringBody == null ? bytes : Uint8List.fromList(bytes);
  }

  /// Converts an ordinary HTTP response into a Relic response. A buffered
  /// response can be sent again, while a stream retains single consumption.
  /// Connection upgrades remain owned by the current server transport.
  relic.Response toRelic() {
    if (isUpgraded) {
      throw StateError('Connection upgrades use the current server transport.');
    }
    final headers = cookies.isEmpty
        ? _headerStore
        : _headerStore.transform((builder) {
            for (final cookie in cookies) {
              builder.add(relic.HeaderName.setCookie, cookie.toString());
            }
          });
    final body = _messageBody;
    // A HEAD copy carries the length of its original representation even
    // though its public read helpers expose an empty body.
    final bytes = body.bytes;
    final outgoingBody = _bodyOmitted
        ? relic.Body(
            open: () => const Stream.empty(),
            contentLength: contentLength,
            bodyType: body.bodyType,
          )
        : bytes == null
        ? body
        : relic.Body(bytes: bytes, bodyType: body.bodyType);
    return relic.Response(statusCode, headers: headers, body: outgoingBody);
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
    final knownLength = _bodyOmitted
        ? contentLength
        : _messageBody.contentLength;
    return Response._raw(
      statusCode: statusCode,
      headers: _headerStore,
      upgrade: _upgrade,
      bodyOmitted: true,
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
    final mergedHeaders = headers == null || headers.isEmpty
        ? _headerStore
        : _headerStore.transform((builder) {
            for (final entry in headers.entries) {
              final value = entry.value;
              builder[entry.key] = value == null
                  ? null
                  : coerceHeaderValues(value);
            }
          });
    final nextContentType = identical(contentType, _unset)
        ? this.contentType
        : contentType as ContentType?;

    final relic.Body nextBody;
    var nextStringBody = _stringBody;
    var nextLength = contentLength;
    var nextBodyOmitted = _bodyOmitted;
    if (identical(body, _unset)) {
      final currentBody = _messageBody;
      final changesType =
          !identical(contentType, _unset) ||
          (headers?.keys.any(
                (name) => name.toLowerCase() == HttpHeaders.contentTypeHeader,
              ) ??
              false);
      final currentType = currentBody.bodyType;
      final nextType = changesType
          ? _bodyType(mergedHeaders, nextContentType)
          : currentType;
      nextBody = currentType?.toHeaderValue() == nextType?.toHeaderValue()
          ? currentBody
          : _withBodyType(currentBody, nextType);
    } else {
      nextStringBody = null;
      nextLength = null;
      nextBodyOmitted = false;
      Uint8List? bytes;
      Stream<List<int>>? stream;
      switch (body) {
        case null:
          break;
        case final String value:
          nextStringBody = value;
        case final Uint8List value:
          bytes = value;
        case final List<int> value:
          bytes = Uint8List.fromList(value);
        case final Stream<List<int>> value:
          stream = value;
        default:
          throw ArgumentError.value(
            body,
            'body',
            'Expected String, List<int>, Stream<List<int>>, or null.',
          );
      }
      nextBody = _createBody(
        headers: mergedHeaders,
        contentType: nextContentType,
        encoding: _encoding,
        stringBody: nextStringBody,
        bytes: bytes,
        stream: stream,
      );
    }

    return Response._raw(
      statusCode: statusCode ?? this.statusCode,
      headers: mergedHeaders,
      stringBody: nextStringBody,
      body: nextBody,
      upgrade: _upgrade,
      bodyOmitted: nextBodyOmitted,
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

    final headers = _headerStore;
    if (contentType != null &&
        !headers.contains(relic.HeaderName.contentType)) {
      httpResponse.headers.contentType = contentType;
    }

    for (final name in headers.names) {
      httpResponse.headers.removeAll(name.lower);
      for (final value in headers.values(name)) {
        httpResponse.headers.add(name.lower, value);
      }
    }

    if (cookies.isNotEmpty) {
      httpResponse.cookies.addAll(cookies);
    }

    final bodyForbidden =
        statusCode < 200 ||
        statusCode == HttpStatus.noContent ||
        statusCode == HttpStatus.notModified;
    final hasTransferEncoding = headers.contains(
      relic.HeaderName.transferEncoding,
    );

    final body = _messageBody;
    final buffered = body.bytes;
    final knownLength = _bodyOmitted ? contentLength : body.contentLength;
    if (!bodyForbidden && !hasTransferEncoding && knownLength != null) {
      httpResponse.contentLength = knownLength;
    }

    if (!isHeadRequest && !bodyForbidden) {
      if (buffered != null) {
        if (buffered.isNotEmpty) httpResponse.add(buffered);
      } else {
        await httpResponse.addStream(body.read());
      }
    }

    await httpResponse.close();
  }

  static relic.Body _createBody({
    required relic.Headers headers,
    required ContentType? contentType,
    required Encoding encoding,
    String? stringBody,
    Uint8List? bytes,
    Stream<List<int>>? stream,
    int? contentLength,
  }) {
    final type = _bodyType(headers, contentType);
    if (stream != null) {
      return relic.Body(
        stream: stream.map(
          (chunk) => chunk is Uint8List ? chunk : Uint8List.fromList(chunk),
        ),
        contentLength: contentLength,
        bodyType: type,
      );
    }
    return relic.Body(
      bytes:
          bytes ??
          (stringBody == null
              ? Uint8List(0)
              : Uint8List.fromList(encoding.encode(stringBody))),
      bodyType: type,
    );
  }

  static relic.BodyType? _bodyType(
    relic.Headers headers,
    ContentType? contentType,
  ) {
    final type =
        headers.contentType ??
        (contentType == null
            ? null
            : relic.Headers.fromMap({
                HttpHeaders.contentTypeHeader: [contentType.toString()],
              }).contentType);
    return type == null ? null : relic.BodyType.fromContentType(type);
  }

  static relic.Body _withBodyType(relic.Body source, relic.BodyType? type) {
    final bytes = source.bytes;
    return bytes == null
        ? relic.Body(
            open: source.read,
            contentLength: source.contentLength,
            bodyType: type,
          )
        : relic.Body(bytes: bytes, bodyType: type);
  }

  static void _runUpgradeCallback(
    FutureOr<void> Function() action,
    void Function(Object error, StackTrace stackTrace)? onError,
  ) {
    unawaited(
      Future<void>.sync(action)
          .catchError((Object error, StackTrace stackTrace) {
            if (onError != null) {
              onError(error, stackTrace);
            } else {
              Zone.current.handleUncaughtError(error, stackTrace);
            }
          }),
    );
  }
}
