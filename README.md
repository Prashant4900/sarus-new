# Sarus

A minimal raw HTTP backend library built directly on `dart:io`'s `HttpServer`, managed as a Dart Pub Workspace with Melos.

## Packages

| Package | Path | Description |
| --- | --- | --- |
| `sarus` | `.` | Core raw HTTP backend library (`SarusServer`, `SarusApplication`, `Sarus`) |
| `sarus_cli` | `packages/sarus_cli/` | CLI package exposing the `sarus` command (`bin/sarus.dart`) |
| `sarus_lint` | `packages/sarus_lint/` | Custom lint and analyzer rules extending `very_good_analysis` |

## Running the Example Server

Start the [example](example/) app on port `8080` (or override with `PORT`):

```sh
cd example
dart pub get
dart run bin/server.dart
# or
PORT=3000 dart run bin/server.dart
```

Example endpoints:

- `GET /` — `200 OK` (`application/json`): `{"message":"Hello from Sarus!"}`
- `GET /health` — `200 OK` (`application/json`): `{"status":"ok"}`
- Any other route — `404 Not Found` (`application/json`): `{"error":"Not Found"}`

## Library Usage

Subclass `SarusApplication` inside `lib/` and start it with `Sarus.start`:

```dart
import 'dart:convert';
import 'dart:io';

import 'package:sarus/sarus.dart';

class App extends SarusApplication {
  @override
  Future<void> handleRequest(HttpRequest request) async {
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
  }
}

Future<void> main() => Sarus.start(App());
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
