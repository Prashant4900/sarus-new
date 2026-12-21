import 'dart:async';
import 'dart:convert';
import 'dart:io' hide HttpException;
import 'dart:io' as io show HttpException;
import 'dart:typed_data';

import 'package:http_parser/http_parser.dart';
import 'package:relic/relic.dart' as relic;
import 'package:sarus/src/http/form_data.dart';
import 'package:sarus/src/http/header_utils.dart';
import 'package:sarus/src/http/http_exception.dart';

const Object _unset = Object();
final _whitespace = RegExp(r'\s+');

/// Relic-backed wrapper around an incoming HTTP request or an in-memory
/// [Request.test], providing route params, query helpers,
/// size-limited & race-safe cached body decoding, form/multipart parsing,
/// cookies, auth header helpers, and typed request-scoped locals.
class Request {
  /// Creates a [Request] wrapping [raw] with matched route [params], optional
  /// [locals], and optional [maxBodyBytes] limit (`null` disables the cap).
  new(
    HttpRequest raw, {
    Map<String, String> params = const {},
    List<String>? remaining,
    Map<Type, Object>? locals,
    int? maxBodyBytes = defaultMaxBodyBytes,
    Uri? uriOverride,
    String? methodOverride,
    Map<String, List<String>>? headersOverride,
    Uint8List? preloadedBytes,
  }) : this._(
         raw: raw,
         params: params,
         remaining: remaining,
         locals: locals,
         maxBodyBytes: maxBodyBytes,
         hasExplicitMaxBodyBytes: maxBodyBytes != defaultMaxBodyBytes,
         uri: uriOverride ?? raw.uri,
         method: methodOverride ?? raw.method,
         headers: headersOverride == null
             ? _headersFromHttpRequest(raw)
             : relic.Headers.fromMap(headersOverride),
         body: _RequestBody(
           preloadedBytes == null
               ? relic.Body(
                   open: () => raw,
                   contentLength: raw.contentLength < 0
                       ? null
                       : raw.contentLength,
                 )
               : relic.Body(bytes: preloadedBytes),
         ),
       );

  /// Wraps a Relic request without reading or copying its incoming body.
  ///
  /// Route registration supplies [params] and [remaining] when appropriate.
  new fromRelic(
    relic.Request request, {
    Map<String, String> params = const {},
    List<String>? remaining,
    int? maxBodyBytes = defaultMaxBodyBytes,
  }) : this._(
         relicRequest: request,
         params: params,
         remaining: remaining,
         maxBodyBytes: maxBodyBytes,
         hasExplicitMaxBodyBytes: maxBodyBytes != defaultMaxBodyBytes,
         uri: request.url,
         method: request.method.value,
         headers: _headersFromRelic(request),
         body: _RequestBody(request.body),
       );

  /// Creates an in-memory [Request] for testing handlers, controllers,
  /// endpoints, and middlewares without opening a TCP socket.
  ///
  /// Supply [path] (including optional query parameters such as `'/users?a=1'`)
  /// or [uri], plus optional [method], [headers], [body] (`String` or
  /// `List<int>`), [json] (automatically JSON-encoded with
  /// `application/json; charset=utf-8` unless `Content-Type` is provided),
  /// [params], [remaining], [locals], and [maxBodyBytes].
  factory test({
    String method = 'GET',
    String path = '/',
    Uri? uri,
    Map<String, Object>? headers,
    Object? body,
    Object? json,
    Map<String, String> params = const {},
    List<String>? remaining,
    Map<Type, Object>? locals,
    Object? maxBodyBytes = _unset,
  }) {
    if (body != null && json != null) {
      throw ArgumentError('Pass either body or json, not both.');
    }

    final normalizedMethod = method.trim().toUpperCase();
    if (normalizedMethod.isEmpty) {
      throw ArgumentError.value(method, 'method', 'Method cannot be empty.');
    }

    final resolvedUri = uri ?? parseTestUri(path);
    final normalizedHeaders = CaseInsensitiveMap<List<String>>();
    headers?.forEach((key, value) {
      normalizedHeaders[key] = coerceHeaderValues(value);
    });

    final Uint8List preloadedBytes;
    if (json != null) {
      preloadedBytes = Uint8List.fromList(utf8.encode(jsonEncode(json)));
      if (!normalizedHeaders.containsKey(HttpHeaders.contentTypeHeader)) {
        normalizedHeaders[HttpHeaders.contentTypeHeader] = List.unmodifiable([
          ContentType.json.toString(),
        ]);
      }
    } else if (body == null) {
      preloadedBytes = Uint8List(0);
    } else if (body is Uint8List) {
      preloadedBytes = body;
    } else if (body is List<int>) {
      preloadedBytes = Uint8List.fromList(body);
    } else if (body is String) {
      preloadedBytes = Uint8List.fromList(utf8.encode(body));
    } else {
      throw ArgumentError.value(
        body,
        'body',
        'Expected String, List<int>, or null. Pass json for JSON payloads.',
      );
    }

    final (hasCustomLimit, resolvedMaxBodyBytes) = _resolveMaxBodyBytes(
      maxBodyBytes,
      fallback: defaultMaxBodyBytes,
    );

    return Request._(
      params: params,
      remaining: remaining,
      locals: locals,
      maxBodyBytes: resolvedMaxBodyBytes,
      hasExplicitMaxBodyBytes: hasCustomLimit,
      uri: resolvedUri,
      method: normalizedMethod,
      headers: relic.Headers.fromMap(normalizedHeaders),
      body: _RequestBody(relic.Body(bytes: preloadedBytes)),
    );
  }

