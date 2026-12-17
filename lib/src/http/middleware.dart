import 'dart:async';

import 'package:sarus/src/http/request.dart';
import 'package:sarus/src/http/response.dart';

/// Continuation callback invoking the next middleware or final route handler.
typedef NextHandler = FutureOr<Response> Function(Request request);

/// Function signature for inline middleware handlers.
typedef MiddlewareHandler = FutureOr<Response> Function(
  Request request,
  NextHandler next,
);

/// Base class for reusable HTTP middleware.
///
/// Subclass [SarusMiddleware] and override [handle] to intercept requests and
/// responses, or use [SarusMiddleware.inline] for one-off wrappers.
abstract class SarusMiddleware {
  /// Creates a [SarusMiddleware].
  const new();

  /// Creates a middleware from an inline [handler] function.
  const factory inline(MiddlewareHandler handler) = _InlineMiddleware;

  /// Processes [request] and delegates to [next] when appropriate.
  FutureOr<Response> handle(Request request, NextHandler next);
}

final class _InlineMiddleware extends SarusMiddleware {
  const new(this._handler);

  final MiddlewareHandler _handler;

  @override
  FutureOr<Response> handle(Request request, NextHandler next) {
    return _handler(request, next);
  }
}
