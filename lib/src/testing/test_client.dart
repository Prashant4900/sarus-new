import 'package:http_parser/http_parser.dart';
import 'package:sarus/src/core/application.dart';
import 'package:sarus/src/http/request.dart';
import 'package:sarus/src/http/response.dart';

/// Fast in-memory HTTP test client wired directly to a [SarusApplication].
///
/// Dispatches requests through [SarusApplication.handle] without opening TCP
/// sockets, allowing unit and feature tests to exercise routers, controllers,
/// endpoints, middlewares, CORS, and error handling directly in memory.
class SarusTestClient {
  /// Creates a [SarusTestClient] bound to [application], optionally configuring
  /// [defaultHeaders] merged onto every request unless overridden per call.
  new(this.application, {Map<String, Object> defaultHeaders = const {}})
    : defaultHeaders = Map.unmodifiable(defaultHeaders);

  /// Target application invoked by this test client.
  final SarusApplication application;

  /// Default headers applied to outgoing synthetic requests.
  final Map<String, Object> defaultHeaders;

  /// Dispatches a synthetic [method] request to [path] (or [uri]) through
  /// [application].
  Future<Response> send(
    String method,
    String path, {
    Uri? uri,
    Map<String, Object>? headers,
    Map<String, Object?>? queryParameters,
    Object? body,
    Object? json,
    Map<String, String> params = const {},
    List<String>? remaining,
    Map<Type, Object>? locals,
  }) {
    final mergedHeaders = _mergeHeaders(defaultHeaders, headers);
    final resolvedUri = _resolveUri(
      uri ?? Request.parseTestUri(path),
      queryParameters,
    );
    final request = Request.test(
      method: method,
      uri: resolvedUri,
      headers: mergedHeaders.isEmpty ? null : mergedHeaders,
      body: body,
      json: json,
      params: params,
      remaining: remaining,
      locals: locals,
    );
    return application.handle(request);
  }

  /// Sends an in-memory `GET` request to [path].
  Future<Response> get(
    String path, {
    Map<String, Object>? headers,
    Map<String, Object?>? queryParameters,
    Map<Type, Object>? locals,
  }) {
    return send(
      'GET',
      path,
      headers: headers,
      queryParameters: queryParameters,
      locals: locals,
    );
  }

  /// Sends an in-memory `POST` request to [path].
  Future<Response> post(
    String path, {
    Map<String, Object>? headers,
    Map<String, Object?>? queryParameters,
    Object? body,
    Object? json,
    Map<Type, Object>? locals,
  }) {
    return send(
      'POST',
      path,
      headers: headers,
      queryParameters: queryParameters,
      body: body,
      json: json,
      locals: locals,
    );
  }

  /// Sends an in-memory `PUT` request to [path].
  Future<Response> put(
    String path, {
    Map<String, Object>? headers,
    Map<String, Object?>? queryParameters,
    Object? body,
    Object? json,
    Map<Type, Object>? locals,
  }) {
    return send(
      'PUT',
      path,
      headers: headers,
      queryParameters: queryParameters,
      body: body,
      json: json,
      locals: locals,
    );
  }

  /// Sends an in-memory `PATCH` request to [path].
  Future<Response> patch(
    String path, {
    Map<String, Object>? headers,
    Map<String, Object?>? queryParameters,
    Object? body,
    Object? json,
    Map<Type, Object>? locals,
  }) {
    return send(
      'PATCH',
      path,
      headers: headers,
      queryParameters: queryParameters,
      body: body,
      json: json,
      locals: locals,
    );
  }

  /// Sends an in-memory `DELETE` request to [path].
  Future<Response> delete(
    String path, {
    Map<String, Object>? headers,
    Map<String, Object?>? queryParameters,
    Object? body,
    Object? json,
    Map<Type, Object>? locals,
  }) {
    return send(
      'DELETE',
      path,
      headers: headers,
      queryParameters: queryParameters,
      body: body,
      json: json,
      locals: locals,
    );
  }

  /// Sends an in-memory `HEAD` request to [path].
  Future<Response> head(
    String path, {
    Map<String, Object>? headers,
    Map<String, Object?>? queryParameters,
    Map<Type, Object>? locals,
  }) {
    return send(
      'HEAD',
      path,
      headers: headers,
      queryParameters: queryParameters,
      locals: locals,
    );
  }

  /// Sends an in-memory `OPTIONS` request to [path].
  Future<Response> options(
    String path, {
    Map<String, Object>? headers,
    Map<String, Object?>? queryParameters,
    Map<Type, Object>? locals,
  }) {
    return send(
      'OPTIONS',
      path,
      headers: headers,
      queryParameters: queryParameters,
      locals: locals,
    );
  }

  static Map<String, Object> _mergeHeaders(
    Map<String, Object> defaults,
    Map<String, Object>? overrides,
  ) {
    if (defaults.isEmpty && (overrides == null || overrides.isEmpty)) {
      return const {};
    }
    final merged = CaseInsensitiveMap<Object>();
    defaults.forEach((key, value) => merged[key] = value);
    overrides?.forEach((key, value) => merged[key] = value);
    return merged;
  }

  static Uri _resolveUri(Uri base, Map<String, Object?>? queryParameters) {
    if (queryParameters == null || queryParameters.isEmpty) {
      return base;
    }
    final merged = <String, Object>{
      for (final entry in base.queryParametersAll.entries)
        entry.key: entry.value.length == 1 ? entry.value.first : entry.value,
    };
    queryParameters.forEach((key, value) {
      if (value == null) {
        merged.remove(key);
      } else if (value is Iterable<String>) {
        merged[key] = value.toList();
      } else if (value is Iterable<Object?>) {
        merged[key] = value.map((item) => '$item').toList();
      } else {
        merged[key] = '$value';
      }
    });
    return merged.isEmpty
        ? Uri(
            scheme: base.scheme.isEmpty ? null : base.scheme,
            userInfo: base.userInfo.isEmpty ? null : base.userInfo,
            host: base.host.isEmpty ? null : base.host,
            port: base.hasPort ? base.port : null,
            path: base.path,
          )
        : base.replace(queryParameters: merged);
  }
}