  new _({
    required this.uri,
    required String method,
    required this._headers,
    required this._body,
    this._raw,
    this._relicRequest,
    Map<String, String> params = const {},
    List<String>? remaining,
    Map<Type, Object>? locals,
    this.maxBodyBytes = defaultMaxBodyBytes,
    this.hasExplicitMaxBodyBytes = false,
  }) : method = method.toUpperCase(),
       params = Map.unmodifiable(params),
       _remaining = remaining == null ? null : List.unmodifiable(remaining),
       _locals = locals ?? {};

  static relic.Headers _headersFromRelic(relic.Request request) {
    final type = request.body.bodyType;
    if (type == null ||
        request.headers.contains(relic.HeaderName.contentType)) {
      return request.headers;
    }
    return request.headers.transform((headers) {
      headers[relic.HeaderName.contentType] = [type.toHeaderValue()];
    });
  }

  static relic.Headers _headersFromHttpRequest(HttpRequest request) {
    final headers = <String, List<String>>{};
    request.headers.forEach((name, values) => headers[name] = values);
    return relic.Headers.fromMap(headers);
  }

  /// Parses a relative path or full URL string for [Request.test].
  static Uri parseTestUri(String path) {
    final trimmed = path.trim();
    if (trimmed.isEmpty) {
      return Uri(path: '/');
    }
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return Uri.parse(trimmed);
    }
    return Uri.parse(trimmed.startsWith('/') ? trimmed : '/$trimmed');
  }

  static (bool, int?) _resolveMaxBodyBytes(
    Object? rawLimit, {
    required int? fallback,
  }) {
    if (identical(rawLimit, _unset)) {
      return (false, fallback);
    }
    if (rawLimit is int?) {
      return (true, rawLimit);
    }
    throw ArgumentError.value(
      rawLimit,
      'maxBodyBytes',
      'Expected int or null.',
    );
  }

  /// Default maximum request body size (`10 MB`).
  static const int defaultMaxBodyBytes = 10 * 1024 * 1024;

  final HttpRequest? _raw;
  final relic.Request? _relicRequest;

  /// Underlying `dart:io` [HttpRequest], or throws [StateError] when running on
  /// an in-memory [Request.test] or a Relic request.
  HttpRequest get raw {
    final request = _raw;
    if (request == null) {
      throw StateError('This request has no underlying dart:io HttpRequest.');
    }
    return request;
  }

  /// Underlying `dart:io` [HttpRequest], or `null` for an in-memory
  /// [Request.test] or a Relic request.
  HttpRequest? get rawOrNull => _raw;

  /// Path parameters matched by the router (for example, `{'id': '42'}`).
  final Map<String, String> params;

  /// Maximum allowed body size in bytes when reading via [bytes], [text],
  /// [json], [formData], or [byteStream], or `null` for unlimited.
  final int? maxBodyBytes;

  /// Whether [maxBodyBytes] was explicitly customized on this request.
  final bool hasExplicitMaxBodyBytes;

  final List<String>? _remaining;
  final Map<Type, Object> _locals;
  final relic.Headers _headers;
  final _RequestBody _body;

  /// Trailing path segments captured by a catch-all (`**` / `*name`) route.
  List<String> get remaining => _remaining ?? const [];

  /// Whether this request was populated with catch-all route segments
  /// (including an empty list when matched at the catch-all prefix itself).
  bool get hasRemaining => _remaining != null;

  HttpConnectionInfo? _cachedConnectionInfo;
  bool _connectionInfoResolved = false;
  HttpHeaders? _httpHeaders;

  /// HTTP method in uppercase (for example, `'GET'`).
  final String method;

  /// Request URI.
  final Uri uri;

  /// Declared `Content-Length` in bytes (or buffered length for
  /// [Request.test]), or `-1` when unknown.
  int get contentLength {
    final value = header(HttpHeaders.contentLengthHeader);
    final declared = value == null ? null : int.tryParse(value.trim());
    return declared != null && declared >= 0
        ? declared
        : _body.source.contentLength ?? -1;
  }

  /// Read-only compatibility view of incoming request headers.
  HttpHeaders get headers =>
      _httpHeaders ??= _RequestHttpHeaders(_headers, contentLength);

  /// Case-insensitive multi-value view of incoming request headers.
  Map<String, List<String>> get headersAll => headerMap(_headers);

  /// Returns the value of header [name] (joined if multi-valued), or `null`.
  String? header(String name) {
    final values = _headers[name];
    return values == null || values.isEmpty ? null : values.join(', ');
  }

  /// Single-value query parameters from [uri].
  Map<String, String> get queries => uri.queryParameters;

  /// Multi-value query parameters from [uri] (preserves repeated keys).
  Map<String, List<String>> get queriesAll => uri.queryParametersAll;

  /// Request cookies parsed from the `Cookie` header.
  Map<String, String> get cookies {
    final cookieHeader = header(HttpHeaders.cookieHeader);
    if (cookieHeader == null || cookieHeader.isEmpty) {
      return const {};
    }
    final parsed = <String, String>{};
    for (final pair in cookieHeader.split(';')) {
      final separator = pair.indexOf('=');
      if (separator == -1) {
        continue;
      }
      final name = pair.substring(0, separator).trim();
      if (name.isEmpty) {
        continue;
      }
      parsed[name] = pair.substring(separator + 1).trim();
    }
    return Map.unmodifiable(parsed);
  }

  /// Lazily resolved connection info from the underlying socket (`null` for
  /// in-memory [Request.test] instances).
  HttpConnectionInfo? get connectionInfo {
    if (!_connectionInfoResolved) {
      _connectionInfoResolved = true;
      final info = _relicRequest?.connectionInfo;
      _cachedConnectionInfo =
          info == null || identical(info, relic.ConnectionInfo.empty)
          ? _raw?.connectionInfo
          : _RelicConnectionInfo(info);
    }
    return _cachedConnectionInfo;
  }

  /// Incoming `Content-Type` header if present and valid, or `null`.
  ContentType? get contentType {
    final value = header(HttpHeaders.contentTypeHeader);
    if (value == null || value.trim().isEmpty) {
      return null;
    }
    try {
      return ContentType.parse(value);
    } on FormatException {
      return null;
    }
  }

  /// Extracts credentials from `Authorization: <scheme> <token>`, matching
  /// [scheme] case-insensitively.
  String? authorization(String scheme) {
    final value = header(HttpHeaders.authorizationHeader)?.trim();
    if (value == null || value.isEmpty) {
      return null;
    }
    final parts = value.split(_whitespace);
    if (parts.length != 2) {
      return null;
    }
    if (parts[0].toLowerCase() != scheme.toLowerCase()) {
      return null;
    }
    return parts[1];
  }

  /// Extracts the token from `Authorization: Bearer <token>`, or `null`.
  String? get bearerToken => authorization('Bearer');

  /// Extracts `(username, password)` from `Authorization: Basic <base64>`,
  /// or `null` if absent or malformed.
  (String username, String password)? get basicAuth {
    final token = authorization('Basic');
    if (token == null) {
      return null;
    }
    final String decoded;
    try {
      decoded = utf8.decode(base64Decode(token));
    } on FormatException {
      return null;
    }
    final separator = decoded.indexOf(':');
    if (separator == -1) {
      return null;
    }
    return (decoded.substring(0, separator), decoded.substring(separator + 1));
  }

  /// Returns the path parameter named [name], or `null` if absent.
  String? param(String name) => params[name];

  /// Returns path parameter [name] parsed as an `int`, throwing
  /// [BadRequestException] if missing or invalid.
  int paramInt(String name) {
    final rawValue = params[name];
    if (rawValue == null) {
      throw BadRequestException('Missing path parameter "$name".');
    }
    final parsed = int.tryParse(rawValue);
    if (parsed == null) {
      throw BadRequestException('Invalid integer path parameter "$name".');
    }
    return parsed;
  }

  /// Returns the query parameter named [name], or `null` if absent.
  String? query(String name) => uri.queryParameters[name];

  /// Returns all values for query parameter [name].
  List<String> queryList(String name) =>
      uri.queryParametersAll[name] ?? const [];

  /// Returns query parameter [name] parsed as an `int`, or `null` if absent.
  ///
  /// Throws [BadRequestException] if present but not a valid integer.
  int? queryInt(String name) {
    final rawValue = query(name);
    if (rawValue == null) {
      return null;
    }
    final parsed = int.tryParse(rawValue.trim());
    if (parsed == null) {
      throw BadRequestException('Invalid integer query parameter "$name".');
    }
    return parsed;
  }

  /// Returns query parameter [name] parsed as a `bool` (`true`/`1`/`yes` or
  /// `false`/`0`/`no`), or `null` if absent.
  ///
  /// Throws [BadRequestException] if present with an unrecognized value.
  bool? queryBool(String name) {
    final rawValue = query(name);
    if (rawValue == null) {
      return null;
    }
    return switch (rawValue.trim().toLowerCase()) {
      'true' || '1' || 'yes' => true,
      'false' || '0' || 'no' => false,
      _ => throw BadRequestException(
        'Invalid boolean query parameter "$name".',
      ),
    };
  }

  /// Stores a typed request-scoped [value] (for example, from middleware).
  void set<T extends Object>(T value) {
    _locals[T] = value;
  }

  /// Returns the request-scoped value of type [T], or `null` if unset.
  T? tryGet<T extends Object>() => _locals[T] as T?;

  /// Returns the request-scoped value of type [T].
  ///
  /// Throws a [StateError] if no value of type [T] has been set.
  T get<T extends Object>() {
    final value = tryGet<T>();
    if (value == null) {
      throw StateError('No request value registered for type $T.');
    }
    return value;
  }

  /// Reads and caches the full request body, enforcing [maxBodyBytes].
  /// Concurrent calls and request copies share the same buffer.
  /// Throws [StateError] if an unbuffered [byteStream] has already started.
  Future<Uint8List> bytes() => _body.bytes(maxBodyBytes);

  /// Streams request bytes as they arrive, enforcing [maxBodyBytes].
  /// If a buffered read has started, replays its result instead.
  /// An unbuffered stream can be consumed only once, and subsequent buffered
  /// reads are unavailable. Use [bytes] when the body needs to be replayable.
  Stream<List<int>> byteStream() => _body.stream(maxBodyBytes);

  /// Reads and caches the request body as a UTF-8 string.
  ///
  /// Throws [BadRequestException] on malformed UTF-8 sequences and
  /// [PayloadTooLargeException] when [maxBodyBytes] is exceeded.
  Future<String> text({Encoding encoding = utf8}) async {
    final data = await bytes();
    try {
      return encoding.decode(data);
    } on FormatException {
      throw const BadRequestException('Invalid UTF-8 request body.');
    }
  }

  /// Decodes the request body as JSON, throwing [BadRequestException] on
  /// empty or malformed input.
  Future<Object?> json() async {
    final body = await text();
    if (body.trim().isEmpty) {
      throw const BadRequestException('Request body cannot be empty.');
    }
    try {
      return jsonDecode(body);
    } on FormatException {
      throw const BadRequestException('Invalid JSON request body.');
    }
  }

  /// Decodes the request body as a JSON object (`Map<String, dynamic>`).
  ///
  /// Throws [BadRequestException] if the body is missing, invalid JSON, or not
  /// a JSON object.
  Future<Map<String, dynamic>> jsonMap() async {
    final decoded = await json();
    if (decoded is! Map<String, dynamic>) {
      throw const BadRequestException('Expected a JSON object body.');
    }
    return decoded;
  }

  /// Decodes the request body as a JSON array (`List<dynamic>`).
  ///
  /// Throws [BadRequestException] if the body is missing, invalid JSON, or not
  /// a JSON array.
  Future<List<dynamic>> jsonList() async {
    final decoded = await json();
    if (decoded is! List<dynamic>) {
      throw const BadRequestException('Expected a JSON array body.');
    }
    return decoded;
  }

  /// Parses the request body as `application/x-www-form-urlencoded` or
  /// `multipart/form-data`.
  Future<FormData> formData() async {
    final data = await bytes();
    return await parseFormDataBytes(
      contentTypeHeader: header(HttpHeaders.contentTypeHeader),
      bytes: data,
    );
  }

  /// Returns a view of this request with matched route [newParams] and optional
  /// catch-all [remaining] segments, preserving cached body, limits, overrides,
  /// and request locals.
  Request withParams(Map<String, String> newParams, {List<String>? remaining}) {
    return copyWith(params: newParams, remaining: remaining);
  }

  /// Returns a copy of this request with optional overrides, sharing cached
  /// body state and request-scoped locals.
  Request copyWith({
    Map<String, String>? params,
    List<String>? remaining,
    Uri? uri,
    String? method,
    Map<String, List<String>>? headers,
    Object? maxBodyBytes = _unset,
    Uint8List? bodyBytes,
  }) {
    final (nextHasExplicitLimit, resolvedMaxBodyBytes) = _resolveMaxBodyBytes(
      maxBodyBytes,
      fallback: this.maxBodyBytes,
    );

    return Request._(
        raw: _raw,
        relicRequest: _relicRequest,
        params: params ?? this.params,
        remaining: remaining ?? _remaining,
        locals: _locals,
        maxBodyBytes: resolvedMaxBodyBytes,
        hasExplicitMaxBodyBytes:
            hasExplicitMaxBodyBytes || nextHasExplicitLimit,
        uri: uri ?? this.uri,
        method: method ?? this.method,
        headers: headers == null ? _headers : relic.Headers.fromMap(headers),
        body: bodyBytes == null
            ? _body
            : _RequestBody(relic.Body(bytes: bodyBytes)),
      )
      .._cachedConnectionInfo = _cachedConnectionInfo
      .._connectionInfoResolved = _connectionInfoResolved;
  }
}

