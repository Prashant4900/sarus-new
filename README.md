# Sarus

An opinionated Dart backend starter toolkit powered by Relic. Sarus provides project conventions, application setup, developer tooling and small convenience APIs. Relic owns the HTTP engine.

## Packages

| Package | Path | Description |
| --- | --- | --- |
| `sarus` | `.` | Application conventions, configuration, feature organization and DX helpers |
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
  void routes(RelicRouter router) {
    router.get('/', (_) => Response.json({'message': 'Hello from Sarus!'}));
  }
}

Future<void> main() => Sarus.start(App());
```

The `package:sarus/sarus.dart` entry point re-exports Relic’s public API. `Response` extends the native response with `Response.json()`, `Response.text()`, `Response.html()`, `Response.bytes()` and `Response.stream()`. Use `RelicResponse` when working with responses from any native or Sarus handler, such as in middleware. Native `Request` supports `request.json()` and `request.jsonMap(maxLength: ...)` through extensions. Bodies follow Relic’s single-read contract.

Sarus provides:

- Optional class-based feature organization with `SarusRouter`, `SarusController`, and `SarusEndpoint`. Endpoints declare `Map<Method, Handler> handlers`.
- Configuration, CORS, structured logging, request IDs, security headers, timeouts and rate limiting.
- Environment configuration and generated typed environment values.
- In-process `SarusTestClient` using Relic's public adapter contracts. Use a network test for framing and upgrades.
- CLI commands for project and module scaffolding, environment generation, hot restart and Docker builds.

Use Relic's native `StaticHandler`, form processing, `WebSocketUpgrade`, `Hijack`, body streaming and server configuration APIs. See the [Relic documentation](https://docs.dartrelic.dev/) and the [migration plan](RELIC_MIGRATION_PLAN.md).

## Development

This workspace uses [Melos](https://melos.invertase.dev/) and [`very_good_analysis`](https://pub.dev/packages/very_good_analysis) (with `package:sarus_lint` for templates):

```sh
dart run melos bootstrap
dart run melos format
dart run melos analyze
dart run melos test
```

Or use the `Makefile` shortcuts (`make help`, `make check`, `make serve`, `make cli ARGS="--version"`, `make activate-cli`).
