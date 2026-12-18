import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:sarus/src/http/http_exception.dart';

/// An uploaded file parsed from a `multipart/form-data` request.
class UploadedFile {
  /// Creates an [UploadedFile] backed by raw bytes.
  new({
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

/// Parses an HTTP request body into [FormData].
///
/// Supports `application/x-www-form-urlencoded` and `multipart/form-data`.
/// Throws [BadRequestException] when the `Content-Type` or payload is invalid.
FormData parseFormDataBytes({
  required String? contentTypeHeader,
  required Uint8List bytes,
}) {
  if (contentTypeHeader == null || contentTypeHeader.trim().isEmpty) {
    throw const BadRequestException(
      'Missing Content-Type header for form data.',
    );
  }

  final ContentType contentType;
  try {
    contentType = ContentType.parse(contentTypeHeader);
  } on FormatException {
    throw const BadRequestException('Invalid Content-Type header.');
  }

  if (contentType.mimeType == 'application/x-www-form-urlencoded') {
    final String bodyText;
    try {
      bodyText = utf8.decode(bytes);
    } on FormatException {
      throw const BadRequestException('Invalid UTF-8 form body.');
    }
    return _parseUrlEncoded(bodyText);
  }

  if (contentType.mimeType == 'multipart/form-data') {
    final rawBoundary = contentType.parameters['boundary'];
    final boundary = _unquote(rawBoundary)?.trim();
    if (boundary == null || boundary.isEmpty) {
      throw const BadRequestException('Missing multipart boundary.');
    }
    return _parseMultipart(bytes, boundary);
  }

  throw BadRequestException(
    'Unsupported form Content-Type "${contentType.mimeType}".',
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

FormData _parseMultipart(Uint8List data, String boundary) {
  final delimiter = utf8.encode('--$boundary');
  var cursor = _indexOfBytes(data, delimiter, 0);
  if (cursor == -1) {
    throw const BadRequestException('Malformed multipart body.');
  }

  final fields = <String, String>{};
  final fieldValues = <String, List<String>>{};
  final files = <String, UploadedFile>{};
  final fileValues = <String, List<UploadedFile>>{};

  while (cursor != -1) {
    cursor += delimiter.length;

    // Closing boundary marker `--<boundary>--`.
    if (cursor + 1 < data.length &&
        data[cursor] == 0x2d &&
        data[cursor + 1] == 0x2d) {
      break;
    }

    cursor = _skipBoundaryLineEnding(data, cursor);
    if (cursor >= data.length) {
      break;
    }

    final (headerEnd, separatorLength) = _findHeaderSeparator(data, cursor);
    if (headerEnd == -1) {
      throw const BadRequestException('Malformed multipart part headers.');
    }

    final headerBytes = data.sublist(cursor, headerEnd);
    final partHeaders = _parsePartHeaders(headerBytes);
    final bodyStart = headerEnd + separatorLength;

    final nextDelimiter = _indexOfBytes(data, delimiter, bodyStart);
    if (nextDelimiter == -1) {
      throw const BadRequestException('Unterminated multipart boundary.');
    }

    var bodyEnd = nextDelimiter;
    if (bodyEnd >= 2 &&
        data[bodyEnd - 2] == 0x0d &&
        data[bodyEnd - 1] == 0x0a) {
      bodyEnd -= 2;
    } else if (bodyEnd >= 1 && data[bodyEnd - 1] == 0x0a) {
      bodyEnd -= 1;
    }

    final partBytes = Uint8List.fromList(data.sublist(bodyStart, bodyEnd));
    _recordPart(
      headers: partHeaders,
      partBytes: partBytes,
      fields: fields,
      fieldValues: fieldValues,
      files: files,
      fileValues: fileValues,
    );

    cursor = nextDelimiter;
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
  final disposition = headers['content-disposition'];
  if (disposition == null ||
      !disposition.toLowerCase().startsWith('form-data')) {
    return;
  }

  final params = _parseDispositionParams(disposition);
  final name = params['name'];
  if (name == null || name.isEmpty) {
    return;
  }

  final filename = params['filename'];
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

Map<String, String> _parsePartHeaders(List<int> bytes) {
  final String raw;
  try {
    raw = utf8.decode(bytes);
  } on FormatException {
    throw const BadRequestException('Invalid UTF-8 multipart headers.');
  }

  final headers = <String, String>{};
  for (final line in raw.split(RegExp(r'\r?\n'))) {
    final colon = line.indexOf(':');
    if (colon <= 0) {
      continue;
    }
    final key = line.substring(0, colon).trim().toLowerCase();
    final value = line.substring(colon + 1).trim();
    headers[key] = value;
  }
  return headers;
}

final _dispositionParamPattern = RegExp(
  r';\s*([a-zA-Z0-9_-]+)=("(?:\\.|[^"])*"|[^;\s]*)',
);

Map<String, String> _parseDispositionParams(String header) {
  final params = <String, String>{};
  for (final match in _dispositionParamPattern.allMatches(header)) {
    final key = match.group(1)!.toLowerCase();
    final value = _unquote(match.group(2)) ?? '';
    params[key] = value;
  }
  return params;
}

String? _unquote(String? value) {
  if (value == null) {
    return null;
  }
  if (value.length >= 2 && value.startsWith('"') && value.endsWith('"')) {
    return value
        .substring(1, value.length - 1)
        .replaceAll(r'\"', '"')
        .replaceAll(r'\\', r'\');
  }
  return value;
}

int _skipBoundaryLineEnding(Uint8List data, int index) {
  var cursor = index;
  while (cursor < data.length &&
      (data[cursor] == 0x20 || data[cursor] == 0x09)) {
    cursor++;
  }
  if (cursor + 1 < data.length &&
      data[cursor] == 0x0d &&
      data[cursor + 1] == 0x0a) {
    return cursor + 2;
  }
  if (cursor < data.length && data[cursor] == 0x0a) {
    return cursor + 1;
  }
  return cursor;
}

(int, int) _findHeaderSeparator(Uint8List data, int start) {
  for (var i = start; i < data.length; i++) {
    if (i + 3 < data.length &&
        data[i] == 0x0d &&
        data[i + 1] == 0x0a &&
        data[i + 2] == 0x0d &&
        data[i + 3] == 0x0a) {
      return (i, 4);
    }
    if (i + 1 < data.length && data[i] == 0x0a && data[i + 1] == 0x0a) {
      return (i, 2);
    }
  }
  return (-1, 0);
}

int _indexOfBytes(Uint8List haystack, List<int> needle, int start) {
  final limit = haystack.length - needle.length;
  for (var i = start; i <= limit; i++) {
    var matched = true;
    for (var j = 0; j < needle.length; j++) {
      if (haystack[i + j] != needle[j]) {
        matched = false;
        break;
      }
    }
    if (matched) {
      return i;
    }
  }
  return -1;
}