final class _RequestBody {
  new(this.source);

  final relic.Body source;
  Future<Uint8List>? _buffer;
  bool _streaming = false;

  Future<Uint8List> bytes(int? limit) async {
    if (_streaming) throw StateError('The request body is being streamed.');
    if (limit != null && (source.contentLength ?? 0) > limit) {
      throw _tooLarge(limit);
    }
    final data = await (_buffer ??= _readAll(limit));
    // A copy may impose a stricter size limit after the original read began.
    if (limit != null && data.length > limit) throw _tooLarge(limit);
    return data;
  }

  Future<Uint8List> _readAll(int? limit) async {
    try {
      return await source.readAll(maxLength: limit);
    } on relic.MaxBodySizeExceeded catch (error) {
      throw _tooLarge(error.maxLength);
    }
  }

  Stream<List<int>> stream(int? limit) async* {
    if (_buffer != null || source.bytes != null) {
      yield await bytes(limit);
      return;
    }
    if (_streaming) throw StateError('The request body is being streamed.');
    if (limit != null && (source.contentLength ?? 0) > limit) {
      throw _tooLarge(limit);
    }
    _streaming = true;
    try {
      await for (final chunk in source.read(maxLength: limit)) {
        yield chunk;
      }
    } on relic.MaxBodySizeExceeded catch (error) {
      throw _tooLarge(error.maxLength);
    }
  }

