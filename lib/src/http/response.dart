import 'dart:convert';
import 'dart:typed_data';

import 'package:relic/relic.dart' as relic;

/// Native response type returned by Relic handlers and middleware.
typedef RelicResponse = relic.Response;

/// Relic response with convenient constructors for common application output.
///
/// All HTTP behavior and body serialization are handled by Relic.
class Response extends relic.Response {
  /// Creates a response with an explicit HTTP status code.
  new(super.statusCode, {super.body, super.headers});

  /// Creates a JSON response, encoded as UTF-8.
  new json(Object? data, {int statusCode = 200, relic.Headers? headers})
    : super(
        statusCode,
        body: relic.Body.fromString(
          jsonEncode(data),
          mimeType: relic.MimeType.json,
        ),
        headers: headers,
      );

  /// Creates a plain text response.
  new text(
    String text, {
    int statusCode = 200,
    relic.Headers? headers,
    Encoding encoding = utf8,
  }) : super(
         statusCode,
         body: relic.Body.fromString(
           text,
           encoding: encoding,
           mimeType: relic.MimeType.plainText,
         ),
         headers: headers,
       );

  /// Creates an HTML response.
  new html(
    String html, {
    int statusCode = 200,
    relic.Headers? headers,
    Encoding encoding = utf8,
  }) : super(
         statusCode,
         body: relic.Body.fromString(
           html,
           encoding: encoding,
           mimeType: relic.MimeType.html,
         ),
         headers: headers,
       );

  /// Creates a binary response using Relic's native body implementation.
  new bytes(
    Uint8List bytes, {
    int statusCode = 200,
    relic.Headers? headers,
    relic.MimeType? mimeType,
  }) : super(
         statusCode,
         body: relic.Body.fromData(bytes, mimeType: mimeType),
         headers: headers,
       );

  /// Creates a streaming response, optionally with a known content length.
  new stream(
    Stream<Uint8List> stream, {
    int statusCode = 200,
    relic.Headers? headers,
    relic.MimeType? mimeType = relic.MimeType.octetStream,
    int? contentLength,
  }) : super(
         statusCode,
         body: relic.Body.fromDataStream(
           stream,
           mimeType: mimeType,
           contentLength: contentLength,
         ),
         headers: headers,
       );

  /// Creates a successful response.
  new ok({super.body, super.headers}) : super.ok();

  /// Creates a permanent redirect.
  new movedPermanently(super.location, {super.body, super.headers})
    : super.movedPermanently();

  /// Creates a temporary redirect.
  new found(super.location, {super.body, super.headers}) : super.found();

  /// Creates a redirect to a different resource after a request.
  new seeOther(super.location, {super.body, super.headers}) : super.seeOther();

  /// Creates an empty successful response.
  new noContent({super.headers}) : super.noContent();

  /// Creates a cache-validation response.
  new notModified({super.headers}) : super.notModified();

  /// Creates a bad request response.
  new badRequest({super.body, super.headers}) : super.badRequest();

  /// Creates an unauthorized response.
  new unauthorized({super.body, super.headers}) : super.unauthorized();

  /// Creates a forbidden response.
  new forbidden({super.body, super.headers}) : super.forbidden();

  /// Creates a not found response.
  new notFound({super.body, super.headers}) : super.notFound();

  /// Creates an internal server error response.
  new internalServerError({super.body, super.headers})
    : super.internalServerError();

  /// Creates a not implemented response.
  new notImplemented({super.body, super.headers}) : super.notImplemented();

  /// Creates a content too large response.
  new contentTooLarge({super.body, super.headers}) : super.contentTooLarge();
}
