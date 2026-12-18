import 'dart:async';

import 'package:http_methods/http_methods.dart';
import 'package:meta/meta.dart';
import 'package:sarus/src/http/http_exception.dart';
import 'package:sarus/src/http/middleware.dart';
import 'package:sarus/src/http/request.dart';
import 'package:sarus/src/http/response.dart';
import 'package:sarus/src/routing/controller.dart';
import 'package:sarus/src/routing/endpoint.dart';
import 'package:sarus/src/routing/path_trie.dart';

/// Standard HTTP methods advertised in `Allow` for `SarusRouter.all` routes.
const List<String> _allStandardMethods = [
  'DELETE',
  'GET',
  'HEAD',
  'OPTIONS',
  'PATCH',
  'POST',
  'PUT',
];

/// A callback that handles a matched HTTP route and returns a [Response].
typedef RouteHandler = FutureOr<Response> Function(Request request);

/// Result of matching an incoming HTTP request against compiled routes.
@immutable
final class RouteMatch {
  /// Creates a matched [RouteMatch] with [handler], [params], and [remaining].
  const new({
    required this.handler,
    required this.params,
    this.remaining = const [],
  }) : isMethodNotAllowed = false,
       allowedMethods = const [];

  /// Creates a `405 Method Not Allowed` match listing [allowedMethods].
  const new methodNotAllowed({
    required this.allowedMethods,
    this.params = const {},
  }) : handler = _noopHandler,
       remaining = const [],
       isMethodNotAllowed = true;

  /// Handler wrapped with all scoped middlewares.
  final NextHandler handler;

  /// Extracted path parameter values (for example, `{'id': '42'}`).
  final Map<String, String> params;

  /// Remaining trailing segments captured by a catch-all (`**` / `*name`) route.
  final List<String> remaining;

  /// Whether the path matched one or more routes registered for other HTTP
  /// methods.
  final bool isMethodNotAllowed;

  /// Sorted HTTP methods allowed for the matched path when [isMethodNotAllowed]
  /// is `true`.
  final List<String> allowedMethods;

  static Response _noopHandler(Request _) =>
      throw const MethodNotAllowedException();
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

List<String> _decodeSegments(List<String> rawSegments) {
  if (rawSegments.isEmpty) {
    return const [];
  }
  final decoded = <String>[];
  for (final segment in rawSegments) {
    try {
      decoded.add(Uri.decodeComponent(segment));
      // Uri.decodeComponent throws ArgumentError on malformed percent-encoding.
      // ignore: avoid_catching_errors
    } on ArgumentError {
      throw const BadRequestException('Malformed URL path encoding.');
    }
  }
  return decoded;
}

/// Class-based and composable HTTP router backed by a [PathTrie], supporting
/// nested sub-routers, [SarusController]s, optional [SarusEndpoint]s, `:param`
/// segments, `*` wildcards, and `**` / `*name` catch-all routes.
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
    final normalized = method.trim().toUpperCase();
    if (normalized.isEmpty) {
      throw ArgumentError.value(method, 'method', 'Method cannot be empty.');
    }
    if (normalized != 'ALL' && !isHttpMethod(normalized)) {
      throw ArgumentError.value(
        method,
        'method',
        'Invalid HTTP method "$method".',
      );
    }
    _directRoutes.add(
      _RouteDefinition(
        method: normalized,
        path: path,
        handler: handler,
        middlewares: middlewares,
      ),
    );
  }

  /// Registers a handler matching any HTTP method on [path].
  void all(
    String path,
    RouteHandler handler, {
    List<SarusMiddleware> middlewares = const [],
  }) {
    add('ALL', path, handler, middlewares: middlewares);
  }

  /// Registers a `GET` route for [path].
  ///
  /// Also handles `HEAD` requests automatically unless an explicit `HEAD`
  /// handler is registered for the same path.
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

  /// Registers a `HEAD` route for [path].
  void head(
    String path,
    RouteHandler handler, {
    List<SarusMiddleware> middlewares = const [],
  }) {
    add('HEAD', path, handler, middlewares: middlewares);
  }

  /// Registers an `OPTIONS` route for [path].
  void options(
    String path,
    RouteHandler handler, {
    List<SarusMiddleware> middlewares = const [],
  }) {
    add('OPTIONS', path, handler, middlewares: middlewares);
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

  /// Compiles this router and its entire sub-router graph into a [PathTrie],
  /// checking for cycles, parameter name conflicts, duplicates, and
  /// route-vs-endpoint collisions.
  ///
  /// When [defaultHealthHandler] is supplied and no active `GET /health` route
  /// exists after compilation, registers it directly into the compiled trie
  /// in a single pass.
  CompiledRouter compile({RouteHandler? defaultHealthHandler}) {
    final trie = PathTrie<_RouteSlot>();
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
          final slot = trie.upsert(_splitSegments(fullPath), _RouteSlot.new);
          if (slot.endpoint != null) {
            throw StateError(
              'Route collision between ${route.method} $fullPath and endpoint '
              'at $fullPath.',
            );
          }

          final wrapped = composeMiddlewares([
            ...currentMiddlewares,
            ...route.middlewares,
          ], route.handler);

          if (route.method == 'ALL') {
            if (slot.allHandler != null) {
              throw StateError('Duplicate route registered: ALL $fullPath.');
            }
            slot.allHandler = wrapped;
          } else {
            if (slot.methods.containsKey(route.method)) {
              throw StateError(
                'Duplicate route registered: ${route.method} $fullPath.',
              );
            }
            slot.methods[route.method] = wrapped;
          }
        }

        for (final endpoint in node._directEndpoints) {
          final fullPath = joinPaths(currentPrefix, endpoint.path);
          final slot = trie.upsert(_splitSegments(fullPath), _RouteSlot.new);
          if (slot.endpoint != null) {
            throw StateError('Duplicate endpoint registered: $fullPath.');
          }
          if (slot.methods.isNotEmpty || slot.allHandler != null) {
            throw StateError(
              'Route collision between endpoint and existing route at '
              '$fullPath.',
            );
          }

          slot.endpoint = composeMiddlewares([
            ...currentMiddlewares,
            ...endpoint.middlewares,
          ], endpoint.dispatch);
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
    final compiled = CompiledRouter._(trie: trie);
    if (defaultHealthHandler != null && !compiled.hasRoute('GET', '/health')) {
      final slot = trie.upsert(const ['health'], _RouteSlot.new);
      slot.methods['GET'] = composeMiddlewares(
        _middlewares,
        defaultHealthHandler,
      );
    }
    return compiled;
  }
}