  static PayloadTooLargeException _tooLarge(int limit) =>
      PayloadTooLargeException(
        'Request body exceeds maximum size of $limit bytes.',
      );
}

final class _RelicConnectionInfo implements HttpConnectionInfo {
  new(this._info);

  final relic.ConnectionInfo _info;

  @override
  InternetAddress get remoteAddress =>
      InternetAddress.fromRawAddress(_info.remote.address.bytes);

  @override
  int get remotePort => _info.remote.port;

  @override
  int get localPort => _info.localPort;
}

final class _RequestHttpHeaders implements HttpHeaders {
  new(this._headers, this._fallbackContentLength);

  final relic.Headers _headers;
  final int _fallbackContentLength;

  @override
  List<String>? operator [](String name) {
    final values = _headers[name];
    return values == null ? null : List.unmodifiable(values);
  }

  @override
  String? value(String name) {
    final values = _headers[name];
    if (values == null || values.isEmpty) {
      return null;
    }
    if (values.length > 1) {
      throw io.HttpException('More than one value for header $name');
    }
    return values.first;
  }

  @override
  void forEach(void Function(String name, List<String> values) action) {
    headerMap(_headers).forEach(action);
  }

  @override
  ContentType? get contentType {
    final raw = value(HttpHeaders.contentTypeHeader);
    if (raw == null || raw.trim().isEmpty) {
      return null;
    }
    try {
      return ContentType.parse(raw);
    } on FormatException {
      return null;
    }
  }

