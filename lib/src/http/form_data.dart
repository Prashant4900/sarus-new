import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:async/async.dart';
import 'package:http_parser/http_parser.dart';
import 'package:meta/meta.dart';
import 'package:mime/mime.dart';
import 'package:sarus/src/http/http_exception.dart';

/// An uploaded file parsed from a `multipart/form-data` request.
@immutable
class UploadedFile {
  /// Creates an [UploadedFile] backed by raw bytes.
  const new({
    required this.name,
    required this.filename,
    required this.contentType,
    required this._bytes,
  });

  /// Form field name associated with this file.
  final String name;

  /// Original filename reported by the client.
  final String filename;

  /// Parsed `Content-Type` of this multipart part.
  final ContentType contentType;

  final Uint8List _bytes;

  /// Size of the uploaded file in bytes.
  int get length => _bytes.length;

  /// Returns the uploaded bytes.
  Future<Uint8List> readAsBytes() async => _bytes;

  /// Decodes the uploaded bytes using [encoding] (defaults to UTF-8).
  Future<String> readAsString({Encoding encoding = utf8}) async {
    try {
      return encoding.decode(_bytes);
    } on FormatException {
      throw const BadRequestException(
        'Invalid text encoding in uploaded file.',
      );
    }
  }

  /// Streams the uploaded bytes.
  Stream<List<int>> openRead() =>
      _bytes.isEmpty ? const Stream.empty() : Stream<List<int>>.value(_bytes);
}

/// Parsed fields and files from `application/x-www-form-urlencoded` or
/// `multipart/form-data` request bodies.
@immutable
class FormData with MapMixin<String, String> {
  /// Creates a [FormData] container.
  new({
    Map<String, String> fields = const {},
    Map<String, List<String>> fieldValues = const {},
    Map<String, UploadedFile> files = const {},
    Map<String, List<UploadedFile>> fileValues = const {},
  }) : _fields = Map.unmodifiable(fields),
       fieldValues = Map.unmodifiable({
         for (final entry in fieldValues.entries)
           entry.key: List<String>.unmodifiable(entry.value),
       }),
       files = Map.unmodifiable(files),
       fileValues = Map.unmodifiable({
         for (final entry in fileValues.entries)
           entry.key: List<UploadedFile>.unmodifiable(entry.value),
       });

  final Map<String, String> _fields;

  /// All submitted text values keyed by field name (supports repeated fields).
  final Map<String, List<String>> fieldValues;

  /// First (or latest) uploaded file per field name.
  final Map<String, UploadedFile> files;

  /// All uploaded files keyed by field name (supports multiple file inputs).
  final Map<String, List<UploadedFile>> fileValues;

  /// Read-only view of single-value form text fields.
  Map<String, String> get fields => _fields;

  @override
  String? operator [](Object? key) => _fields[key];

  @override
  void operator []=(String key, String value) {
    throw UnsupportedError('FormData is read-only.');
  }

  @override
  void clear() {
    throw UnsupportedError('FormData is read-only.');
  }

  @override
  Iterable<String> get keys => _fields.keys;

  @override
  String? remove(Object? key) {
    throw UnsupportedError('FormData is read-only.');
  }
}

/// Parses an HTTP request body into [FormData] using `package:http_parser` and
/// `package:mime`.
///
/// Supports `application/x-www-form-urlencoded` and `multipart/form-data`.
/// Throws [BadRequestException] when the `Content-Type` or payload is invalid.
Future<FormData> parseFormDataBytes({
  required String? contentTypeHeader,
  required Uint8List bytes,
}) async {
  if (contentTypeHeader == null || contentTypeHeader.trim().isEmpty) {
    throw const BadRequestException(
      'Missing Content-Type header for form data.',
    );
  }

  final MediaType mediaType;
  try {
    mediaType = MediaType.parse(contentTypeHeader);
  } on FormatException {
    throw const BadRequestException('Invalid Content-Type header.');
  }

  if (mediaType.mimeType == 'application/x-www-form-urlencoded') {
    final String bodyText;
    try {
      bodyText = utf8.decode(bytes);
    } on FormatException {
      throw const BadRequestException('Invalid UTF-8 form body.');
    }
    return _parseUrlEncoded(bodyText);
  }

  if (mediaType.mimeType == 'multipart/form-data') {
    final boundary = mediaType.parameters['boundary']?.trim();
    if (boundary == null || boundary.isEmpty) {
      throw const BadRequestException('Missing multipart boundary.');
    }
    return await _parseMultipart(bytes, boundary);
  }

  throw BadRequestException(
    'Unsupported form Content-Type "${mediaType.mimeType}".',
  );
}

FormData _parseUrlEncoded(String body) {
  if (body.isEmpty) {
    return FormData();
  }
  final Uri parsed;
  try {
    parsed = Uri(query: body);
  } on FormatException {
    throw const BadRequestException('Invalid URL-encoded form body.');
  }

  final fields = <String, String>{};
  final fieldValues = <String, List<String>>{};
  parsed.queryParametersAll.forEach((key, values) {
    if (values.isNotEmpty) {
      fields[key] = values.last;
      fieldValues[key] = values;
    }
  });

  return FormData(fields: fields, fieldValues: fieldValues);
}

Future<FormData> _parseMultipart(Uint8List data, String boundary) async {
  final fields = <String, String>{};
  final fieldValues = <String, List<String>>{};
  final files = <String, UploadedFile>{};
  final fileValues = <String, List<UploadedFile>>{};

  final parts = MimeMultipartTransformer(boundary)
      .bind(Stream<List<int>>.value(data));
  try {
    await for (final part in parts) {
      final partBytes = await collectBytes(part);
      _recordPart(
        headers: part.headers,
        partBytes: partBytes,
        fields: fields,
        fieldValues: fieldValues,
        files: files,
        fileValues: fileValues,
      );
    }
  } on MimeMultipartException {
    throw const BadRequestException('Malformed multipart body.');
  }

  return FormData(
    fields: fields,
    fieldValues: fieldValues,
    files: files,
    fileValues: fileValues,
  );
}

void _recordPart({
  required Map<String, String> headers,
  required Uint8List partBytes,
  required Map<String, String> fields,
  required Map<String, List<String>> fieldValues,
  required Map<String, UploadedFile> files,
  required Map<String, List<UploadedFile>> fileValues,
}) {
  final rawDisposition = headers['content-disposition'];
  if (rawDisposition == null) {
    return;
  }

  final HeaderValue disposition;
  try {
    disposition = HeaderValue.parse(rawDisposition);
  } on FormatException {
    throw const BadRequestException('Invalid Content-Disposition header.');
  }
  if (disposition.value.toLowerCase() != 'form-data') {
    return;
  }

  final name = disposition.parameters['name'];
  if (name == null || name.isEmpty) {
    return;
  }

  final filename = disposition.parameters['filename'];
  if (filename != null) {
    final rawType = headers['content-type'] ?? ContentType.binary.toString();
    final ContentType partType;
    try {
      partType = ContentType.parse(rawType);
    } on FormatException {
      throw const BadRequestException('Invalid multipart part Content-Type.');
    }

    final uploaded = UploadedFile(
      name: name,
      filename: filename,
      contentType: partType,
      bytes: partBytes,
    );
    files[name] = uploaded;
    fileValues.putIfAbsent(name, () => []).add(uploaded);
    return;
  }

  final String value;
  try {
    value = utf8.decode(partBytes);
  } on FormatException {
    throw const BadRequestException('Invalid UTF-8 multipart field value.');
  }
  fields[name] = value;
  fieldValues.putIfAbsent(name, () => []).add(value);
}
