import 'dart:typed_data';

/// Signature for resolving a MIME type from a file [path] and optional leading
/// [headerBytes].
typedef MimeTypeLookup = String? Function(
  String path, {
  List<int>? headerBytes,
});

/// Maximum number of leading bytes inspected during header-byte MIME sniffing.
const int maxMimeHeaderBytes = 64;

const Map<String, String> _extensionMimeTypes = {
  // Text & web
  'css': 'text/css; charset=utf-8',
  'csv': 'text/csv; charset=utf-8',
  'cjs': 'application/javascript; charset=utf-8',
  'htm': 'text/html; charset=utf-8',
  'html': 'text/html; charset=utf-8',
  'ics': 'text/calendar; charset=utf-8',
  'js': 'application/javascript; charset=utf-8',
  'json': 'application/json; charset=utf-8',
  'map': 'application/json; charset=utf-8',
  'md': 'text/markdown; charset=utf-8',
  'mjs': 'application/javascript; charset=utf-8',
  'toml': 'application/toml; charset=utf-8',
  'tsv': 'text/tab-separated-values; charset=utf-8',
  'txt': 'text/plain; charset=utf-8',
  'vtt': 'text/vtt; charset=utf-8',
  'wasm': 'application/wasm',
  'webmanifest': 'application/manifest+json; charset=utf-8',
  'xml': 'application/xml; charset=utf-8',
  'yaml': 'application/yaml; charset=utf-8',
  'yml': 'application/yaml; charset=utf-8',

  // Images
  'avif': 'image/avif',
  'bmp': 'image/bmp',
  'gif': 'image/gif',
  'heic': 'image/heic',
  'ico': 'image/x-icon',
  'jpeg': 'image/jpeg',
  'jpg': 'image/jpeg',
  'png': 'image/png',
  'svg': 'image/svg+xml',
  'tif': 'image/tiff',
  'tiff': 'image/tiff',
  'webp': 'image/webp',

  // Audio & video
  'aac': 'audio/aac',
  'avi': 'video/x-msvideo',
  'flac': 'audio/flac',
  'm4a': 'audio/mp4',
  'm4v': 'video/mp4',
  'mov': 'video/quicktime',
  'mp3': 'audio/mpeg',
  'mp4': 'video/mp4',
  'oga': 'audio/ogg',
  'ogg': 'audio/ogg',
  'ogv': 'video/ogg',
  'wav': 'audio/wav',
  'webm': 'video/webm',

  // Fonts
  'eot': 'application/vnd.ms-fontobject',
  'otf': 'font/otf',
  'ttf': 'font/ttf',
  'woff': 'font/woff',
  'woff2': 'font/woff2',

  // Documents & archives
  '7z': 'application/x-7z-compressed',
  'br': 'application/x-brotli',
  'doc': 'application/msword',
  'docx':
      'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  'gz': 'application/gzip',
  'pdf': 'application/pdf',
  'ppt': 'application/vnd.ms-powerpoint',
  'pptx': 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
  'tar': 'application/x-tar',
  'xls': 'application/vnd.ms-excel',
  'xlsx': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  'zip': 'application/zip',
  'zst': 'application/zstd',
};

/// Resolves a MIME type for [path], preferring magic-byte signatures from
/// [headerBytes] when supplied and falling back to the file extension.
String? lookupMimeType(String path, {List<int>? headerBytes}) {
  if (headerBytes != null && headerBytes.isNotEmpty) {
    final sniffed = _sniffMagicBytes(headerBytes);
    if (sniffed != null) {
      return sniffed;
    }
  }

  final separatorIndex = path.lastIndexOf(RegExp(r'[/\\]'));
  final fileName = separatorIndex == -1
      ? path
      : path.substring(separatorIndex + 1);
  final dotIndex = fileName.lastIndexOf('.');
  if (dotIndex == -1 || dotIndex == fileName.length - 1) {
    return null;
  }
  final ext = fileName.substring(dotIndex + 1).toLowerCase();
  return _extensionMimeTypes[ext];
}

String? _sniffMagicBytes(List<int> bytes) {
  if (_startsWith(bytes, const [
    0x89,
    0x50,
    0x4E,
    0x47,
    0x0D,
    0x0A,
    0x1A,
    0x0A,
  ])) {
    return 'image/png';
  }
  if (_startsWith(bytes, const [0xFF, 0xD8, 0xFF])) {
    return 'image/jpeg';
  }
  if (_startsWithAscii(bytes, 'GIF87a') || _startsWithAscii(bytes, 'GIF89a')) {
    return 'image/gif';
  }
  if (bytes.length >= 12 &&
      _startsWithAscii(bytes, 'RIFF') &&
      _matchesAsciiAt(bytes, 8, 'WEBP')) {
    return 'image/webp';
  }
  if (_startsWithAscii(bytes, '%PDF-')) {
    return 'application/pdf';
  }
  if (_startsWith(bytes, const [0x00, 0x61, 0x73, 0x6D])) {
    return 'application/wasm';
  }
  if (_startsWith(bytes, const [0x1F, 0x8B])) {
    return 'application/gzip';
  }
  if (_startsWith(bytes, const [0x50, 0x4B, 0x03, 0x04]) ||
      _startsWith(bytes, const [0x50, 0x4B, 0x05, 0x06]) ||
      _startsWith(bytes, const [0x50, 0x4B, 0x07, 0x08])) {
    return 'application/zip';
  }
  if (_startsWith(bytes, const [0x42, 0x4D])) {
    return 'image/bmp';
  }
  if (_startsWith(bytes, const [0x00, 0x00, 0x01, 0x00])) {
    return 'image/x-icon';
  }
  if (bytes.length >= 8 && _matchesAsciiAt(bytes, 4, 'ftyp')) {
    return 'video/mp4';
  }
  if (_startsWithAscii(bytes, 'OggS')) {
    return 'audio/ogg';
  }
  if (_startsWithAscii(bytes, 'fLaC')) {
    return 'audio/flac';
  }

  final preview = _asciiPrefixLower(bytes);
  final trimmed = preview.trimLeft();
  if (trimmed.startsWith('<!doctype html') || trimmed.startsWith('<html')) {
    return 'text/html; charset=utf-8';
  }
  if (trimmed.startsWith('<svg') ||
      (trimmed.startsWith('<?xml') && trimmed.contains('<svg'))) {
    return 'image/svg+xml';
  }
  return null;
}

bool _startsWith(List<int> bytes, List<int> prefix) {
  if (bytes.length < prefix.length) {
    return false;
  }
  for (var i = 0; i < prefix.length; i++) {
    if (bytes[i] != prefix[i]) {
      return false;
    }
  }
  return true;
}

bool _startsWithAscii(List<int> bytes, String text) {
  return _matchesAsciiAt(bytes, 0, text);
}

bool _matchesAsciiAt(List<int> bytes, int offset, String text) {
  if (bytes.length < offset + text.length) {
    return false;
  }
  for (var i = 0; i < text.length; i++) {
    if (bytes[offset + i] != text.codeUnitAt(i)) {
      return false;
    }
  }
  return true;
}

String _asciiPrefixLower(List<int> bytes) {
  final end = bytes.length < maxMimeHeaderBytes
      ? bytes.length
      : maxMimeHeaderBytes;
  final data = Uint8List(end);
  for (var i = 0; i < end; i++) {
    final byte = bytes[i];
    data[i] = (byte >= 0x41 && byte <= 0x5A) ? byte + 0x20 : byte;
  }
  return String.fromCharCodes(data);
}