  @override
  set contentType(ContentType? value) => _readOnly();

  @override
  int get contentLength {
    final raw = value(HttpHeaders.contentLengthHeader);
    if (raw != null) {
      final parsed = int.tryParse(raw.trim());
      if (parsed != null && parsed >= 0) {
        return parsed;
      }
    }
    return _fallbackContentLength;
  }

  @override
  set contentLength(int value) => _readOnly();

  @override
  DateTime? get date => _parseDate(HttpHeaders.dateHeader);

  @override
  set date(DateTime? value) => _readOnly();

  @override
  DateTime? get expires => _parseDate(HttpHeaders.expiresHeader);

  @override
  set expires(DateTime? value) => _readOnly();

  @override
  DateTime? get ifModifiedSince =>
      _parseDate(HttpHeaders.ifModifiedSinceHeader);

  @override
  set ifModifiedSince(DateTime? value) => _readOnly();

  @override
  String? get host {
    final raw = value(HttpHeaders.hostHeader)?.trim();
    if (raw == null || raw.isEmpty) {
      return null;
    }
    if (raw.startsWith('[')) {
      final end = raw.indexOf(']');
      return end == -1 ? raw : raw.substring(1, end);
    }
    final colon = raw.indexOf(':');
    return colon == -1 ? raw : raw.substring(0, colon);
  }

