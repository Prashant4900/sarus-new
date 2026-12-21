# AGENTS.md

Guidance for AI coding assistants working in the `sarus` repository.

## Project Overview

`sarus` is a Dart Pub Workspace managed with Melos (`melos: ^8.10.2` configured in `pubspec.yaml`, no separate `melos.yaml`), targeting Dart SDK `^3.14.3`:

- **`sarus`** (root `.`): Lightweight HTTP backend library migrating to Relic, with Relic-backed request/response primitives and the existing `dart:io` server (`SarusServer`, `SarusApplication`, `Sarus`). See `RELIC_MIGRATION_PLAN.md`.
- **`sarus_cli`** (`packages/sarus_cli/`): Companion CLI package that exposes only the `sarus` executable (`executables: sarus: sarus` mapped to `packages/sarus_cli/bin/sarus.dart`).
- **`sarus_lint`** (`packages/sarus_lint/`): Custom lint and analyzer ruleset extending Dart's `lints` package for Sarus templates and user apps (`package:sarus_lint/analysis_options.yaml`).

## Key Files

- `pubspec.yaml` — Workspace root (`workspace: [packages/sarus_cli, packages/sarus_lint]`), `sarus` dependencies, and `melos` config (`useRootAsPackage: true`).
- `lib/sarus.dart` — Public library entrypoint exporting `src/config/`, `src/core/`, `src/http/`, `src/logging/`, `src/realtime/`, `src/routing/`, `src/static/`, and `src/testing/` subsystem barrels.
- `lib/src/core/` — `SarusApplication` (`handle`, `handleRequest`, `start`, `stop`), `Sarus` (`start`, `parsePort`), and `SarusServer` (TLS, `shared`, `backlog`, `idleTimeout`, `autoCompress`, `poweredByHeader`, guarded zone, WebSocket/socket shutdown tracking).
- `lib/src/config/` — `SarusConfig`, `CorsConfig`, and `SarusEnv`.
- `lib/src/http/` — `Request` (`Request.test`), `Response` (`webSocket`, `hijack`, `readAsJson`, `withoutBody`), `FormData`, `SarusMiddleware`, built-in middlewares (`middlewares.dart`), and `HttpException`.
- `lib/src/logging/` — `SarusLogger`, `LogLevel`, and `LoggingMiddleware`.
- `lib/src/realtime/` — `webSocketHandler` (`WebSocketChannel` / `StreamChannel`).
- `lib/src/routing/` — `PathTrie`, `SarusRouter`, `SarusController`, and `SarusEndpoint`.
- `lib/src/static/` — `createStaticHandler` (`package:mime`, `package:http_parser`, `package:path`).
- `lib/src/testing/` — `SarusTestClient`.
- `example/` — Standalone starter app (`example/bin/server.dart` + `example/lib/main.dart` + `example/lib/config/` + `example/lib/auth/`).
- `test/` — Feature-based tests (`application_test.dart`, `config_test.dart`, `env_test.dart`, `logging_test.dart`, `middlewares_test.dart`, `path_trie_test.dart`, `request_test.dart`, `response_test.dart`, `router_test.dart`, `server_test.dart`, `static_handler_test.dart`, `test_client_test.dart`, `websocket_test.dart`, plus shared `test/support/http_helper.dart`).
- `packages/sarus_cli/pubspec.yaml` — CLI package manifest (`resolution: workspace`, `executables: sarus: sarus`).
- `packages/sarus_cli/bin/sarus.dart` — `sarus` CLI entrypoint.
- `packages/sarus_lint/` — Lint package exposing `package:sarus_lint/analysis_options.yaml`.
- `Makefile` — Shortcut commands for formatting, analysis, testing, and running the server/CLI.
- `TODO.md` — Tracked upcoming work (including dev-only hot restart under `sarus dev`).

## Common Commands

Prefer the `Makefile` shortcuts or Melos directly:

