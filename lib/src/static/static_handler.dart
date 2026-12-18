import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:convert/convert.dart';
import 'package:http_parser/http_parser.dart';
import 'package:mime/mime.dart';
import 'package:path/path.dart' as p;
import 'package:sarus/src/http/http_exception.dart';
import 'package:sarus/src/http/request.dart';
import 'package:sarus/src/http/response.dart';
import 'package:sarus/src/routing/router.dart';

final MimeTypeResolver _defaultMimeTypeResolver = MimeTypeResolver();
final RegExp _byteRangePattern = RegExp(
  r'^bytes=(\d*)-(\d*)$',
  caseSensitive: false,
);

/// Creates a [RouteHandler] that serves static files safely from [rootPath].
///
/// Mount it on a catch-all route (for example,
/// `router.get('/assets/**', createStaticHandler('public'))`) or invoke it
/// directly with a [Request]. When matched by a catch-all route (`**` or
/// `*name`), trailing matched segments from [Request.remaining] are resolved
/// beneath [rootPath]; otherwise segments are decoded from [Request.uri].
///
/// Security guarantees:
/// - Rejects `.`, `..`, NUL bytes (`\x00`), `/`, `\` (and `:` on Windows) in
///   any decoded path segment with `404 Not Found`.
/// - Resolves symbolic links via `resolveSymbolicLinks` and rejects targets
///   that escape [rootPath] unless [serveFilesOutsidePath] is `true`.
/// - Responds with `405 Method Not Allowed` (`Allow: GET, HEAD`) for methods
///   other than `GET` and `HEAD`.
///
/// Caching and routing features:
/// - Resolves MIME types via [contentTypeResolver] (defaults to `package:mime`
///   [MimeTypeResolver]) and optionally sniffs leading header bytes when
///   [useHeaderBytesForContentType] is `true`.
/// - Emits `Last-Modified`, `ETag` (customizable via [generateETag]; return
///   `null` to disable), and `Cache-Control: public, max-age=...` when [maxAge]
///   is specified.
/// - Handles `If-None-Match` (`304`, RFC 9110 weak comparison and `*`) and
///   `If-Modified-Since` (`304`, ignoring malformed HTTP dates).
/// - Supports single byte `Range` requests (`206 Partial Content`,
///   `416 Range Not Satisfiable`, and `Accept-Ranges: bytes`).
/// - Serves [defaultDocument] (for example, `'index.html'`) for directories and
///   issues a `301 Moved Permanently` trailing-slash redirect when the request
///   path omits `'/'`.
/// - Optionally serves [spaFallback] (relative file path inside [rootPath]) for
///   missing `GET`/`HEAD` paths that pass all security checks.
RouteHandler createStaticHandler(
  String rootPath, {
  String? defaultDocument = 'index.html',
  String? spaFallback,
  bool serveFilesOutsidePath = false,
  bool useHeaderBytesForContentType = false,
  MimeTypeResolver? contentTypeResolver,
  FutureOr<String?> Function(File file, FileStat stat)? generateETag,
  Duration? maxAge,
}) {
  final rootDir = Directory(rootPath);
  if (!rootDir.existsSync()) {
    throw ArgumentError.value(
      rootPath,
      'rootPath',
      'Directory does not exist.',
    );
  }
  if (maxAge != null && maxAge.isNegative) {
    throw ArgumentError.value(maxAge, 'maxAge', 'Must be non-negative.');
  }
  if (defaultDocument != null &&
      (defaultDocument.isEmpty ||
          defaultDocument != p.basename(defaultDocument) ||
          !_isValidSegment(defaultDocument))) {
    throw ArgumentError.value(
      defaultDocument,
      'defaultDocument',
      'Must be a plain file name without path separators.',
    );
  }

  final fallbackSegments = spaFallback == null
      ? null
      : _validateRelativeFileSegments(spaFallback, 'spaFallback');
  final resolvedRoot = rootDir.resolveSymbolicLinksSync();
  final mimeResolver = contentTypeResolver ?? _defaultMimeTypeResolver;
  final eTagGenerator = generateETag ?? _defaultETag;

  return (Request request) async {
    if (request.method != 'GET' && request.method != 'HEAD') {
      throw const MethodNotAllowedException('Method Not Allowed', null, [
        'GET',
        'HEAD',
      ]);
    }

    final segments = _extractDecodedSegments(request);
    if (segments == null || !segments.every(_isValidSegment)) {
      return Response.notFound();
    }

    final candidatePath = p.joinAll([resolvedRoot, ...segments]);
    if (!p.isWithin(resolvedRoot, candidatePath) &&
        !p.equals(resolvedRoot, candidatePath)) {
      return Response.notFound();
    }

    final stat = await FileStat.stat(candidatePath);
    File? fileFound;
    FileStat? fileStat;
    var matchedDirectory = false;

    if (stat.type == FileSystemEntityType.file) {
      fileFound = File(candidatePath);
      fileStat = stat;
    } else if (stat.type == FileSystemEntityType.directory) {
      matchedDirectory = true;
      if (defaultDocument != null) {
        final indexPath = p.join(candidatePath, defaultDocument);
        final indexStat = await FileStat.stat(indexPath);
        if (indexStat.type == FileSystemEntityType.file) {
          fileFound = File(indexPath);
          fileStat = indexStat;
        }
      }
    }

    if (fileFound == null && fallbackSegments != null) {
      final fallbackPath = p.joinAll([resolvedRoot, ...fallbackSegments]);
      final fallbackStat = await FileStat.stat(fallbackPath);
      if (fallbackStat.type == FileSystemEntityType.file) {
        fileFound = File(fallbackPath);
        fileStat = fallbackStat;
        matchedDirectory = false;
      }
    }

    if (fileFound == null || fileStat == null) {
      return Response.notFound();
    }

    if (!serveFilesOutsidePath) {
      final String realFilePath;
      try {
        realFilePath = await fileFound.resolveSymbolicLinks();
      } on FileSystemException {
        return Response.notFound();
      }
      if (!p.isWithin(resolvedRoot, realFilePath)) {
        return Response.notFound();
      }
    }

    if (matchedDirectory && !request.uri.path.endsWith('/')) {
      return _trailingSlashRedirect(request.uri);
    }

    return await _serveFile(
      request: request,
      file: fileFound,
      stat: fileStat,
      mimeResolver: mimeResolver,
      useHeaderBytes: useHeaderBytesForContentType,
      generateETag: eTagGenerator,
      maxAge: maxAge,
    );
  };
}

