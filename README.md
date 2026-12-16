# Sarus

A minimal raw HTTP backend library built directly on `dart:io`'s `HttpServer`, managed as a Dart Pub Workspace with Melos.

## Packages

| Package | Path | Description |
| --- | --- | --- |
| `sarus` | `.` | Core raw HTTP server library and `bin/server.dart` entrypoint |
| `sarus_cli` | `sarus_cli/` | CLI package exposing the `sarus` command (`bin/sarus.dart`) |

## Running the Server

Start the built-in server on port `8080` (or override with `PORT`):

```sh
dart run sarus:server
# or
PORT=3000 dart run sarus:server
```

Default endpoints:

- `GET /` — `200 OK` (`text/plain`): `Hello from Sarus!`
- `GET /health` — `200 OK` (`application/json`): `{"status":"ok"}`
- Any other route — `404 Not Found` (`application/json`): `{"error":"Not Found"}`

## Library Usage

Pass a custom `RequestHandler` to `SarusServer` to handle raw `HttpRequest` instances directly:

```dart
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
```

Uncaught exceptions thrown inside a `RequestHandler` are caught by `SarusServer`, logged to `stderr`, and answered with `500 Internal Server Error` when the response can still be written.

## Development

This workspace uses [Melos](https://melos.invertase.dev/) and [`very_good_analysis`](https://pub.dev/packages/very_good_analysis):

```sh
dart run melos bootstrap
dart run melos format
dart run melos analyze
dart run melos test
```

Or use the [Makefile](Makefile) shortcuts (`make help`, `make check`, `make serve`, `make cli ARGS="--version"`, `make activate-cli`).