- `make bootstrap` (`dart run melos bootstrap`) — Resolve workspace dependencies.
- `make format` (`dart run melos format`) — Format all Dart files across packages.
- `make check` — Run `format-check`, `analyze` (`dart analyze --fatal-infos`), and `test` across the workspace.
- `make serve` (`cd example && dart run bin/server.dart`) — Run the example server (`PORT=3000 make serve` to override port).
- `make cli ARGS="--help"` (`dart run sarus_cli:sarus --help`) — Run the `sarus` CLI from the workspace.
- `make activate-cli` — Globally activate `sarus_cli` so `sarus` is available on `PATH`.

## Conventions & Guardrails

- **Separation of concerns & dependencies:** Use the approved public `relic` package for the ongoing HTTP engine migration. Keep framework-facing Sarus APIs simple and delegate HTTP primitives through public Relic APIs. Keep other HTTP frameworks, file watchers and CLI dependencies outside the core package. Prefer mature utility packages over hand-rolling low-level utilities; ask before adding other new dependencies.
- **CLI naming:** Keep the package named `sarus_cli` and expose the executable only as `sarus` (`packages/sarus_cli/bin/sarus.dart`). Do not add a `sarus` executable to the root `sarus` package.
- **Linting & formatting:** Core packages (`sarus`, `sarus_cli`) use `package:very_good_analysis/analysis_options.yaml`, while `sarus_lint` (`package:sarus_lint/analysis_options.yaml`) is for templates and user apps (like `example/`). All packages run `dart analyze --fatal-infos`:
  - Add dartdoc (`///`) to all public APIs.
  - Prefer `final` locals, omit redundant local type annotations, and avoid `print()` (use `stdout`/`stderr`).
  - Use Dart 3.14 constructor shorthand (`new(...)`) and initializing formals where linted.
  - Keep `dart format` clean (80-column formatting).
- **Testing HTTP servers:** Bind `SarusServer(port: 0)` in tests for ephemeral ports and set `HttpClient()..findProxy = (_) => 'DIRECT'` so local test requests bypass environment HTTP proxies.
- **Verification:** Run `make check` before finishing any code changes.

## Project Memory (`.agents/memory/`)

Shared across coding agents (Antigravity, Codex, Cursor, Claude Code, Copilot, etc.):

- Read `.agents/memory/summary.md` when starting work that depends on prior decisions or history; consult `.agents/memory/conversations/README.md` (and `.agents/memory/conversation.md` / `.agents/memory/sessions/`) only when deeper historical context is needed.
- When finishing a substantial task or architectural decision, update `.agents/memory/summary.md` with a concise bulleted note (date, changes, decisions, and open follow-ups).
- Structured per-conversation summaries under `.agents/memory/conversations/` are generated by `.agents/scripts/sync_memory.py`:
  - **Antigravity:** Runs automatically via `.agents/hooks.json` (`Stop` hook).
  - **Other agents / manual:** Wire your agent's stop hook to `python3 .agents/scripts/sync_memory.py` (accepts both camelCase `transcriptPath`/`conversationId` and snake_case `transcript_path`/`session_id` JSON on stdin) or invoke it with `--transcript <path> --id <session-id>`.

## References

- [dart-lang/shelf](https://github.com/dart-lang/shelf) — Official Dart HTTP middleware/server reference for low-level `dart:io` patterns and design inspiration (keep `sarus` independent unless explicitly decided otherwise).
- [dart-frog-dev/dart_frog](https://github.com/dart-frog-dev/dart_frog) — Minimalistic Dart backend framework reference for `Request`/`Response`/middleware ergonomics.
- [serverpod/serverpod](https://github.com/serverpod/serverpod) — Dart backend architecture reference for subsystem packaging (`config/`, `core/`, `http/`, `routing/`).
- [serverpod/relic](https://github.com/serverpod/relic) — Approved HTTP engine dependency and reference for the ongoing migration.
