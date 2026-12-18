import 'dart:async';

import 'package:sarus/src/http/http_exception.dart';
import 'package:sarus/src/http/middleware.dart';
import 'package:sarus/src/http/request.dart';
import 'package:sarus/src/http/response.dart';

/// Optional class-based HTTP endpoint owning a single [path] and overriding
/// one or more HTTP verb handlers (`get`, `post`, `put`, `patch`, `delete`,
/// `head`, `options`).
///
/// Unimplemented verb methods default to `null`, automatically returning
/// `405 Method Not Allowed`. `HEAD` falls back to [get] when unimplemented
/// (response body is omitted automatically by `Response.writeTo`).
abstract class SarusEndpoint {
  /// Creates a [SarusEndpoint].
  const new();

  /// Path segment for this endpoint (relative to its controller/router).
  String get path;

  /// Middlewares applied specifically to this endpoint.
  List<SarusMiddleware> get middlewares => const [];

  /// Handles `GET` requests for [path], or returns `null` if unsupported.
  FutureOr<Response>? get(Request request) => null;

  /// Handles `POST` requests for [path], or returns `null` if unsupported.
  FutureOr<Response>? post(Request request) => null;

  /// Handles `PUT` requests for [path], or returns `null` if unsupported.
  FutureOr<Response>? put(Request request) => null;

  /// Handles `PATCH` requests for [path], or returns `null` if unsupported.
  FutureOr<Response>? patch(Request request) => null;

  /// Handles `DELETE` requests for [path], or returns `null` if unsupported.
  FutureOr<Response>? delete(Request request) => null;

  /// Handles `HEAD` requests for [path], defaulting to [get] when `null`.
  FutureOr<Response>? head(Request request) => null;

  /// Handles `OPTIONS` requests for [path], or returns `null` if unsupported.
  FutureOr<Response>? options(Request request) => null;

  /// Dispatches [request] to the matching HTTP verb method, throwing
  /// [MethodNotAllowedException] if unimplemented.
  Future<Response> dispatch(Request request) async {
    final result = switch (request.method.toUpperCase()) {
      'GET' => get(request),
      'POST' => post(request),
      'PUT' => put(request),
      'PATCH' => patch(request),
      'DELETE' => delete(request),
      'HEAD' => head(request) ?? get(request),
      'OPTIONS' => options(request),
      _ => null,
    };

    if (result == null) {
      throw const MethodNotAllowedException();
    }
    return await result;
  }
}
