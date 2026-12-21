# Sarus

A lightweight, class-based HTTP backend framework with Relic-backed request and response primitives and a Dart I/O server, managed as a Dart Pub Workspace with Melos.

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
- Class-based composable `SarusRouter` sub-router graph backed by a `PathTrie` (`literal > :param > * > **/*name`) with cycle, duplicate, and collision checks
- `SarusController` (grouped routes) and optional verb-per-method `SarusEndpoint` (`get`, `post`, `put`, `patch`, `delete`, `head`, `options`, automatic `HEAD` fallback and `405` with `Allow`)
- Reusable `SarusMiddleware` (`App → Router → Controller → Endpoint/Route`) with built-in `LoggingMiddleware`, `CorsMiddleware`, `RequestIdMiddleware` (UUID v4), `SecurityHeadersMiddleware`, `BodyLimitMiddleware`, and `TimeoutMiddleware`
- Relic-backed `Request` / `Response` primitives (cached size-limited body decoding, true request streaming, `FormData` & multipart uploads via `mime`/`http_parser`, cookies, Bearer/Basic auth helpers, redirects, and typed `HttpException` JSON responses)
- `SarusConfig`, spec-compliant `CorsConfig` (`OPTIONS` preflight, `Vary: Origin`, credentials), and allowlisted flavor-aware `.env` loading via `SarusEnv`
- Safe static file serving via `createStaticHandler` (traversal & symlink-escape checks, MIME + magic-byte sniffing, `ETag`/`If-None-Match`, `If-Modified-Since`, `Cache-Control`, `HEAD`, `defaultDocument`, `spaFallback`)
- Real-time support via `webSocketHandler` (`WebSocketChannel`, origin CSRF checks, subprotocol negotiation, `pingInterval`) and `Response.hijack` (`StreamChannel`), tracked for graceful shutdown (`1001 Going Away` + `grace` timeout)
- Fast in-memory testing via `Request.test`, `SarusApplication.handle`, and `SarusTestClient`
- Production server options: TLS (`SecurityContext`), `shared` binding, `backlog`, `idleTimeout`, `autoCompress`, `poweredByHeader`, guarded-zone error isolation, `PORT` validation, and graceful `SIGINT`/`SIGTERM` shutdown
- Companion `sarus` CLI (`create`, `module`, `env`, `dev` watcher/restart, and Docker `build` bundles)

Request JSON, text and byte readers share one cached body, including across middleware request copies. Use `request.byteStream()` for incremental, single-use consumption of large bodies. Once unbuffered streaming begins, buffered reads and further streams are unavailable. If a buffered read has already started, `byteStream()` replays that buffer.

## Development

This workspace uses [Melos](https://melos.invertase.dev/) and [`very_good_analysis`](https://pub.dev/packages/very_good_analysis) (with `package:sarus_lint` for templates):

```sh
dart run melos bootstrap
dart run melos format
dart run melos analyze
dart run melos test
```

Or use the `Makefile` shortcuts (`make help`, `make check`, `make serve`, `make cli ARGS="--version"`, `make activate-cli`).
