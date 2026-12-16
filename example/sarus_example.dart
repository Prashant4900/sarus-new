import 'dart:convert';
import 'dart:io';

import 'package:sarus/sarus.dart';

Future<void> main() async {
  final server = SarusServer(
    handler: (request) async {
      if (request.method == 'GET' && request.uri.path == '/') {
        request.response
          ..statusCode = HttpStatus.ok
          ..headers.contentType = ContentType.json
          ..write(jsonEncode({'message': 'Hello from Sarus!'}));
      } else {
        request.response
          ..statusCode = HttpStatus.notFound
          ..headers.contentType = ContentType.json
          ..write(jsonEncode({'error': 'Not Found'}));
      }

      await request.response.close();
    },
  );

  await server.start();
  stdout.writeln('Listening on http://localhost:${server.port}');
}
