import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:sarus/src/http/form_data.dart';
import 'package:sarus/src/http/http_exception.dart';

final _whitespace = RegExp(r'\s+');

/// Wrapper around `dart:io`'s [HttpRequest] providing route params, query
/// helpers, size-limited & race-safe cached body decoding, form/multipart
/// parsing, cookies, auth header helpers, and typed request-scoped locals.
class Request {
  /// Creates a [Request] wrapping [raw] with matched route [params], optional
  /// [locals], and optional [maxBodyBytes] limit (`null` disables the cap).
  new(
    this.raw, {
    Map<String, String> params = const {},
    List<String>? remaining,
    Map<Type, Object>? locals,
    this.maxBodyBytes = defaultMaxBodyBytes,
    this._uriOverride,
    this._methodOverride,
    this._headersOverride,
    this._preloadedBytes,
  }) : params = Map.unmodifiable(params),
       _remaining = remaining == null ? null : List.unmodifiable(remaining),
       _locals = locals ?? {};

  /// Default maximum request body size (`10 MB`).
  static const int defaultMaxBodyBytes = 10 * 1024 * 1024;

  /// Underlying `dart:io` [HttpRequest].
  final HttpRequest raw;

  /// Path parameters matched by the router (for example, `{'id': '42'}`).
  final Map<String, String> params;

  /// Maximum allowed body size in bytes when reading via [bytes], [text],
  /// [json], or [formData], or `null` for unlimited.
  final int? maxBodyBytes;

  final List<String>? _remaining;
  final Map<Type, Object> _locals;
  final Uri? _uriOverride;
  final String? _methodOverride;
  final Map<String, List<String>>? _headersOverride;
  final Uint8List? _preloadedBytes;

  /// Trailing path segments captured by a catch-all (`**` / `*name`) route.
  List<String> get remaining => _remaining ?? const [];

  /// Whether this request was populated with catch-all route segments
  /// (including an empty list when matched at the catch-all prefix itself).
  bool get hasRemaining => _remaining != null;

  Completer<Uint8List>? _bytesCompleter;
  HttpConnectionInfo? _cachedConnectionInfo;
  bool _connectionInfoResolved = false;

  /// HTTP method in uppercase (for example, `'GET'`).
  String get method => (_methodOverride ?? raw.method).toUpperCase();

  /// Request URI.
  Uri get uri => _uriOverride ?? raw.uri;

  /// Underlying `dart:io` HTTP headers.
  HttpHeaders get headers => raw.headers;

  /// Case-insensitive multi-value view of incoming request headers.
  Map<String, List<String>> get headersAll {
    if (_headersOverride != null) {
      return _headersOverride;
    }
    final result = LinkedHashMap<String, List<String>>(
      equals: (a, b) => a.toLowerCase() == b.toLowerCase(),
      hashCode: (key) => key.toLowerCase().hashCode,
    );
    raw.headers.forEach((name, values) {
      result[name] = List.unmodifiable(values);
    });
    return UnmodifiableMapView(result);
  }

  /// Returns the value of header [name] (joined if multi-valued), or `null`.
  String? header(String name) {
    final override = _headersOverride;
    if (override != null) {
      final target = name.toLowerCase();
      for (final entry in override.entries) {
        if (entry.key.toLowerCase() == target && entry.value.isNotEmpty) {
          return entry.value.join(', ');
        }
      }
      return null;
    }
    return raw.headers.value(name);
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

  /// Lazily resolved connection info from the underlying socket.
  HttpConnectionInfo? get connectionInfo {
    if (!_connectionInfoResolved) {
      _connectionInfoResolved = true;
      _cachedConnectionInfo = raw.connectionInfo;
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

  /// Reads and caches the full request body as raw bytes, enforcing
  /// [maxBodyBytes] when non-null.
  ///
  /// Concurrent calls safely share the same in-flight read without
  /// re-listening to [raw].
  Future<Uint8List> bytes() {
    if (_preloadedBytes != null) {
      final limit = maxBodyBytes;
      if (limit != null && _preloadedBytes.length > limit) {
        return Future<Uint8List>.error(
          PayloadTooLargeException(
            'Request body exceeds maximum size of $limit bytes.',
          ),
        );
      }
      return Future<Uint8List>.syncValue(_preloadedBytes);
    }

    final existing = _bytesCompleter;
    if (existing != null) {
      return existing.future;
    }

    final completer = Completer<Uint8List>();
    _bytesCompleter = completer;

    unawaited(_readBytesInto(completer));
    return completer.future;
  }

  Future<void> _readBytesInto(Completer<Uint8List> completer) async {
    try {
      final limit = maxBodyBytes;
      final contentLength = raw.contentLength;
      if (limit != null && contentLength > limit) {
        throw PayloadTooLargeException(
          'Request body exceeds maximum size of $limit bytes.',
        );
      }

      final builder = BytesBuilder(copy: false);
      var total = 0;
      await for (final chunk in raw) {
        total += chunk.length;
        if (limit != null && total > limit) {
          throw PayloadTooLargeException(
            'Request body exceeds maximum size of $limit bytes.',
          );
        }
        builder.add(chunk);
      }

      completer.complete(builder.takeBytes());
    } on Object catch (error, stackTrace) {
      completer.completeError(error, stackTrace);
    }
  }

  /// Streams the request body bytes.
  ///
  /// If [bytes] has already been read and cached, replays the cached bytes;
  /// otherwise reads once from [raw] (enforcing [maxBodyBytes]).
  Stream<List<int>> byteStream() async* {
    yield await bytes();
  }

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
    return parseFormDataBytes(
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
    int? maxBodyBytes,
    Uint8List? bodyBytes,
  }) {
    return Request(
        raw,
        params: params ?? this.params,
        remaining: remaining ?? _remaining,
        locals: _locals,
        maxBodyBytes: maxBodyBytes ?? this.maxBodyBytes,
        uriOverride: uri ?? _uriOverride,
        methodOverride: method ?? _methodOverride,
        headersOverride: headers ?? _headersOverride,
        preloadedBytes: bodyBytes ?? _preloadedBytes,
      )
      .._bytesCompleter = bodyBytes == null ? _bytesCompleter : null
      .._cachedConnectionInfo = _cachedConnectionInfo
      .._connectionInfoResolved = _connectionInfoResolved;
  }
}
