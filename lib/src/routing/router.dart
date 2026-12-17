import 'dart:async';

import 'package:sarus/src/http/middleware.dart';
import 'package:sarus/src/http/request.dart';
import 'package:sarus/src/http/response.dart';
import 'package:sarus/src/routing/controller.dart';
import 'package:sarus/src/routing/endpoint.dart';

/// A callback that handles a matched HTTP route and returns a [Response].
typedef RouteHandler = FutureOr<Response> Function(Request request);

/// Result of matching an incoming HTTP request against compiled routes.
final class RouteMatch {
  /// Creates a [RouteMatch] with [handler] and [params].
  const new({required this.handler, required this.params});

  /// Handler wrapped with all scoped middlewares.
  final NextHandler handler;

  /// Extracted path parameter values (for example, `{'id': '42'}`).
  final Map<String, String> params;
}

/// Composes [middlewares] around [terminal] from outer to inner order.
NextHandler composeMiddlewares(
  List<SarusMiddleware> middlewares,
  NextHandler terminal,
) {
  var next = terminal;
  for (var i = middlewares.length - 1; i >= 0; i--) {
    final middleware = middlewares[i];
    final downstream = next;
    next = (request) => middleware.handle(request, downstream);
  }
  return next;
}

/// Normalizes and joins two URL path fragments without trailing slashes
/// (except `'/'`).
String joinPaths(String base, String part) {
  final segments = [..._splitSegments(base), ..._splitSegments(part)];
  return segments.isEmpty ? '/' : '/${segments.join('/')}';
}

List<String> _splitSegments(String path) {
  return path.split('/').where((segment) => segment.isNotEmpty).toList();
}

/// Class-based and composable HTTP router supporting nested sub-routers,
/// [SarusController]s, optional [SarusEndpoint]s, and `:param` path segments.
class SarusRouter {
  /// Creates a [SarusRouter] with optional [_prefix] and [_middlewares].
  new({this._prefix = '', this._middlewares = const []});

  final String _prefix;
  final List<SarusMiddleware> _middlewares;

  final List<_RouteDefinition> _directRoutes = [];
  final List<SarusEndpoint> _directEndpoints = [];
  final List<SarusController> _mountedControllers = [];
  final List<(SarusRouter, String)> _mountedRouters = [];

  /// Path prefix prepended to everything registered on this router.
  String get prefix => _prefix;

  /// Middlewares applied to everything registered on this router.
  List<SarusMiddleware> get middlewares => _middlewares;

  /// Nested sub-routers mounted under this router (virtual router graph).
  List<SarusRouter> get routers => const [];

  /// Feature controllers registered on this router.
  List<SarusController> get controllers => const [];

  /// Optional imperative route registrations for subclasses of [SarusRouter].
  void routes(SarusRouter router) {}

  /// Registers a route for HTTP [method] and [path].
  void add(
    String method,
    String path,
    RouteHandler handler, {
    List<SarusMiddleware> middlewares = const [],
  }) {
    _directRoutes.add(
      _RouteDefinition(
        method: method.toUpperCase(),
        path: path,
        handler: handler,
        middlewares: middlewares,
      ),
    );
  }

  /// Registers a `GET` route for [path].
  void get(
    String path,
    RouteHandler handler, {
    List<SarusMiddleware> middlewares = const [],
  }) {
    add('GET', path, handler, middlewares: middlewares);
  }

  /// Registers a `POST` route for [path].
  void post(
    String path,
    RouteHandler handler, {
    List<SarusMiddleware> middlewares = const [],
  }) {
    add('POST', path, handler, middlewares: middlewares);
  }

  /// Registers a `PUT` route for [path].
  void put(
    String path,
    RouteHandler handler, {
    List<SarusMiddleware> middlewares = const [],
  }) {
    add('PUT', path, handler, middlewares: middlewares);
  }

  /// Registers a `PATCH` route for [path].
  void patch(
    String path,
    RouteHandler handler, {
    List<SarusMiddleware> middlewares = const [],
  }) {
    add('PATCH', path, handler, middlewares: middlewares);
  }

  /// Registers a `DELETE` route for [path].
  void delete(
    String path,
    RouteHandler handler, {
    List<SarusMiddleware> middlewares = const [],
  }) {
    add('DELETE', path, handler, middlewares: middlewares);
  }

  /// Registers a standalone [SarusEndpoint] on this router.
  void endpoint(SarusEndpoint endpoint) {
    _directEndpoints.add(endpoint);
  }

  /// Registers a [SarusController] on this router.
  void controller(SarusController controller) {
    _mountedControllers.add(controller);
  }

  /// Mounts a child [router] with an optional extra [prefix].
  void mount(SarusRouter router, {String prefix = ''}) {
    _mountedRouters.add((router, prefix));
  }

