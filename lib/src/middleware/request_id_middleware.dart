import 'dart:convert';
import 'dart:math';

import 'package:meta/meta.dart';
import 'package:relic/relic.dart';

/// Typed request-scoped correlation identifier stored by [RequestIdMiddleware].
@immutable
final class RequestId {
  /// Creates a [RequestId] wrapping [value].
  const new(this.value);

  /// Correlation ID string.
  final String value;

  @override
  String toString() => value;
}

/// Request-scoped correlation identifier.
final requestId = ContextProperty<RequestId>();

/// Middleware that propagates or generates a request correlation ID header
/// (`X-Request-Id` by default), exposes it via `requestId.get(request)`, and
/// echoes it on the outgoing response. Generated IDs are opaque URL-safe
/// strings containing 128 bits of randomness.
class RequestIdMiddleware extends MiddlewareObject {
  /// Creates a [RequestIdMiddleware].
  const new({
    this.headerName = 'X-Request-Id',
    this.maxLength = 128,
    this._generator,
  });

  /// Header name read from requests and written to responses.
  final String headerName;

  /// Maximum accepted length for client-supplied request IDs.
  final int maxLength;

  final String Function()? _generator;

  static final _random = Random.secure();

  static String _generateId() => base64Url
      .encode(List<int>.generate(16, (_) => _random.nextInt(256)))
      .replaceAll('=', '');

  @override
  Handler call(Handler next) => (request) async {
    final incoming = request.headers[headerName]?.firstOrNull?.trim();
    final id =
        (incoming != null &&
            incoming.isNotEmpty &&
            incoming.length <= maxLength)
        ? incoming
        : (_generator ?? _generateId)();

    requestId[request] = RequestId(id);
    final response = await next(request);
    return response is Response
        ? response.copyWith(
            headers: response.headers.transform(
              (headers) => headers[headerName] = [id],
            ),
          )
        : response;
  };
}
