import 'dart:async';

import 'package:relic/relic.dart';

/// Continuation used by class-based Sarus middleware.
typedef NextHandler = Handler;

/// Function signature for inline middleware handlers.
typedef MiddlewareHandler = FutureOr<Result> Function(Request, Handler);

/// Class-based convenience for native Relic middleware.
abstract class SarusMiddleware extends MiddlewareObject {
  /// Creates middleware.
  const new();

  /// Creates middleware from an inline handler.
  const factory inline(MiddlewareHandler handler) = _InlineMiddleware;

  /// Processes a native Relic request and delegates to the next handler.
  FutureOr<Result> handle(Request request, Handler next);

  @override
  Handler call(Handler next) =>
      (request) => handle(request, next);
}

final class _InlineMiddleware extends SarusMiddleware {
  const new(this._handler);
  final MiddlewareHandler _handler;

  @override
  FutureOr<Result> handle(Request request, Handler next) =>
      _handler(request, next);
}