Future<Response> _serveFile({
  required Request request,
  required File file,
  required FileStat stat,
  required MimeTypeResolver mimeResolver,
  required bool useHeaderBytes,
  required FutureOr<String?> Function(File file, FileStat stat) generateETag,
  required Duration? maxAge,
}) async {
  final etag = await generateETag(file, stat);
  final cacheHeaders = <String, Object>{
    HttpHeaders.lastModifiedHeader: formatHttpDate(stat.modified.toUtc()),
    HttpHeaders.etagHeader: ?etag,
    if (maxAge != null)
      HttpHeaders.cacheControlHeader: 'public, max-age=${maxAge.inSeconds}',
  };

  if (_isNotModified(request, etag: etag, lastModified: stat.modified)) {
    return Response.empty(
      statusCode: HttpStatus.notModified,
      headers: cacheHeaders,
    );
  }

  final headerBytes = useHeaderBytes
      ? await _readHeaderBytes(file, stat, mimeResolver.magicNumbersMaxLength)
      : null;
  final mimeType = mimeResolver.lookup(file.path, headerBytes: headerBytes);
  final headers = <String, Object>{
    ...cacheHeaders,
    HttpHeaders.acceptRangesHeader: 'bytes',
    HttpHeaders.contentTypeHeader: ?mimeType,
  };

  final rangeHeader = request.header(HttpHeaders.rangeHeader);
  if (rangeHeader != null) {
    final range = _parseByteRange(rangeHeader.trim(), stat.size);
    if (range != null) {
      if (range.unsatisfiable) {
        return Response.empty(
          statusCode: HttpStatus.requestedRangeNotSatisfiable,
          headers: {
            ...cacheHeaders,
            HttpHeaders.acceptRangesHeader: 'bytes',
            HttpHeaders.contentRangeHeader: 'bytes */${stat.size}',
          },
        );
      }
      final bodyStream = request.method == 'HEAD'
          ? const Stream<List<int>>.empty()
          : file.openRead(range.start, range.end + 1);
      return Response.stream(
        bodyStream,
        statusCode: HttpStatus.partialContent,
        headers: {
          ...headers,
          HttpHeaders.contentRangeHeader:
              'bytes ${range.start}-${range.end}/${stat.size}',
        },
        contentLength: range.end - range.start + 1,
      );
    }
  }

  final bodyStream = request.method == 'HEAD'
      ? const Stream<List<int>>.empty()
      : file.openRead();

  return Response.stream(
    bodyStream,
    headers: headers,
    contentLength: stat.size,
  );
}

