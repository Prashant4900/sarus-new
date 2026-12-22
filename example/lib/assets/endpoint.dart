import 'package:sarus/sarus.dart';

import '../auth/middleware.dart';
import '../data/mock_database.dart';

const _maxUploadBytes = 1024 * 1024;

/// Inspects a single multipart upload using native Relic storage and limits.
class UploadEndpoint extends SarusEndpoint {
  const new({required this.database, required this.storage});

  final MockDatabase database;
  final UploadStorage storage;

  @override
  String get path => '/upload';

  @override
  List<MiddlewareObject> get middlewares => [AuthMiddleware(database)];

  @override
  Map<Method, Handler> get handlers => {Method.post: _upload};

  Future<Response> _upload(Request request) async {
    final form = await request.multipartForm(
      limits: const FormLimits(
        maxBodySize: _maxUploadBytes + 16 * 1024,
        maxFileSize: _maxUploadBytes,
        maxTotalFileSize: _maxUploadBytes,
        maxFileCount: 1,
        maxFieldCount: 1,
        maxFieldSize: 1024,
      ),
      uploadStorage: storage,
    );
    try {
      final label = form.fields.get(const StringFormField('label'));
      final file = form.files.get(const FormFile('file'));
      final bytes = await file.read().fold<int>(
        0,
        (size, chunk) => size + chunk.length,
      );
      return Response.json({
        'label': label,
        'filename': file.filename,
        'bytes': bytes,
        'contentType': file.bodyType?.mimeType.toHeaderValue(),
      });
    } finally {
      await form.dispose();
    }
  }
}

/// Counts an incoming stream without buffering the entire request body.
class InspectEndpoint extends SarusEndpoint {
  const new({required this.database});

  final MockDatabase database;

  @override
  String get path => '/inspect';

  @override
  List<MiddlewareObject> get middlewares => [AuthMiddleware(database)];

  @override
  Map<Method, Handler> get handlers => {Method.post: _inspect};

  Future<Response> _inspect(Request request) async {
    final bytes = await request
        .read(maxLength: _maxUploadBytes)
        .fold<int>(0, (size, chunk) => size + chunk.length);
    return Response.json({'bytes': bytes});
  }
}
