# Sarus

A minimal raw HTTP backend framework built directly on `dart:io`'s `HttpServer`, managed as a Dart Pub Workspace with Melos.

## Packages

| Package | Path | Description |
| --- | --- | --- |
| `sarus` | `.` | Core HTTP server, application lifecycle, config/env, routing, controllers, endpoints, and middleware |
| `sarus_cli` | `packages/sarus_cli/` | CLI package exposing the `sarus` command (`bin/sarus.dart`) |
| `sarus_lint` | `packages/sarus_lint/` | Custom lint and analyzer rules extending `package:lints` for templates and user apps |

## Running the Example Server

Start the `example/` app on port `8080` (or override with `PORT`):

```sh
cd example
dart pub get
dart run bin/server.dart
# or
PORT=3000 dart run bin/server.dart
```

Example endpoints:

- `GET /` — `200 OK` (`application/json`): `{"message":"Hello from Sarus!","env":"development"}`
- `GET /health` — `200 OK` (`application/json`): `{"status":"ok"}`
- `POST /auth/login` — `200 OK` (`application/json`): `{"token":"dev-token","email":"..."}`
- `GET /auth/me` (`Authorization: Bearer dev-token`) — `200 OK` (`application/json`): `{"user":"demo-user"}`
- Any other route — `404 Not Found` (`application/json`): `{"error":"Not Found"}`

## Library Usage

Subclass `SarusApplication` inside `lib/`, wire feature routers (`SarusRouter`), controllers (`SarusController`), optional endpoints (`SarusEndpoint`), and middleware (`SarusMiddleware`):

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

Built-in capabilities:
- Class-based composable `SarusRouter` sub-router graph with `:param` path matching and cycle/collision checks
- `SarusController` (grouped routes) and optional verb-per-method `SarusEndpoint` (`get`, `post`, `put`, `patch`, `delete`, automatic `405`)
- Reusable `SarusMiddleware` (`App → Router → Controller → Endpoint/Route`) and typed `HttpException` JSON responses
- `SarusConfig`, `CorsConfig` (`OPTIONS` preflight + headers), and allowlisted flavor-aware `.env` loading via `SarusEnv`
- Request activity & lifecycle logging via `SarusLogger` and `LoggingMiddleware`
- Built-in `GET /health`, `404` fallback, `500` error isolation, and graceful `SIGINT`/`SIGTERM` shutdown

## Development

This workspace uses [Melos](https://melos.invertase.dev/) and [`very_good_analysis`](https://pub.dev/packages/very_good_analysis) (with `package:sarus_lint` for templates):

```sh
dart run melos bootstrap
dart run melos format
dart run melos analyze
dart run melos test
```

Or use the `Makefile` shortcuts (`make help`, `make check`, `make serve`, `make cli ARGS="--version"`, `make activate-cli`).
