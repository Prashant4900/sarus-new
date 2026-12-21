# Dependency Adoption & Simplification Plan

## Why We Ended Up With Extra Code

The root `sarus` package currently has **zero runtime dependencies** in [pubspec.yaml](file:///Users/abc/Desktop/sarus/pubspec.yaml#L14-L16), which forced us to re-implement solved low-level plumbing from scratch:

- **`sarus` (`lib/`): 4,617 lines** across 28 files
- **`sarus_cli` (`packages/sarus_cli/lib/`): 2,525 lines** across 13 files (only uses `args` and `yaml`)

By comparison, **Dart Frog** stays tiny because it delegates HTTP, static serving, WebSockets, MIME lookup, HTTP parsing, and hot reload to battle-tested packages:
- `dart_frog`: `shelf`, `shelf_static`, `shelf_hotreload`, `hotreloader`, `http_methods`, `http_parser`, `meta`, `mime`
- `dart_frog_web_socket`: `shelf_web_socket`, `web_socket_channel`
- `relic_core`: `async`, `clock`, `collection`, `convert`, `crypto`, `http_parser`, `meta`, `mime`, `path`, `stack_trace`, `stream_channel`, `vm_service`, `web_socket`, `web_socket_channel`

---

## Audit: What We Hand-Rolled vs. Existing Packages

| File | Lines | What's hand-rolled today | Replacement package(s) |
| --- | ---: | --- | --- |
| [mime_types.dart](file:///Users/abc/Desktop/sarus/lib/src/static/mime_types.dart) | 215 | Extension table + magic-byte sniffer | `mime` (**delete file**) |
| [static_handler.dart](file:///Users/abc/Desktop/sarus/lib/src/static/static_handler.dart) | 381 | Path joining/containment, ETag, `If-Modified-Since`, `If-None-Match`, MIME, `HEAD`, dir redirects | `shelf_static` (Option B: **~25 lines**) or `path` + `mime` + `http_parser` (Option A: ~160 lines) |
| [web_socket_handler.dart](file:///Users/abc/Desktop/sarus/lib/src/realtime/web_socket_handler.dart) | 169 | Upgrade validation, protocol negotiation, origin checks | `shelf_web_socket` + `web_socket_channel` (Option B: **~30 lines**) |
| [form_data.dart](file:///Users/abc/Desktop/sarus/lib/src/http/form_data.dart) | 393 | Multipart boundary parser + media-type parsing | `mime` (`MimeMultipartTransformer`) + `http_parser` (`MediaType`) (~90 lines) |
| [response.dart](file:///Users/abc/Desktop/sarus/lib/src/http/response.dart) | 638 | Case-insensitive header normalization/merging, `HEAD` body omission, cookies, body streaming | `shelf` + `collection` / `http_parser` (Option B: **~180 lines**) or `collection` + `http_parser` (Option A: ~400 lines) |
| [request.dart](file:///Users/abc/Desktop/sarus/lib/src/http/request.dart) | 427 | Case-insensitive headers, `Content-Type` parsing, body caching, cookies | `shelf` + `http_parser` + `collection` (Option B: **~180 lines**) |
| [server.dart](file:///Users/abc/Desktop/sarus/lib/src/core/server.dart) | 299 | Raw `HttpServer` lifecycle, bind/TLS/shared/idle/gzip, header defaults | `shelf` (`shelf_io.serve` / `IOServer`) (Option B: **~80 lines**, keep small tracker for `1001 Going Away` + `grace` timeout) |
| [router.dart](file:///Users/abc/Desktop/sarus/lib/src/routing/router.dart) | 465 | Core Sarus DX (keep!) + method validation | Keep core DX; use `http_methods` for valid method checks |
| [dev_runner.dart](file:///Users/abc/Desktop/sarus/packages/sarus_cli/lib/src/dev_runner.dart) | 299 | Custom file watcher + debounce + restart loop | `watcher` (or `hotreloader` / `shelf_hotreload` if opting into VM hot reload) |
| [build_runner.dart](file:///Users/abc/Desktop/sarus/packages/sarus_cli/lib/src/build_runner.dart) | 549 | Manual string path joining/copying | `path` |

*(No need to add `crypto` unless we actually need hashing/HMAC — avoid unused dependencies.)*

---

## Two Clean Options to Choose From

### Option A — Keep `dart:io` Core, Adopt Utility Packages Only
Keep `SarusServer`, `Request`, and `Response` directly on `dart:io` (no `shelf` dependency).

- **Add to `sarus`:** `async`, `collection`, `http_methods`, `http_parser`, `meta`, `mime`, `path`
- **Add to `sarus_cli`:** `path`, `watcher` (optional `hotreloader`)
- **Result:** `sarus` drops from **~4,617 → ~2,900–3,200 lines**.
- **Pros:** Keeps `Request.raw` as `dart:io` `HttpRequest`; zero coupling to `shelf`; minimal API changes.
- **Cons:** We still own and maintain HTTP response writing, header edge cases, static range/caching/traversal logic, and WebSocket handshake edge cases ourselves.

### Option B — Build on `shelf` (Recommended, Dart Frog Model)
Keep Sarus's entire user-facing DX (`SarusApplication`, `Sarus.start`, `SarusConfig`, `SarusEnv`, `SarusRouter`, `SarusController`, `SarusEndpoint`, `SarusMiddleware`), while delegating low-level HTTP, static files, and WebSockets to `dart-lang`'s packages.

- **Add to `sarus`:** `async`, `collection`, `http_methods`, `http_parser`, `meta`, `mime`, `path`, `shelf`, `shelf_static`, `shelf_web_socket`, `web_socket_channel`
- **Add to `sarus_cli`:** `path`, `watcher` (and optionally `hotreloader` / `shelf_hotreload` inside `sarus_cli`, keeping `sarus` prod-clean)
- **Result:** `sarus` drops from **~4,617 → ~1,500–1,800 lines** — focused almost entirely on Sarus's architecture & DX.
- **Pros:**
  - Dramatically less code to maintain and fewer subtle RFC/security bugs.
  - `shelf_static` handles traversal, symlinks, MIME + header bytes, `ETag`, `If-Modified-Since`, `Range`/`206`, `Cache-Control`, `HEAD`, directory listings, and trailing-slash redirects out of the box.
  - `shelf_web_socket` handles RFC 6455 handshakes, subprotocols, `allowedOrigins`, and `pingInterval`.
  - Free interop with the existing `shelf` middleware ecosystem (`fromShelfMiddleware` / `fromShelfHandler`).
- **Cons / Trade-offs:**
  - Revises the earlier note in [AGENTS.md](file:///Users/abc/Desktop/sarus/AGENTS.md) about staying independent of `shelf`.
  - `Request.raw` changes from `dart:io` `HttpRequest` to `shelf.Request` (minor breaking change while early, easy to update in `example/` and tests).
  - Keep a small wrapper (~40–60 lines) around `IOServer` only for things `shelf` omits (e.g. `grace` shutdown timeout and closing tracked WebSockets with `1001`).

> [!NOTE]
> Mixing `shelf_static` / `shelf_web_socket` *without* `shelf` as the core is not recommended — it would require writing `HttpRequest <-> shelf.Request` adapters, adding glue instead of removing it.

---

## Proposed Migration Order (Once Approved)

1. **Dependencies & config:** Add chosen packages to [pubspec.yaml](file:///Users/abc/Desktop/sarus/pubspec.yaml) and [packages/sarus_cli/pubspec.yaml](file:///Users/abc/Desktop/sarus/packages/sarus_cli/pubspec.yaml); update [AGENTS.md](file:///Users/abc/Desktop/sarus/AGENTS.md) to reflect the new dependency policy.
2. **Static & MIME:** Delete [mime_types.dart](file:///Users/abc/Desktop/sarus/lib/src/static/mime_types.dart); replace [static_handler.dart](file:///Users/abc/Desktop/sarus/lib/src/static/static_handler.dart) with `shelf_static` (Option B) or `mime` + `path` + `http_parser` (Option A). Keep `spaFallback` as a thin ~15-line wrapper.
3. **Multipart & HTTP primitives:** Replace custom multipart parsing in [form_data.dart](file:///Users/abc/Desktop/sarus/lib/src/http/form_data.dart) with `MimeMultipartTransformer` + `MediaType`; simplify `request.dart` and `response.dart` using `shelf` (Option B) or `collection` + `http_parser` + `http_methods` + `meta` (Option A).
4. **WebSockets & Server (Option B only):** Replace handshake logic in [web_socket_handler.dart](file:///Users/abc/Desktop/sarus/lib/src/realtime/web_socket_handler.dart) with `shelf_web_socket` + `web_socket_channel`; simplify [server.dart](file:///Users/abc/Desktop/sarus/lib/src/core/server.dart) around `shelf_io` / `IOServer`, retaining only Sarus lifecycle hooks (`grace` timeout + shutdown tracking).
5. **CLI cleanup:** Use `package:path` in `sarus_cli` and optionally switch `dev_runner.dart` watching/reloading to `watcher` / `hotreloader`.
6. **Verify & resume Phase 7:** Update tests & `example/`, run full format/analyze/test across all packages, then build Phase 7 (in-memory testing) directly on top of the much smaller core.

---

## Decisions Needed Before Editing

1. **Option A or Option B?** (Build on `shelf` like Dart Frog, or keep raw `dart:io` and only adopt utility packages?)
2. **WebSocket API type (if Option B):** Expose `WebSocketChannel` (from `web_socket_channel`, matching `dart_frog_web_socket`) or keep `dart:io`'s `WebSocket`?
3. **Scope for `sarus_cli`:** Also switch `sarus_cli` to `path` + `watcher`/`hotreloader` in this pass, or keep this pass focused on `sarus` first?
4. **Optional `crypto` / `meta` / `stack_trace`:** Keep only actively used packages (recommended) or pre-add anything specific?
