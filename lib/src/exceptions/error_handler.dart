import 'dart:async';

import 'package:relic/relic.dart';
import 'package:sarus/src/exceptions/http_exception.dart';

/// Recovers application failures within the middleware pipeline.
Middleware recoverApplicationErrors(
  FutureOr<Response> Function(Request, Object, StackTrace) onError,
) =>
    (next) => (request) async {
      try {
        return await next(request);
      } on HttpException catch (error) {
        return error.toResponse();
      } on HeaderException {
        rethrow;
      } on FormException {
        rethrow;
      } on MaxBodySizeExceeded {
        rethrow;
      } on Object catch (error, stackTrace) {
        return await onError(request, error, stackTrace);
      }
    };
