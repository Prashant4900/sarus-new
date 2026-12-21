# Sarus and Relic migration proposal

**Status:** M2 request and response integration completed on 2026-12-21. The user approved `relic` directly and the production package now uses pinned version 2.1.1 for HTTP primitives. The existing listener and routing engine remain in use. The next milestone is M3. See [feasibility results](tool/relic_feasibility/README.md).

## 1. Decision and scope

Adopt Relic as the HTTP engine behind Sarus, initially using its Dart I/O adapter. Keep Sarus responsible for framework-level APIs, project structure, configuration, developer tooling, reusable application middleware and testing ergonomics. Use public Relic APIs and delegate protocol behavior whenever practical.

Relic is the approved HTTP engine dependency. The CLI and lint package continue to operate independently of the runtime engine.

### Examined versions

| Project | Reference |
| --- | --- |
| Sarus | `main`, `8a297d4`, clean before this proposal |
| Relic | Local `.references/relic`, commit `a0d8676`, version 2.1.1 |
| Serverpod | Local `.references/serverpod`, commit `fc64e26` |

Relic 2.1.1 is available on pub.dev and requires Dart 3.10 or later. Sarus targets Dart 3.14.3. The isolated package successfully resolved the published Relic 2.1.1 packages and ran on Dart 3.14.3. The local Serverpod manifest pins Relic 2.0.0, and its source uses `RelicApp`, `IOAdapter` and an optional native transport. This establishes a relevant integration example, and the feasibility results identify the remaining compatibility decisions for Sarus.