  @override
  set host(String? value) => _readOnly();

  @override
  int? get port {
    final raw = value(HttpHeaders.hostHeader)?.trim();
    if (raw == null || raw.isEmpty) {
      return null;
    }
    final colon = raw.startsWith('[')
        ? raw.indexOf(':', raw.indexOf(']') + 1)
        : raw.indexOf(':');
    if (colon == -1) {
      return null;
    }
    return int.tryParse(raw.substring(colon + 1));
  }

  @override
  set port(int? value) => _readOnly();

  @override
  bool get persistentConnection {
    final raw = _headers[HttpHeaders.connectionHeader];
    if (raw == null) {
      return true;
    }
    return !raw.any(
      (entry) => entry.toLowerCase().split(',').any((t) => t.trim() == 'close'),
    );
  }

  @override
  set persistentConnection(bool value) => _readOnly();

  @override
  bool get chunkedTransferEncoding {
    final raw = _headers[HttpHeaders.transferEncodingHeader];
    if (raw == null) {
      return false;
    }
    return raw.any((entry) => entry.toLowerCase().contains('chunked'));
  }

  @override
  set chunkedTransferEncoding(bool value) => _readOnly();

  @override
  void add(String name, Object value, {bool preserveHeaderCase = false}) =>
      _readOnly();

  @override
  void clear() => _readOnly();

  @override
  void noFolding(String name) => _readOnly();

  @override
  void remove(String name, Object value) => _readOnly();

  @override
  void removeAll(String name) => _readOnly();

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) =>
      _readOnly();

  DateTime? _parseDate(String headerName) {
    final raw = value(headerName);
    if (raw == null || raw.trim().isEmpty) {
      return null;
    }
    try {
      return parseHttpDate(raw.trim());
    } on FormatException {
      return null;
    }
  }

  static Never _readOnly() {
    throw UnsupportedError('HTTP request headers are immutable.');
  }
}
