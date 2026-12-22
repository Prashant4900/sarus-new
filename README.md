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

The [example app](example/README.md) includes seven modules, seeded mock data,
demo authentication, integration tests, and a Postman collection. Start with
`GET /`, `GET /health`, or `GET /catalog`.

## Library Usage

Subclass `SarusApplication` inside `lib/`, wire feature routers (`SarusRouter`), controllers (`SarusController`), optional endpoints (`SarusEndpoint`), and native Relic middleware (`MiddlewareObject`):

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

### Feature routing and middleware

Register routes on a native `RelicRouter` with `get`, `post`, `anyOf`, `group`, and `use`. `SarusRouter` and `SarusController` organize these registrations around a URL prefix. `SarusEndpoint` groups explicit `Method`-to-handler registrations, including `HEAD` and `OPTIONS`.

```dart
class UsersController extends SarusController {
  @override
  String get prefix => '/users';

  @override
  void routes(RelicRouter router) {
    router.get('/:id', (request) => Response.json({
      'id': request.rawPathParameters[#id],
    }));
  }
}
```

Use Relic's `MiddlewareObject` in class-based middleware lists. Implement
`Handler call(Handler next)` with native `createMiddleware()` or a handler
closure. Native functional middleware can also be registered with
`router.use`. Lists run in declaration order and responses unwind in reverse
order. Application middleware runs on every request, including 404 and 405
responses. Router and controller middleware use native `injectIn` semantics,
with the group's URL prefix as the default scope. Endpoint middleware applies
only to that endpoint's declared handlers. Relic handles path precedence,
wildcard conflicts, route parameters, duplicate methods, `Allow`, and `HEAD`
fallback.

Application CORS configuration supplies OPTIONS fallback for routes without an explicit OPTIONS match. Explicit OPTIONS handlers retain their response status. Sarus application exceptions and unexpected application errors are recovered inside the global middleware pipeline; native Relic protocol, form and body-limit errors remain under Relic's error handling.

Application configuration classes are ordinary Dart classes. `CorsConfig`
selects the application policy and delegates header serialization and Vary
handling to Relic's typed headers. `HttpException` accepts native `Headers`,
and method and retry exceptions use native `Allow` and `RetryAfterHeader`
types. The example's auth middleware uses Relic's typed bearer parser.

Framework-defined exceptions share the public `SarusException` base and its
`message` accessor. HTTP exceptions retain their response status, headers and
optional details. `SarusEnvException` exposes the aggregated validation errors
through `errors`. Unexpected request errors are handled through
`SarusApplication.onError`, and startup validation failures propagate to the caller.

### Application lifecycle

Override `setup()` to initialize services and `dispose()` to release them.
Sarus initializes the handler once per application lifecycle. Startup failures dispose
partial resources so a subsequent start can retry. Implementations of
`dispose()` should tolerate incomplete setup.

`Sarus.start(App())` starts the application using its configured host and port
and closes it on SIGINT or SIGTERM. Default application getters read `HOST`
and `PORT`; generated applications resolve them through `AppEnv`. For manual control, use `app.start()` and
`await app.stop()`. The returned native `RelicServer` exposes `port` and
`connectionsInfo()`. Use `app.stop()` to release application resources as
well as network connections. Concurrent stop calls share the first call's
shutdown policy. After shutdown completes, the same application can start
again and run setup afresh.

Override `host`, `port`, `securityContext`, `shared`, and
`shutdownGracePeriod` as needed. Relic manages HTTP connection draining,
WebSocket going-away closes, hijacked channels and forced closure. By default
graceful shutdown waits for active exchanges. Set a grace period to bound
the wait, or use `app.stop(force: true)` for immediate connection closure.
Forced shutdown cannot cancel arbitrary Dart futures already executing in
application handlers.

Sarus provides:

- Optional class-based feature organization with `SarusRouter`, `SarusController`, and `SarusEndpoint`. Endpoints declare `Map<Method, Handler> handlers`.
- Configuration, CORS, native Relic logging, request IDs, security headers, timeouts and rate limiting.
- Environment configuration and generated typed environment values.
- API integration tests start the application on an ephemeral loopback port and use Dart's native `HttpClient`.
- CLI commands for project and module scaffolding, environment generation, hot restart and Docker builds.

Request IDs are opaque URL-safe strings generated with Dart's secure random
source. Existing incoming IDs are propagated. For deterministic rate-limit
tests, pass a `now` function to `InMemoryRateLimitStore`.

### Source organization

The core public entrypoint is `package:sarus/sarus.dart`. Implementation
folders have distinct responsibilities.

| Folder | Responsibility |
| --- | --- |
| `lib/src/core/` | Application composition, lifecycle and process startup |
| `lib/src/config/` | Typed environment loading and configuration policies |
| `lib/src/http/` | Native Relic request and response conveniences |
| `lib/src/middleware/` | Individual application middleware policies |
| `lib/src/exceptions/` | Shared exception types and request error recovery |
| `lib/src/routing/` | Feature routers, controllers and endpoints |
| `packages/sarus_cli/lib/src/` | Commands, environment generation, build staging, development runner and templates |
| `example/lib/` | Feature modules, shared data, application config and generated environment bindings |

### Logging

Sarus uses Relic's `logMessage` and `logRequests` directly for application and
request activity. Override `Logger get logger` on your application to choose
an output format or connect another logging service. For example, the native
callback can emit JSON records using the Dart SDK:

```dart
import 'dart:convert';
import 'dart:io';

import 'package:sarus/sarus.dart';

class App extends SarusApplication {
  @override
  Logger get logger => (message, {stackTrace, type = LoggerType.info}) {
    final sink = type == LoggerType.error ? stderr : stdout;
    sink.writeln(jsonEncode({
      'level': type.name,
      'message': message,
      if (stackTrace != null) 'stackTrace': '$stackTrace',
    }));
  };
}
```

Set `logRequests` to `false` to disable request logs. Relic logs returned HTTP
statuses as informational messages and exceptions as errors. Upgrade result
messages are generated before the server validates the handshake. Relic's
internal transport logging continues to use its own `logMessage` function.

Use Relic's native `StaticHandler`, form processing, `WebSocketUpgrade`, `Hijack`, body streaming and server configuration APIs. The example uses each of these APIs directly, including temporary upload cleanup, an authenticated live order feed and a streamed report. See the [example routes](example/README.md), [Relic documentation](https://docs.dartrelic.dev/) and the [migration plan](RELIC_MIGRATION_PLAN.md).

## Development

This workspace uses [Melos](https://melos.invertase.dev/) and [`very_good_analysis`](https://pub.dev/packages/very_good_analysis) (with `package:sarus_lint` for templates):

```sh
dart run melos bootstrap
dart run melos format
dart run melos analyze
dart run melos test
```

Or use the `Makefile` shortcuts (`make help`, `make check`, `make serve`, `make cli ARGS="--version"`, `make activate-cli`).