Sources: [Relic 2.1.1](https://pub.dev/packages/relic/versions/2.1.1), [Relic core versions](https://pub.dev/packages/relic_core/versions), [Relic documentation](https://docs.dartrelic.dev/), and the local Serverpod files `packages/serverpod/lib/src/server/server.dart`, `packages/serverpod/lib/src/server/http_adapter.dart` and `packages/serverpod/lib/src/web_server/web_server.dart`.

## 2. Proposed architecture

```mermaid
flowchart TD
    A[Application code] --> B[Sarus application and class-based APIs]
    B --> C[Sarus route registration and application middleware]
    C --> D[Relic router and HTTP results]
    D --> E[RelicServer]
    E --> F[Relic IOAdapter]
    F --> G[Dart HttpServer]
    E -. Optional future adapter .-> H[Relic Native]
    T[SarusTestClient] --> I[In-process Relic adapter]
    E -. In-process tests .-> I
```

Use `relic: 2.1.1` as the initial spike's version candidate. Its public entrypoint includes `relic_core` and `relic_io`. Direct dependencies on the individual packages are also reasonable if their separate namespaces offer a clear benefit. During migration, use an exact version for reproducibility and decide the release constraint after running compatibility tests.

| Package | Intended use |
| --- | --- |
| `relic_core` | Request and result types, bodies, typed headers, forms, context, routing and server lifecycle |
| `relic_io` | I/O adapter, file serving and temporary upload storage |
| `relic_headers` | Header names and storage through Relic's public API |
| `relic_native` | Defer until a measured performance or scaling requirement justifies native deployment complexity |

Relic documents the native adapter as optional. Source: [Relic native](https://pub.dev/packages/relic_native/versions/2.1.1).

Before the migration Sarus declared 13 direct runtime dependencies. M2 adds `relic: 2.1.1`. Many existing utilities overlap with Relic's dependencies. As later phases complete, review `http_methods`, `http_parser`, `convert`, `mime` and `collection` for remaining direct imports. Keep utilities wherever framework-level code requires their public APIs. Relic also brings its own dependencies, including `crypto`, `vm_service`, `web_socket` and `relic_headers`.

### Public developer experience

Retain the current entrypoint and class-based application model, including `Sarus.start`, `SarusApplication`, `SarusRouter`, `SarusController`, `SarusEndpoint` and `SarusMiddleware`. Prefer composition for `Request` and `Response` convenience APIs. Keep a single source of HTTP state backed by Relic objects wherever possible. Provide a documented way to use underlying primitive types when a genuinely advanced use case requires them.

Illustrative application code (the existing style):

```dart
class UsersController extends SarusController {
  @override
  String get prefix => '/users';

  @override
  void routes(SarusRouter router) {
    router.get('/:id', (request) {
      return Response.json({'id': request.paramInt('id')});
    });
  }
}
```

## 3. Subsystem assessment

The decisions below concern the eventual target. Retain the existing implementation until its replacement passes its acceptance criteria.

| Sarus subsystem | Relic capability | Decision |
| --- | --- | --- |
| `core/server.dart` | `RelicServer`, `Adapter`, `IOAdapter` | Replace listen, dispatch, upgrade tracking and shutdown internals. Keep a small Sarus lifecycle facade if useful. |
| `core/application.dart` | `RelicApp`, `RelicServer.mountAndStart`, handler pipeline | Retain `SarusApplication` and `Sarus.start`. Compile the feature graph, map configuration and manage application resource lifecycle. |
| `routing/path_trie.dart` | Relic `PathTrie` and `Router<T>` | Replace after route compatibility review. `PathTrie` is presently public, so document its removal or retain a short transitional API if needed. |
| `routing/router.dart` | `RelicRouter`, `Router<T>`, `routeWith` | Retain class-based registration and graph validation. Delegate path and method matching. |
| `routing/controller.dart`, `endpoint.dart` | Relic `RouterInjectable`, verb registrations | Keep the Sarus class model. Register explicitly supported endpoint verbs to obtain accurate method errors. |
| `http/request.dart` | `Request`, `Body`, `Headers`, path/query accessors, `ContextProperty` | Replace HTTP parsing and transport state. Preserve convenient JSON, parameter, query and request-local helpers. |
| `http/response.dart`, `header_utils.dart` | `Response`, `Body`, `Headers`, `Result` and response framing | Replace transport writing, encoding and header storage. Keep convenient response factories and supported transformations. |
| `http/form_data.dart` | Form parsing, `FormLimits`, uploaded files and `UploadStorage` | Delegate parsing. Provide familiar form and file access where it remains useful. Manage temporary resource disposal. |
| `http/middleware.dart` | Relic `Middleware`, `Handler`, `Pipeline` | Keep class-based middleware and inline convenience. Translate a single middleware chain without duplicating processing. |
| `http/middlewares.dart`, `config/cors_config.dart` | Typed headers and request body limits | Retain policy-level CORS, request ID, security headers, timeout and rate limiting. Delegate mechanics and make errors pass through response middleware. |
| `http/http_exception.dart` | Relic errors, response results | Keep Sarus exception-to-JSON contract and app error hook. Translate Relic body/form/header failures where available in the application pipeline. |
| `logging/` | Relic logging and request middleware | Keep Sarus logger and JSON/custom formatter. Coordinate request metrics and upstream engine logs. |
| `static/static_handler.dart` | `StaticHandler`, cache control, ETag, conditional requests and range handling | Delegate file serving. Retain Sarus convenience policy for default document and SPA fallback, with containment checks. Address incompatible options explicitly. |
| `realtime/web_socket_handler.dart` | `WebSocketUpgrade`, `RelicWebSocket`, `Hijack` | Delegate handshakes, framing and lifecycle subject to compatibility decisions for subprotocols, origins and upgrade headers. |
| `testing/test_client.dart`, `Request.test` | Supported in-process adapter pattern | Keep `SarusTestClient`; route synthetic requests into the real application pipeline using a Relic adapter. Revisit direct synthetic constructor compatibility. |
| `config/sarus_env.dart`, `sarus_config.dart` | Outside HTTP engine responsibility | Keep allowlisted, typed and flavor-aware environment configuration. |
| `sarus_cli`, `sarus_lint`, `example` | Outside HTTP engine responsibility | Keep tooling and lint rules. Update generated apps and docs only where public APIs or requirements change. |

## 4. Important compatibility findings

### Routing

Sarus and Relic both use trie routing, but their semantics differ. Sarus can register `:param` beside `*` at the same level and searches multiple matching paths for a compatible method. Relic's trie rejects a parameter and wildcard at the same level, selects a path before checking the method, and returns a `MethodMiss` for an unsupported method. Relic uses `**` for a trailing path; Sarus also supports a named tail such as `*rest`.

Sarus's current `SarusEndpoint` owns an entire path, with unimplemented verbs returning null. The existing router cannot know which verbs the endpoint supports, resulting in incomplete `Allow` information. Relic's method-specific registration can address this if endpoint verb metadata becomes explicit. Evaluate a simple enabled-method declaration or another explicit registration design. Avoid runtime invocation of handlers to discover which verbs exist. Dart AOT compatibility is a consideration.

Relic also provides a fixed method enum. Sarus's `all` and any extra methods accepted by its existing HTTP method utility require an explicit supported-method policy. A routing compatibility decision should favor clear semantics and error messages over maintaining a parallel custom router solely to reproduce old edge cases. Test route precedence, path normalization and encoded segments, parameter conflicts, mounted graphs, method mismatches, `HEAD`, explicit `OPTIONS`, and the default health route.

References: `lib/src/routing/{router,path_trie,endpoint}.dart`, `test/path_trie_test.dart`; Relic `relic_core/lib/src/router/{router,normalized_path,path_trie,method}.dart` and its [routing documentation](https://docs.dartrelic.dev/reference/routing).

### Request and response primitives

Relic `Body` is single-read and can stream without accumulating the entire payload. Before M2, Sarus cached buffered reads and `byteStream` also awaited that full buffer. M2 preserves cached convenience reads using one shared cache across request copies, uses Relic's size limits and supports true streaming with a documented single-consumption contract. Stricter copy limits apply to cached bytes.

`Request.raw`, `rawOrNull`, public construction from `HttpRequest`, `HttpHeaders` and `HttpConnectionInfo` currently couple Sarus to Dart I/O. Relic exposes portable request metadata, typed headers and connection information. Recommend moving normal application APIs to transport-neutral types and migrating the existing example's `request.headers.value(...)` call to `request.header(...)` or a supported header facade. Do not fabricate `HttpRequest` in order to preserve raw access. Advanced raw-server usage needs its own explicit migration decision.

`Response.json`, `text`, `html`, `stream`, redirects and empty responses can delegate to Relic response/body construction. Preserve multiple header values, cookies, header removal versus replacement, response content length, bodyless status codes, and the established JSON error format. Relic result types distinguish HTTP responses from upgrades and hijacks, whereas Sarus currently models all three through `Response`. Select either a thin result facade that preserves familiar factories or a documented result-type change. Confirm `bufferOutput` and custom response-header behavior with the I/O adapter. Test streaming and cancellation on an actual socket.

Relic can reject malformed headers before constructing a request, so those failures may have a different response body or log path from application exceptions. Keep the distinction visible in tests and documentation. Do not assume the Sarus JSON error hook can intercept wire-level rejections.

### Middleware and lifecycle

Currently Sarus composes global middleware inside each matched handler, with fallback and exception mapping implemented separately. Introduce one application-level pipeline around routing, with scoped middleware collected from the feature graph. Convert expected errors into responses at the appropriate boundary so intended response decorators, such as request IDs, CORS and security headers, are applied consistently. Document whether scoped middleware runs on unmatched routes and method misses.

Relic handles graceful network shutdown, active exchanges, WebSocket close and hijack tracking. Sarus still owns `setup`, signal handling, app dependency initialization and a proposed `dispose` hook. Add state transitions to avoid concurrent start/stop and a bounded shutdown policy. Preserve TLS, hostnames, ephemeral ports, backlog and shared bindings. Relic's `IOAdapter(HttpServer)` constructor allows Sarus to configure an already-bound Dart server if options such as compression, idle timeout and default headers require it. Check the actual adapter's effects on those settings. Do not promise identical connection-counter types or support for arbitrary `HttpRequest` callbacks without testing.

### Form parsing and static files

Relic supplies individual and aggregate multipart limits and upload storage backends. Sarus currently parses a buffered body and stores bytes in memory. Delegation offers stronger upload controls. Align default limits and the behavior for repeated file and field names, filenames, unsupported media types, cached reads and temporary-file cleanup.

Relic `StaticHandler` supports conditional and multi-range requests, `If-Range`, cache control and symlink containment. Sarus adds default-document redirects, SPA fallback, optional custom ETag generation, optional magic-byte sniffing and an escape-root option. Implement only needed convenience policy around Relic's public static handler. Recommend removing the escape-root option in the early-stage API and serving configured alternate roots explicitly. Determine whether ETag and MIME customization justify retaining those parameters. Verify decoded separator, NUL, traversal, Windows path and symlink cases, as well as invalid versus unsatisfiable range requests. Consider the upgrade from Sarus's single-range policy to Relic's multi-range policy an intentional behavioral change.

### WebSockets and hijacks

The reviewed Relic 2.1.1 `WebSocketUpgrade` accepts a callback, any-origin flag and compression. Sarus currently accepts a chosen subprotocol, custom response headers, an origin allowlist, Dart compression settings and a `WebSocketChannel` callback. Relic's public upgrade path does not expose application subprotocol selection or arbitrary handshake response headers in the reviewed API. Treat those as explicit migration blockers until there is a supported public API or an agreed feature change. Prefer an upstream issue or contribution if subprotocol negotiation is a requirement. Never weaken origin policy silently. Preserve ping intervals, binary/text frames, channel close behavior and `1001` shutdown semantics. Verify whether a small public-API channel adapter is sufficient for callbacks.

Relic supports raw `Hijack` results. It expects a decoded incoming request body to be consumed before hijacking when necessary. Document any new constraints and test actual socket traffic. Avoid duplicating framing and upgrade state machines to paper over differences.

### In-memory testing

Relic 2.1.1 deliberately has no public `Request` constructor. Its official testing model uses `RelicServer` with a custom in-process `Adapter` and `AdapterExchange`, allowing the server to construct the request. Use that public adapter contract to keep the convenience of `SarusTestClient` and to exercise the same router and middleware as production. The synchronous `Request.test` constructor may need an async replacement or a transitional synthetic request model. Decide that explicitly. Do not import a private Relic request factory. WebSocket and hijack tests still require real sockets.

Reference: [Relic testing documentation](https://docs.dartrelic.dev/reference/testing).

## 5. Migration sequence

Each step should be reviewable and have a verification gate. Feature work such as typed validation and OpenAPI should follow the engine migration, once the runtime contract is stable.

| Phase | Work | Acceptance criteria |
| --- | --- | --- |
| M0. Approve target | Public `relic` package selected for the spike. Compatibility policy decisions will be finalized before the relevant production implementation. | Agreed decisions for route syntax, body ownership, raw APIs, endpoint methods, WebSockets and testing. |
| M1. Baseline and spike — complete | Captured the existing workspace and example behavior. Resolved Relic in the independent `tool/relic_feasibility` package and tested JSON routes, middleware, body streams, static files, WebSockets, shutdown, and in-process requests. | Dependency resolution succeeded; 17 tests passed, known incompatibilities recorded, preliminary comparative benchmark captured. |
| M2. Request and result facade — complete | Sarus request and response internals use public Relic headers and bodies, with `Request.fromRelic`, `Response.fromRelic` and `Response.toRelic` for engine integration. Preserve existing public helpers and I/O compatibility during the transition. | Seven new integration tests passed; existing workspace, example and feasibility suites also passed. |
| M3. Router and middleware | Keep the Sarus feature graph, map supported endpoint verbs and route registrations to Relic, and replace matching. Build the app pipeline and error boundaries. | Route graph, prefix and middleware ordering, 404/405/Allow, HEAD and CORS tests pass with agreed semantics. |
| M4. HTTP server and application | Switch normal application startup to Relic with the I/O adapter; integrate resource setup/disposal, shutdown and host/TLS/server configuration. Wire in-process testing to the same engine. | Example and template boot successfully, handling requests and errors. HTTP integration and in-memory tests exercise the same app logic. Concurrent startup and graceful/forced shutdown are tested. |
| M5. Specialized HTTP features | Migrate forms/uploads, static files, WebSockets and hijacks. Resolve any remaining feature/API differences before removing the original implementations. | Upload limits and cleanup, range and cache responses, path safety, upgrade origin/protocol policy and close behavior pass. All accepted features are supported. |
| M6. Cleanup and developer tooling | Remove redundant parsing, trie and HTTP writing code and unused direct dependencies. Update core docs, examples, templates, architecture guidance and agent memory after the decision is finalized. | No duplicate engine path in production, no private Relic imports, generated apps pass checks, documentation describes actual supported behavior. |
| M7. Release hardening | Full verification, adapter conformance cases, load and memory tests, API migration notes, and deployment smoke tests. Benchmark Sarus over Relic against bare Relic and the old Sarus baseline. | No unexplained behavioral changes, material regressions or unresolved critical compatibility issues; rollout and dependency upgrade policy confirmed. |

M2 and M3 may be combined if they need a shared request/result contract. Do not merge an intermediate architecture that uses a full legacy HTTP server in parallel with the Relic server as a permanent fallback.

## 6. Verification matrix

The latest observed workspace checks were clean on the original engine (`sarus` 64 tests, `sarus_cli` 20 tests, `sarus_lint` 1 test). The shared memory records 4 example tests passing. Re-run the baseline prior to implementation.

| Category | Required scenarios |
| --- | --- |
| Functional parity | JSON and text, redirects/errors, request locals, nested routers/controllers/endpoints, middleware scopes, CORS, auth example, health, generated env |
| HTTP exchange | Rejected headers/targets, repeated headers and cookies, chunked and buffered responses, HEAD and bodyless statuses, declared/actual body sizes, early client disconnects |
| Security | Multipart count/size limits, encoded path separators and traversal, symlinks, origin and credential handling, trusted proxy client identity, sensitive data in logs |
| Lifecycle | Concurrent first requests/startup, setup failure, shutdown during active request, long-lived SSE, WebSocket and hijack closing, graceful timeout and forced close, temporary upload cleanup |
| Testing | In-process and wire-level tests for the same routes, deterministic rate-limit and timeout tests, example and freshly scaffolded app tests |
| Deployment | Dart run, production Docker bundle, TLS, ephemeral port, hostname configuration and supported platforms; Dart AOT if included in the release criteria |
| Performance | Matched hardware and runtime mode, bare Relic vs Sarus-through-Relic vs old Sarus; warm routing, JSON, upload, streaming and middleware-heavy workloads. Compare throughput, p50/p95/p99 latency, CPU, peak memory and sustained memory growth. Establish acceptable regression budgets from baseline measurements. |

Keep the existing test suite as behavioral evidence. Rewrite tests for internal classes only once their replacement is approved. Changes to assertions involving externally observable behavior should accompany the documented compatibility decision. Run `make check` and the standalone example's format, analysis and test commands at each merge-ready milestone.

Relic's local `packages/test_utils/lib/src/conformance/` suite contains cases for framing, streaming, request bodies, shutdown, cancellation, exchange failures, hijacks and WebSockets. Use those scenarios to guide Sarus boundary tests. Relic's own conformance suite cannot establish that Sarus wrappers preserve those behaviors automatically.

## 7. Decisions before development

1. Adopt Relic as a runtime dependency and revise the engine-independence requirement. Prefer the public 2.1.1 package and standard I/O adapter for the spike.
2. Retain application-level syntax and common request/response conveniences. Approve removal or redesign of raw I/O and redundant low-level APIs while Sarus is early-stage.
3. Adopt Relic's route selection semantics and standard method set, with migration guidance for named tails, wildcard/parameter conflicts and endpoint method declarations.
4. Preserve repeatable cached body convenience reads and establish a separate true streaming contract. Decide direct synthetic request construction after proving the in-process adapter.
5. Resolve WebSocket subprotocol and upgrade-header support before declaring feature parity. Keep the existing origin security policy.
6. Decide static handler option compatibility, favoring constrained serving roots and public Relic capabilities.

## 8. M2 implementation record

- `Request` owns a shared Relic body and immutable Relic header store. Request copies share their in-flight buffered read and local context. Stricter copy limits apply to previously cached values. `byteStream()` reads incrementally when unbuffered and replays an already-buffered read. An unbuffered read owns the stream for its lifetime; subsequent reads fail with a `StateError`. Relic size-limit errors become Sarus `PayloadTooLargeException` responses.
- `Response` uses Relic bodies and headers internally, retaining existing response factories, header merge/removal, cookies, buffered readers and const constructor compatibility. Conversion to Relic reuses streaming bodies and creates a fresh body view over buffered bytes on each send. HEAD copies preserve known or unknown representation length.
- The direct `dart:io` listener still constructs Sarus requests and writes responses. Raw I/O access, compatibility header and connection views, `Request.test`, current form parsing, existing router, and WebSocket/hijack upgrade actions stay available for the remaining phases. Native Relic requests have no `HttpRequest` to expose. The ordinary-response `toRelic()` conversion deliberately refuses connection upgrades until their result model is migrated.
- The example authentication middleware uses `request.header('authorization')`. The new integration suite checks live streaming on both serving paths, shared buffers and limits, Relic error translation, reusable buffered responses, cookies, streamed result sharing, headers, and HEAD metadata.
- Verification on Dart 3.14.3: `make check` passed (71 core, 20 CLI, 1 lint tests), example checks passed (4 tests), and the isolated feasibility suite passed (17 tests). The latter remains available for evaluating the later router and server phases.

The M3 work will define endpoint verb registration and route compatibility, then map the existing feature graph to the Relic router and integrate its application middleware and error pipeline. Network lifecycle and specialized HTTP migrations remain M4 and M5 respectively.