/// Immutable compiled routing table built by [SarusRouter.compile].
class CompiledRouter {
  new _({required this._trie});

  final PathTrie<_RouteSlot> _trie;

  /// Returns `true` if a route or endpoint actively handles [method] at [path]
  /// (returns `false` for `405` method mismatches).
  bool hasRoute(String method, String path) {
    final result = match(method, path);
    return result != null && !result.isMethodNotAllowed;
  }

  /// Matches an incoming [method] and [path], returning the wrapped handler and
  /// extracted path parameters, a [RouteMatch.methodNotAllowed] when the path
  /// exists for other methods, or `null` if nothing matches.
  ///
  /// Throws [BadRequestException] when [path] contains malformed
  /// percent-encoding.
  RouteMatch? match(String method, String path) {
    final normalizedMethod = method.toUpperCase();
    final decodedSegments = _decodeSegments(_splitSegments(path));
    final matches = _trie.lookupAll(decodedSegments);
    if (matches.isEmpty) {
      return null;
    }

    for (final candidate in matches) {
      final slot = candidate.value;
      final endpointHandler = slot.endpoint;
      if (endpointHandler != null) {
        return RouteMatch(
          handler: endpointHandler,
          params: candidate.params,
          remaining: candidate.remaining,
        );
      }

      final methodHandler =
          slot.methods[normalizedMethod] ??
          (normalizedMethod == 'HEAD' ? slot.methods['GET'] : null);
      if (methodHandler != null) {
        return RouteMatch(
          handler: methodHandler,
          params: candidate.params,
          remaining: candidate.remaining,
        );
      }

      final allHandler = slot.allHandler;
      if (allHandler != null) {
        return RouteMatch(
          handler: allHandler,
          params: candidate.params,
          remaining: candidate.remaining,
        );
      }
    }

    final allowed = <String>{};
    for (final candidate in matches) {
      final slot = candidate.value;
      if (slot.allHandler != null) {
        allowed.addAll(_allStandardMethods);
        break;
      }
      allowed.addAll(slot.methods.keys);
      if (slot.methods.containsKey('GET')) {
        allowed.add('HEAD');
      }
    }

    final sortedAllowed = allowed.toList()..sort();
    return RouteMatch.methodNotAllowed(
      allowedMethods: List.unmodifiable(sortedAllowed),
      params: matches.first.params,
    );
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

final class _RouteSlot {
  final Map<String, NextHandler> methods = {};
  NextHandler? allHandler;
  NextHandler? endpoint;
}
