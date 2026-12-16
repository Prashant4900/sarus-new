import 'dart:convert';
import 'dart:io';

/// An HTTP response returned by route handlers.
class Response {
  /// Creates a [Response] with an optional [body], [statusCode], [headers],
  /// and [contentType].
  const new({
    this.statusCode = HttpStatus.ok,
    this.body,
    this.headers = const {},
    this.contentType,
  });

  /// Creates a JSON-encoded response with `Content-Type: application/json`.
  factory json(
    Object? data, {
    int statusCode = HttpStatus.ok,
    Map<String, String> headers = const {},
  }) {
    return Response(
      statusCode: statusCode,
      body: jsonEncode(data),
      headers: headers,
      contentType: ContentType.json,
    );
  }

  /// Creates a plain-text response with `Content-Type: text/plain`.
  factory text(
    String text, {
    int statusCode = HttpStatus.ok,
    Map<String, String> headers = const {},
  }) {
    return Response(
      statusCode: statusCode,
      body: text,
      headers: headers,
      contentType: ContentType.text,
    );
  }

  /// Creates an empty response (defaults to `204 No Content`).
  const new empty({
    this.statusCode = HttpStatus.noContent,
    this.headers = const {},
  }) : body = null,
       contentType = null;

  /// HTTP status code for the response.
  final int statusCode;

  /// Optional response body string.
  final String? body;

  /// Additional HTTP headers to set on the response.
  final Map<String, String> headers;

  /// Optional `Content-Type` header value.
  final ContentType? contentType;

  /// Writes this response to [httpResponse] and closes it.
  Future<void> writeTo(HttpResponse httpResponse) async {
    httpResponse.statusCode = statusCode;
    if (contentType != null) {
      httpResponse.headers.contentType = contentType;
    }
    headers.forEach(httpResponse.headers.set);
    if (body != null) {
      httpResponse.write(body);
    }
    await httpResponse.close();
  }
}
