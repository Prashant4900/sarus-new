# Project Summary

Running project-level memory shared across coding agents. Keep entries concise; full history lives in [`conversations/`](./conversations/README.md) and [`conversation.md`](./conversation.md).

## Current Architecture & Decisions

- **Workspace:** Dart Pub Workspace with Melos (`melos: ^8.10.2`), Dart SDK `^3.14.3`:
  - `sarus` (root): raw `dart:io` HTTP framework independent of `shelf`/`relic`, using 13 mature utility packages (`async`, `clock`, `collection`, `convert`, `http_methods`, `http_parser`, `meta`, `mime`, `path`, `stack_trace`, `stream_channel`, `uuid`, `web_socket_channel`).
  - `sarus_cli` (`packages/sarus_cli/`): exposes `sarus` (`create`, `dev`, `build`, `env`, `module`), using `args`, `path`, `watcher`, and `yaml`.
  - `sarus_lint` (`packages/sarus_lint/`): lint ruleset for templates and user apps (like `example/`).
- **Routing & Modules:** Class-based routers/controllers/endpoints with middleware scoping; no forced `SarusModule` base class and no ORM.
- **Configuration & Env:** Project config lives in `sarus.yaml` (allowlisted env variables + flavors); `sarus env` generates `lib/gen/env.g.dart`.
- **CLI Scope:**
  - `sarus create` scaffolds a minimal starter app pointing at `https://github.com/Prashant4900/sarus-new.git` and using `SarusTestClient` in `test/server_test.dart`.
  - `sarus build` outputs source-based multi-stage Docker bundles only (precompiled binary build option removed for stability).
  - `sarus dev` watches files via `package:watcher` with hot restart.
- **Deferred / Guardrails:**
  - Ask before adding any new dependencies (e.g., `package:crypto` for signed cookies/HMAC).
  - Do not add CI/CD; leave `TODO.md` items until pre-release; do not touch `backend/`.

## Recent Work Log

- **2026-12-21** — Exported conversation history into `.agents/memory/` and added cross-agent memory workflow (`AGENTS.md`, `.agents/hooks.json`, `.agents/scripts/sync_memory.py`).
- **2026-12-21** — Added zero-new-dependency improvements:
  - Static handler single byte `Range` support (`Accept-Ranges: bytes`, `206`/`416`, `HEAD`).
  - `RateLimitMiddleware`, `RateLimitStore`, `RateLimitDecision`, and `InMemoryRateLimitStore`.
  - `SarusLogger` `json: true` mode, `LogRecord`, and custom `LogFormatter`.
  - Template `test/server_test.dart` updated to use `SarusTestClient`.
  - Verified clean: format (75 files, 0 changed), `dart analyze --fatal-infos` (0 issues), tests passing (`sarus`: `+64`, `sarus_cli`: `+20`, `sarus_lint`: `+1`, `example`: `+4`).
