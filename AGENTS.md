# AGENTS.md

Guidance for AI coding assistants working in the `sarus` repository.

## Project Overview

`sarus` is a Dart Pub Workspace managed with Melos (`melos: ^8.10.2` configured in `pubspec.yaml`, no separate `melos.yaml`), targeting Dart SDK `^3.14.3`:

- **`sarus`** (root `.`): Lightweight raw HTTP backend library built directly on `dart:io`'s `HttpServer` (`SarusServer`, `SarusApplication`, `Sarus`).
- **`sarus_cli`** (`packages/sarus_cli/`): Companion CLI package that exposes only the `sarus` executable (`executables: sarus: sarus` mapped to `packages/sarus_cli/bin/sarus.dart`).
- **`sarus_lint`** (`packages/sarus_lint/`): Custom lint and analyzer ruleset extending Dart's `lints` package for Sarus templates and user apps (`package:sarus_lint/analysis_options.yaml`).

## Key Files

- `pubspec.yaml` — Workspace root (`workspace: [packages/sarus_cli, packages/sarus_lint]`), `sarus` dependencies, and `melos` config (`useRootAsPackage: true`).
- `lib/sarus.dart` — Public library entrypoint exporting `src/config/*`, `src/core/*`, and `src/http/*`.
- `lib/src/core/application.dart` — `SarusApplication` base class and `Sarus.start` runner.
- `lib/src/core/server.dart` — `SarusServer` and `RequestHandler` (`GET /`, `GET /health`, `404` fallback, `500` error isolation).
- `lib/src/config/` — `SarusConfig` base class and `CorsConfig`.
- `lib/src/http/` — `Response` and `SarusRouter`.
- `example/` — Standalone starter app (`example/bin/server.dart` + `example/lib/main.dart` + `example/lib/config/`).
- `test/server_test.dart`, `test/application_test.dart`, `test/config_test.dart` — Tests for `SarusServer`, `SarusApplication`, and `SarusConfig`.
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

- **Separation of concerns:** Keep `sarus` minimal and production-ready without file watchers or CLI dependencies. Development-only tooling (like `sarus dev` hot restart) belongs in `sarus_cli`.
- **CLI naming:** Keep the package named `sarus_cli` and expose the executable only as `sarus` (`packages/sarus_cli/bin/sarus.dart`). Do not add a `sarus` executable to the root `sarus` package.
- **Linting & formatting:** Core packages (`sarus`, `sarus_cli`) use `package:very_good_analysis/analysis_options.yaml`, while `sarus_lint` (`package:sarus_lint/analysis_options.yaml`) is for templates and user apps (like `example/`). All packages run `dart analyze --fatal-infos`:
  - Add dartdoc (`///`) to all public APIs.
  - Prefer `final` locals, omit redundant local type annotations, and avoid `print()` (use `stdout`/`stderr`).
  - Use Dart 3.14 constructor shorthand (`new(...)`) and initializing formals where linted.
  - Keep `dart format` clean (80-column formatting).
- **Testing HTTP servers:** Bind `SarusServer(port: 0)` in tests for ephemeral ports and set `HttpClient()..findProxy = (_) => 'DIRECT'` so local test requests bypass environment HTTP proxies.
- **Verification:** Run `make check` before finishing any code changes.

## References

- [dart-lang/shelf](https://github.com/dart-lang/shelf) — Official Dart HTTP middleware/server reference for low-level `dart:io` patterns and design inspiration (keep `sarus` independent unless explicitly decided otherwise).
