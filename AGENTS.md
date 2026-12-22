# AGENTS.md

Guidance for AI coding assistants working in the `sarus` repository.

## Project Overview

`sarus` is a Dart Pub Workspace managed with Melos (`melos: ^8.10.2` configured in `pubspec.yaml`, no separate `melos.yaml`), targeting Dart SDK `^3.14.3`:

- **`sarus`** (root `.`): Opinionated backend starter and developer toolkit powered by native Relic APIs (`SarusApplication`, `Sarus`). See `RELIC_MIGRATION_PLAN.md`.
- **`sarus_cli`** (`packages/sarus_cli/`): Companion CLI package that exposes only the `sarus` executable (`executables: sarus: sarus` mapped to `packages/sarus_cli/bin/sarus.dart`).
- **`sarus_lint`** (`packages/sarus_lint/`): Custom lint and analyzer ruleset extending Dart's `lints` package for Sarus templates and user apps (`package:sarus_lint/analysis_options.yaml`).

## Key Files

- `pubspec.yaml` — Workspace root (`workspace: [packages/sarus_cli, packages/sarus_lint]`), `sarus` dependencies, and `melos` config (`useRootAsPackage: true`).
- `lib/sarus.dart` — Public entrypoint re-exporting Relic and Sarus configuration, application, JSON helpers, policy middleware, logging and feature organization.
- `lib/src/core/` — Application setup and lifecycle (`application.dart`), process startup and signals (`sarus.dart`), using native Relic APIs.
- `lib/src/config/` — CORS policy, typed environment fields, dotenv parsing, environment loading, and server port validation.
- `lib/src/http/` — JSON request and response conveniences. Use Relic's native HTTP primitives directly.
- `lib/src/middleware/` — Request ID, CORS, security headers, timeout and rate limiting policies.
- `lib/src/exceptions/` — Framework-owned exceptions share the public `SarusException` base; HTTP and environment exceptions and application error recovery live here.
- Logging — native Relic `Logger`, `LoggerType`, `logMessage` and `logRequests`; application logger callbacks can customize output.
- `lib/src/routing/` — Optional Sarus feature classes register on native `RelicRouter`.
- `test/support/http_helper.dart` — HTTP integration tests use Dart's native client and a real loopback server.
- `example/` — Standalone starter app with configuration and auth features.
- `test/` — Application, config, env, logging, middleware and native Relic integration tests.
- `tool/relic_feasibility/` — Isolated Relic feasibility and protocol tests.
- `packages/sarus_cli/pubspec.yaml` — CLI package manifest (`resolution: workspace`, `executables: sarus: sarus`).
- `packages/sarus_cli/bin/sarus.dart` — `sarus` CLI entrypoint.
- `packages/sarus_cli/lib/src/` — `commands/` for CLI arguments, `environment/` for schema parsing and rendering, `build/` for production staging, `dev/` for hot restart, `project/` for shared naming and filesystem helpers, and `templates/` for generated source.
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

- **Separation of concerns & dependencies:** Use the approved public `relic` package directly for HTTP primitives, routing, forms, static files, upgrades, network lifecycle and middleware. Keep Sarus focused on project conventions and developer tooling. Avoid compatibility wrappers that duplicate native Relic behavior. Keep other HTTP frameworks, file watchers and CLI dependencies outside the core package. Prefer mature utility packages over hand-rolling low-level utilities; ask before adding other new dependencies.
- **Organization:** Keep related responsibilities together in the existing subsystem folders. Share code when multiple callers need the same behavior and keep package-facing exports in the public barrels.
- **CLI naming:** Keep the package named `sarus_cli` and expose the executable only as `sarus` (`packages/sarus_cli/bin/sarus.dart`). Do not add a `sarus` executable to the root `sarus` package.
- **Linting & formatting:** Core packages (`sarus`, `sarus_cli`) use `package:very_good_analysis/analysis_options.yaml`, while `sarus_lint` (`package:sarus_lint/analysis_options.yaml`) is for templates and user apps (like `example/`). All packages run `dart analyze --fatal-infos`:
  - Add dartdoc (`///`) to all public APIs.
  - Prefer `final` locals, omit redundant local type annotations, and avoid `print()` (use `stdout`/`stderr`).
  - Use Dart 3.14 constructor shorthand (`new(...)`) and initializing formals where linted.
  - Keep `dart format` clean (80-column formatting).
- **Testing HTTP servers:** Bind `SarusApplication.start(port: 0)` in tests for ephemeral ports and set `HttpClient()..findProxy = (_) => 'DIRECT'` so local test requests bypass environment HTTP proxies.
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
