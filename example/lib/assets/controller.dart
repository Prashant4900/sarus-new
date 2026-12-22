import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:sarus/sarus.dart';

import '../data/mock_database.dart';
import 'endpoint.dart';

/// Serves public store files and mounts authenticated upload endpoints.
class AssetsController extends SarusController {
  const new({
    required this.database,
    required this.publicDirectory,
    required this.uploadStorage,
  });

  final MockDatabase database;
  final Directory publicDirectory;
  final UploadStorage uploadStorage;

  @override
  List<SarusEndpoint> get endpoints => [
    UploadEndpoint(database: database, storage: uploadStorage),
    InspectEndpoint(database: database),
  ];

  @override
  void routes(RelicRouter router) {
    router.injectAt(
      '/public',
      StaticHandler.directory(
        publicDirectory,
        cacheControl: (_, _) => CacheControlHeader(maxAge: 60),
      ),
    );
    router.get(
      '/raw',
      (_) => Hijack((channel) async {
        // This reference route illustrates direct channel ownership. Relic
        // hands the connection to the handler, which writes the entire reply.
        final body = utf8.encode('Sarus raw connection\n');
        channel.sink.add(
          Uint8List.fromList(
            utf8.encode(
              'HTTP/1.1 200 OK\r\n'
              'Content-Type: text/plain\r\n'
              'Content-Length: ${body.length}\r\n'
              'Connection: close\r\n\r\n',
            ),
          ),
        );
        channel.sink.add(Uint8List.fromList(body));
        await channel.sink.close();
      }),
    );
  }
}
