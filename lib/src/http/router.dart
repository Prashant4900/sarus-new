import 'dart:async';
import 'dart:io';

import 'package:sarus/src/http/response.dart';

/// A callback that handles a matched HTTP route and returns a [Response].
typedef RouteHandler = FutureOr<Response> Function(HttpRequest request);

/// Minimal method + path router for `SarusApplication`.
class SarusRouter {
  final Map<String, Map<String, RouteHandler>> _routes = {};

  /// Registers a route for HTTP [method] and [path].
  void add(String method, String path, RouteHandler handler) {
    final normalizedMethod = method.toUpperCase();
    _routes.putIfAbsent(normalizedMethod, () => {})[path] = handler;
  }

  /// Registers a `GET` route for [path].
  void get(String path, RouteHandler handler) => add('GET', path, handler);

  /// Registers a `POST` route for [path].
  void post(String path, RouteHandler handler) => add('POST', path, handler);

  /// Registers a `PUT` route for [path].
  void put(String path, RouteHandler handler) => add('PUT', path, handler);

  /// Registers a `PATCH` route for [path].
  void patch(String path, RouteHandler handler) => add('PATCH', path, handler);

  /// Registers a `DELETE` route for [path].
  void delete(String path, RouteHandler handler) =>
      add('DELETE', path, handler);

  /// Returns `true` if a route is registered for [method] and [path].
  bool hasRoute(String method, String path) => match(method, path) != null;

  /// Looks up a registered handler for [method] and [path].
  RouteHandler? match(String method, String path) {
    return _routes[method.toUpperCase()]?[path];
  }
}