  /// Compiles this router and its entire sub-router graph into a flat,
  /// cycle-checked routing table.
  CompiledRouter compile() {
    final routesByMethod = <String, List<_CompiledRoute>>{};
    final endpoints = <_CompiledEndpoint>[];
    final seenRouteKeys = <String>{};
    final seenEndpointPaths = <String>{};
    final activeStack = Set<SarusRouter>.identity();

    void visit(
      SarusRouter node,
      String parentPrefix,
      List<SarusMiddleware> parentMiddlewares, {
      bool includeHookRoutes = true,
    }) {
      if (!activeStack.add(node)) {
        throw StateError('Circular router dependency detected in $node.');
      }

      try {
        final currentPrefix = joinPaths(parentPrefix, node.prefix);
        final currentMiddlewares = [...parentMiddlewares, ...node.middlewares];

        for (final route in node._directRoutes) {
          final fullPath = joinPaths(currentPrefix, route.path);
          final key = '${route.method} $fullPath';
          if (!seenRouteKeys.add(key)) {
            throw StateError('Duplicate route registered: $key.');
          }
          final wrapped = composeMiddlewares([
            ...currentMiddlewares,
            ...route.middlewares,
          ], route.handler);
          routesByMethod
              .putIfAbsent(route.method, () => [])
              .add(_CompiledRoute(pattern: fullPath, handler: wrapped));
        }

        for (final endpoint in node._directEndpoints) {
          final fullPath = joinPaths(currentPrefix, endpoint.path);
          if (!seenEndpointPaths.add(fullPath)) {
            throw StateError('Duplicate endpoint registered: $fullPath.');
          }
          final wrapped = composeMiddlewares([
            ...currentMiddlewares,
            ...endpoint.middlewares,
          ], endpoint.dispatch);
          endpoints.add(_CompiledEndpoint(pattern: fullPath, handler: wrapped));
        }

        if (includeHookRoutes) {
          final hookCollector = SarusRouter();
          node.routes(hookCollector);
          visit(
            hookCollector,
            currentPrefix,
            currentMiddlewares,
            includeHookRoutes: false,
          );
        }

        final allControllers = [
          ...node.controllers,
          ...node._mountedControllers,
        ];
        for (final controller in allControllers) {
          final controllerCollector = SarusRouter(
            prefix: controller.prefix,
            middlewares: controller.middlewares,
          );
          controller.endpoints.forEach(controllerCollector.endpoint);
          controller.routes(controllerCollector);
          visit(
            controllerCollector,
            currentPrefix,
            currentMiddlewares,
            includeHookRoutes: false,
          );
        }

        for (final subRouter in node.routers) {
          visit(subRouter, currentPrefix, currentMiddlewares);
        }
        for (final (subRouter, mountPrefix) in node._mountedRouters) {
          visit(
            subRouter,
            joinPaths(currentPrefix, mountPrefix),
            currentMiddlewares,
          );
        }
      } finally {
        activeStack.remove(node);
      }
    }

    visit(this, '', const []);

    for (final list in routesByMethod.values) {
      list.sort((a, b) => b.specificity.compareTo(a.specificity));
    }
    endpoints.sort((a, b) => b.specificity.compareTo(a.specificity));

    return CompiledRouter._(
      routesByMethod: routesByMethod,
      endpoints: endpoints,
    );
  }
}

/// Immutable compiled routing table built by [SarusRouter.compile].
class CompiledRouter {
  new _({required this._routesByMethod, required this._endpoints});

  final Map<String, List<_CompiledRoute>> _routesByMethod;
  final List<_CompiledEndpoint> _endpoints;

  /// Returns `true` if a route or endpoint is registered for [method] and
  /// [path].
  bool hasRoute(String method, String path) => match(method, path) != null;

  /// Matches an incoming [method] and [path], returning the wrapped handler and
  /// extracted path parameters, or `null` if nothing matches.
  RouteMatch? match(String method, String path) {
    final normalizedMethod = method.toUpperCase();
    final pathSegments = _splitSegments(path);

    _CompiledRoute? bestRoute;
    Map<String, String>? bestRouteParams;
    final methodRoutes = _routesByMethod[normalizedMethod];
    if (methodRoutes != null) {
      for (final route in methodRoutes) {
        final params = route.matchSegments(pathSegments);
        if (params != null) {
          bestRoute = route;
          bestRouteParams = params;
          break;
        }
      }
    }

    _CompiledEndpoint? bestEndpoint;
    Map<String, String>? bestEndpointParams;
    for (final endpoint in _endpoints) {
      final params = endpoint.matchSegments(pathSegments);
      if (params != null) {
        bestEndpoint = endpoint;
        bestEndpointParams = params;
        break;
      }
    }

    if (bestRoute != null && bestEndpoint != null) {
      if (bestEndpoint.specificity > bestRoute.specificity) {
        return RouteMatch(
          handler: bestEndpoint.handler,
          params: bestEndpointParams!,
        );
      }
      return RouteMatch(handler: bestRoute.handler, params: bestRouteParams!);
    }

    if (bestRoute != null) {
      return RouteMatch(handler: bestRoute.handler, params: bestRouteParams!);
    }
    if (bestEndpoint != null) {
      return RouteMatch(
        handler: bestEndpoint.handler,
        params: bestEndpointParams!,
      );
    }

    return null;
  }
}

final class _RouteDefinition {
  const new({
    required this.method,
    required this.path,
    required this.handler,
    required this.middlewares,
  });

  final String method;
  final String path;
  final RouteHandler handler;
  final List<SarusMiddleware> middlewares;
}

abstract base class _CompiledEntry {
  new({required String pattern, required this.handler})
    : _segments = _splitSegments(pattern),
      specificity = _computeSpecificity(_splitSegments(pattern));

  final List<String> _segments;
  final NextHandler handler;
  final int specificity;

  static int _computeSpecificity(List<String> segments) {
    var score = 0;
    for (final segment in segments) {
      score += segment.startsWith(':') ? 1 : 10;
    }
    return score;
  }

  Map<String, String>? matchSegments(List<String> incoming) {
    if (incoming.length != _segments.length) {
      return null;
    }

    final params = <String, String>{};
    for (var i = 0; i < _segments.length; i++) {
      final patternSegment = _segments[i];
      final actualSegment = incoming[i];

      if (patternSegment.startsWith(':')) {
        params[patternSegment.substring(1)] = Uri.decodeComponent(
          actualSegment,
        );
      } else if (patternSegment != actualSegment) {
        return null;
      }
    }
    return params;
  }
}

final class _CompiledRoute extends _CompiledEntry {
  new({required super.pattern, required super.handler});
}

final class _CompiledEndpoint extends _CompiledEntry {
  new({required super.pattern, required super.handler});
}