({int start, int end, bool unsatisfiable})? _parseByteRange(
  String header,
  int fileSize,
) {
  final match = _byteRangePattern.firstMatch(header);
  if (match == null) {
    return null;
  }

  final startText = match.group(1)!;
  final endText = match.group(2)!;
  if (startText.isEmpty && endText.isEmpty) {
    return null;
  }

  if (startText.isEmpty) {
    final suffixLength = int.tryParse(endText);
    if (suffixLength == null) {
      return null;
    }
    if (fileSize == 0 || suffixLength == 0) {
      return (start: 0, end: 0, unsatisfiable: true);
    }
    final start = suffixLength >= fileSize ? 0 : fileSize - suffixLength;
    return (start: start, end: fileSize - 1, unsatisfiable: false);
  }

  final start = int.tryParse(startText);
  if (start == null) {
    return null;
  }
  if (endText.isEmpty) {
    if (start >= fileSize) {
      return (start: 0, end: 0, unsatisfiable: true);
    }
    return (start: start, end: fileSize - 1, unsatisfiable: false);
  }

  final parsedEnd = int.tryParse(endText);
  if (parsedEnd == null || start > parsedEnd) {
    return null;
  }
  if (start >= fileSize) {
    return (start: 0, end: 0, unsatisfiable: true);
  }
  return (
    start: start,
    end: math.min(parsedEnd, fileSize - 1),
    unsatisfiable: false,
  );
}

Future<List<int>> _readHeaderBytes(
  File file,
  FileStat stat,
  int maxLength,
) async {
  final length = math.min(maxLength, stat.size);
  if (length <= 0) {
    return const [];
  }
  final byteSink = ByteAccumulatorSink();
  await file.openRead(0, length).forEach(byteSink.add);
  return byteSink.bytes;
}

bool _isNotModified(
  Request request, {
  required String? etag,
  required DateTime lastModified,
}) {
  final ifNoneMatch = request.header(HttpHeaders.ifNoneMatchHeader);
  if (ifNoneMatch != null) {
    final trimmed = ifNoneMatch.trim();
    if (trimmed == '*') {
      return true;
    }
    if (etag != null) {
      final serverTag = _weakNormalize(etag);
      for (final candidate in trimmed.split(',')) {
        final token = candidate.trim();
        if (token == '*' || _weakNormalize(token) == serverTag) {
          return true;
        }
      }
    }
    return false;
  }

  final ifModifiedSinceHeader = request.header(
    HttpHeaders.ifModifiedSinceHeader,
  );
  if (ifModifiedSinceHeader == null || ifModifiedSinceHeader.trim().isEmpty) {
    return false;
  }

  final DateTime since;
  try {
    since = parseHttpDate(ifModifiedSinceHeader.trim()).toUtc();
  } on FormatException {
    return false;
  }

  final fileSecond = DateTime.fromMillisecondsSinceEpoch(
    (lastModified.toUtc().millisecondsSinceEpoch ~/ 1000) * 1000,
    isUtc: true,
  );
  return !fileSecond.isAfter(since);
}

String _weakNormalize(String tag) {
  final trimmed = tag.trim();
  if (trimmed.startsWith('W/') || trimmed.startsWith('w/')) {
    return trimmed.substring(2).trim();
  }
  return trimmed;
}

String _defaultETag(File _, FileStat stat) {
  return 'W/"${stat.size}-${stat.modified.toUtc().millisecondsSinceEpoch}"';
}

List<String>? _extractDecodedSegments(Request request) {
  if (request.hasRemaining) {
    return request.remaining;
  }
  final rawSegments = request.uri.path
      .split('/')
      .where((segment) => segment.isNotEmpty);
  final decoded = <String>[];
  for (final segment in rawSegments) {
    try {
      decoded.add(Uri.decodeComponent(segment));
      // Uri.decodeComponent throws ArgumentError on malformed percent-encoding.
      // ignore: avoid_catching_errors
    } on ArgumentError {
      return null;
    }
  }
  return decoded;
}

List<String> _validateRelativeFileSegments(String path, String name) {
  final segments = p.posix.split(path).where((s) => s.isNotEmpty).toList();
  if (path.startsWith('/') ||
      path.startsWith(r'\') ||
      segments.isEmpty ||
      !segments.every(_isValidSegment)) {
    throw ArgumentError.value(
      path,
      name,
      'Must be a safe relative file path inside rootPath.',
    );
  }
  return segments;
}

bool _isValidSegment(String segment) {
  if (segment.isEmpty) {
    return true;
  }
  if (segment == '.' || segment == '..') {
    return false;
  }
  if (segment.contains('/') ||
      segment.contains(r'\') ||
      segment.contains('\x00')) {
    return false;
  }
  if (p.style == p.Style.windows && segment.contains(':')) {
    return false;
  }
  return true;
}

Response _trailingSlashRedirect(Uri uri) {
  final cleanSegments = uri.path
      .split('/')
      .where((segment) => segment.isNotEmpty)
      .toList();
  final safePath = cleanSegments.isEmpty ? '/' : '/${cleanSegments.join('/')}/';
  final location = uri.hasQuery ? '$safePath?${uri.query}' : safePath;
  return Response.movedPermanently(location);
}
