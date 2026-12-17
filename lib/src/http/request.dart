import 'dart:convert';
import 'dart:io';

import 'package:sarus/src/http/http_exception.dart';

/// Wrapper around `dart:io`'s [HttpRequest] providing route params, query
/// helpers, cached body decoding, and typed request-scoped locals.
class Request {
  /// Creates a [Request] wrapping [raw] with matched route [params].
  new(
    this.raw, {
    Map<String, String> params = const {},
    Map<Type, Object>? locals,
  }) : params = Map.unmodifiable(params),
       _locals = locals ?? {};

  /// Underlying `dart:io` [HttpRequest].
  final HttpRequest raw;

  /// Path parameters matched by the router (for example, `{'id': '42'}`).
  final Map<String, String> params;

  final Map<Type, Object> _locals;
  String? _cachedBody;

  /// HTTP method in uppercase (for example, `'GET'`).
  String get method => raw.method;

  /// Request URI.
  Uri get uri => raw.uri;

  /// Incoming HTTP headers.
  HttpHeaders get headers => raw.headers;

  /// Query parameters from [uri].
  Map<String, String> get queries => raw.uri.queryParameters;

  /// Returns the path parameter named [name], or `null` if absent.
  String? param(String name) => params[name];

  /// Returns the query parameter named [name], or `null` if absent.
  String? query(String name) => raw.uri.queryParameters[name];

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

  /// Reads and caches the request body as a UTF-8 string.
  Future<String> text() async {
    return _cachedBody ??= await utf8.decodeStream(raw);
  }

  /// Decodes the request body as JSON, throwing [BadRequestException] on
  /// malformed input.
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

  /// Returns a view of this request with matched route [newParams], preserving
  /// cached body and request locals.
  Request withParams(Map<String, String> newParams) {
    return Request(raw, params: newParams, locals: _locals)
      .._cachedBody = _cachedBody;
  }
}
