import 'dart:convert';
import 'dart:io';

import 'package:sarus/sarus.dart';
import 'package:test/test.dart';

/// Sends a raw HTTP request to `127.0.0.1:[port]` bypassing environment HTTP
/// proxies and returns `(statusCode, bodyBytes, headers)`.
Future<(int, List<int>, HttpHeaders)> sendHttpBytes(
  String method,
  int port,
  String path, {
  Map<String, String>? headers,
  List<int>? body,
  bool followRedirects = true,
  bool autoUncompress = true,
}) async {
  final client = HttpClient()
    ..autoUncompress = autoUncompress
    ..findProxy = (_) => 'DIRECT';
  try {
    final request = await client.open(method, '127.0.0.1', port, path);
    request.followRedirects = followRedirects;
    headers?.forEach(request.headers.set);
    if (body != null) {
      request
        ..contentLength = body.length
        ..add(body);
    }
    final response = await request.close();
    final chunks = <int>[];
    await response.forEach(chunks.addAll);
    return (response.statusCode, chunks, response.headers);
  } finally {
    client.close(force: true);
  }
}

/// Sends a raw HTTP request to `127.0.0.1:[port]` bypassing environment HTTP
/// proxies and returns `(statusCode, bodyText, headers)`.
Future<(int, String, HttpHeaders)> sendHttp(
  String method,
  int port,
  String path, {
  Map<String, String>? headers,
  String? body,
  bool followRedirects = true,
  bool autoUncompress = true,
}) async {
  final (status, bytes, resHeaders) = await sendHttpBytes(
    method,
    port,
    path,
    headers: headers,
    body: body == null ? null : utf8.encode(body),
    followRedirects: followRedirects,
    autoUncompress: autoUncompress,
  );
  return (status, utf8.decode(bytes), resHeaders);
}

/// A buffered response from an HTTP request to the actual server.
typedef TestResponse = ({int statusCode, String body, Headers headers});

/// Sends an HTTP request to a server started for the current test.
typedef TestRequest = Future<TestResponse> Function(
  String method,
  String path, {
  Map<String, String>? headers,
  Object? json,
  String? body,
});

/// Starts the application on a loopback ephemeral port and registers cleanup.
Future<TestRequest> startTestApp(SarusApplication app) async {
  addTearDown(() => app.stop(force: true));
  final server = await app.start(host: InternetAddress.loopbackIPv4, port: 0);
  Future<TestResponse> send(
    String method,
    String path, {
    Map<String, String>? headers,
    Object? json,
    String? body,
  }) async {
    final (status, text, receivedHeaders) = await sendHttp(
      method,
      server.port,
      path,
      headers: {
        ...?headers,
        if (json != null) 'content-type': 'application/json',
      },
      body: json == null ? body : jsonEncode(json),
    );
    final resultHeaders = <String, List<String>>{};
    receivedHeaders.forEach((name, values) => resultHeaders[name] = values);
    return (
      statusCode: status,
      body: text,
      headers: Headers.fromMap(resultHeaders),
    );
  }

  return send;
}
