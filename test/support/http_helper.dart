import 'dart:convert';
import 'dart:io';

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
      request.add(body);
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
