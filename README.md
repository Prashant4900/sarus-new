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

Subclass `SarusApplication` inside `lib/`, declare routes on `SarusRouter`, and group config with `SarusConfig` / `SarusEnv`:

```dart
import 'package:sarus/sarus.dart';

class App extends SarusApplication {
  @override
  void routes(SarusRouter router) {
    router.get('/', (_) => Response.json({'message': 'Hello from Sarus!'}));
  }
}

Future<void> main() => Sarus.start(App());
```

Built-in features handled automatically by `SarusApplication`:
- `GET /health` (`{"status":"ok"}`) and `404` JSON fallback
- CORS headers & `OPTIONS` preflight when `cors` (`CorsConfig`) is configured
- Allowlisted, flavor-aware `.env` loading via `SarusEnv`
- Graceful `SIGINT`/`SIGTERM` shutdown and `500` error isolation

## Development

This workspace uses [Melos](https://melos.invertase.dev/) and [`very_good_analysis`](https://pub.dev/packages/very_good_analysis):

```sh
dart run melos bootstrap
dart run melos format
dart run melos analyze
dart run melos test
```

Or use the [Makefile](Makefile) shortcuts (`make help`, `make check`, `make serve`, `make cli ARGS="--version"`, `make activate-cli`).
