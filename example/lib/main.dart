import 'dart:convert';
import 'dart:io';

import 'package:sarus/sarus.dart';

/// Example Sarus application.
class App extends SarusApplication {
  @override
  Future<void> setup() async {
    // Initialize dependencies, configuration, or database connections here.
  }

  @override
  Future<void> handleRequest(HttpRequest request) async {
    final path = request.uri.path;
    final method = request.method;

    if (method == 'GET' && path == '/') {
      request.response
        ..statusCode = HttpStatus.ok
        ..headers.contentType = ContentType.json
        ..write(jsonEncode({'message': 'Hello from Sarus!'}));
    } else if (method == 'GET' && path == '/health') {
      request.response
        ..statusCode = HttpStatus.ok
        ..headers.contentType = ContentType.json
        ..write(jsonEncode({'status': 'ok'}));
    } else {
      request.response
        ..statusCode = HttpStatus.notFound
        ..headers.contentType = ContentType.json
        ..write(jsonEncode({'error': 'Not Found'}));
    }

    await request.response.close();
  }
}
