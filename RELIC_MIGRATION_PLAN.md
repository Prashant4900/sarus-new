# Sarus Relic integration plan

## Current direction (2026-12-21)

Sarus is an opinionated backend starter and tooling layer. The public Relic package owns HTTP request and response primitives, routing, middleware composition, parsing, static delivery, upgrades, and network lifecycle. Sarus owns template conventions, application configuration, optional feature classes, JSON helpers, policy middleware, CLI and linting. Breaking changes to the early-stage Sarus HTTP APIs are accepted.

## Milestones

| Phase | Status | Outcome |
| --- | --- | --- |
| M1 | Complete | Isolated Relic 2.1.1 feasibility tests and benchmark. See [results](tool/relic_feasibility/README.md). |
| M2 | Revised | Native Relic Request, Response, Body, Headers and Result; removed the former compatibility implementations. Response constructors delegate to native Relic bodies; native request extensions provide JSON decoding. |
| M3 | Complete | Native Relic groups and endpoint method registrations, declaration-order middleware, global application error boundaries, explicit OPTIONS/HEAD, route conflicts, and native result interoperability. |
| M4 | Complete | Native RelicServer and IOAdapter lifecycle, paired application setup/disposal, startup rollback, concurrent start/stop, restart, signal handling, TLS, shared port binding and upgrade shutdown verified. |
| M5 | Complete | Seven-module store example demonstrates native form decoding, bounded temporary uploads and cleanup, static caching/ranges, request and response streaming, authenticated WebSocket order feed and raw hijack reference. Network integration tests and Postman HTTP requests cover the specialized routes. |
| M6 | Complete | Application config owns host and port, starter and native middleware generation verified, runtime assets included in build bundles, local overrides excluded, asset hot restart supported, and core direct dependencies reduced to Relic and meta. Production example executable verified in isolation. |
| M7 | Pending | Release hardening, deployment verification and new benchmark. |

## Intentional API changes

- Import native `Request`, `Headers`, `Body`, `Result`, `RelicRouter`, and `Method` from the Sarus entry point. Sarus `Response` extends the native response with JSON, text, HTML, binary and streaming constructors. Use `RelicResponse` for polymorphic native response handling. `request.json()` and `request.jsonMap(maxLength: ...)` consume the native request once.
- Relic handles matching, method misses, `Allow`, `HEAD`, route parameters and tail routes. Use its explicit method registration and `**` tail syntax.
- `SarusEndpoint.handlers` declares the supported methods; feature groups and controllers expose `routes(RelicRouter)`. Shared URL prefixes use Relic’s native grouping and share prefix middleware. Endpoint middleware is handler-scoped, including tail endpoints. Use native `MiddlewareObject` in class-based middleware lists and `createMiddleware` or `router.use` for functional middleware. Removed the redundant Sarus middleware base and aliases; routers and controllers respect native `MiddlewareObject.injectIn`.
- Global middleware covers 404/405 and application errors. Application CORS fallback runs only when no explicit OPTIONS route matches. Native form, header and body-limit failures remain handled by Relic.
- Relic context properties replace request-local storage helpers. Relic bodies use a single-consumption contract. Use explicit `maxLength` for body readers and native form limits for uploads.
- Use native `StaticHandler`, `FormData`, `WebSocketUpgrade` and `Hijack`. Removed custom server, raw I/O response writer, legacy header adapters, and protocol compatibility helpers. Relic's WebSocket subprotocol and upgrade-header limitations from M1 still apply.
- M5 uses native form limits, `MultipartFormData.dispose()`, isolated public asset directories, `request.read()` and `Response.stream()`. Relic handles protocol rejection and framing. An over-limit chunked request on the IO adapter may close the connection before the client can read its 413 response. Upgrade and hijack logging records the application result because native handshake validation and raw response writing happen after middleware returns.
- `SarusTestClient` constructs native exchanges through Relic's public adapter interface. Wire-level framing, WebSocket and hijack tests use a real socket.
- `SarusApplication.setup()` and `dispose()` manage application dependencies. Start/stop coordinate application initialization and cleanup; native `RelicServer.close(force:, grace:)` handles network shutdown. The standard Dart bind APIs preserve string hostname overrides and native TLS/shared binding. Use `app.stop()` to release application resources, then restart if needed. Forced closure does not cancel application futures. M4 validates HTTPS, listener reuse, graceful and forced closure, WebSocket going-away and hijack shutdown. The store example validates real process signal handling and fresh seed data on restart.
- Dependency cleanup after M5 removed the direct `uuid`, `clock`, and `stream_channel` dependencies. Request IDs use SDK secure randomness and Base64 URL encoding, the rate-limit store uses an injectable SDK time function, and the unsupported test-adapter hijack returns `Never`. `uuid` and `fixnum` are absent from the resolved graph. Relic still depends on `clock` and `stream_channel` transitively.
- Application and request logging now use Relic's public `Logger`, `logMessage` and `logRequests` directly. Removed Sarus's custom logging classes, formatting, middleware and direct `stack_trace` dependency. Applications can supply their own native logger callback for JSON or external logging. The remaining direct core dependencies are `relic`, `meta`, and `path`. Relic logs response status as informational activity and errors from exceptions separately; its transport logging uses its own default function.

- `CorsConfig` retains application policy and delegates header serialization to Relic's typed CORS and Vary codecs. `HttpException` accepts native `Headers`; method and rate-limit exceptions use Relic's typed Allow and Retry-After headers. The empty `SarusConfig` marker was removed from application configurations and generated templates. The example uses Relic's bearer authorization parser. The class-based response constructors and router/controller/endpoint conventions remain developer conveniences.
- M6 uses Dart file URIs for environment file paths, removing the direct `path` dependency from the core. `Sarus.start()` uses the application's host and port getters; the defaults read OS overrides while generated apps use their typed `AppEnv`. Runtime assets live in `assets/`, watched by the dev runner and copied into the Docker runtime image. Build bundles exclude local dependency overrides and Postman files. Validated the compiled production example with only the executable and assets, plus a newly generated starter, module and Docker source bundle. Docker image execution and deployment verification remain M7.

## Verification

Run `make check`, the standalone example tests, and `tool/relic_feasibility` tests. Retain M1's observations as historical baseline; benchmark again after the final integration. Prior plan and detailed original compatibility analysis are available in Git history.
