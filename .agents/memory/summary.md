# Project Summary

Running project-level memory shared across coding agents. Keep entries concise; full history lives in [`conversations/`](./conversations/README.md) and [`conversation.md`](./conversation.md).

## Current Architecture & Decisions

- **Workspace:** Dart Pub Workspace with Melos (`melos: ^8.10.2`), Dart SDK `^3.14.3`:
  - `sarus` (root): lightweight HTTP framework migrating to the approved public `relic` package (pinned 2.1.1 for migration). M2 request/response primitives are Relic-backed; the existing `dart:io` listener and Sarus router are retained until M3/M4. Existing utility dependencies will be reviewed after their subsystems migrate.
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
- **2026-12-21 (Codex)** — Reviewed current framework and verified `make check` (64 core, 20 CLI, 1 lint tests passed). User prioritizes developer experience and is concerned about maintaining protocol correctness in a custom HTTP engine. Compared Sarus with Relic 2.1.1 and Serverpod; recommended `relic` (the public package re-exporting `relic_core` and `relic_io`) with standard Dart I/O and native transport deferred. Drafted [RELIC_MIGRATION_PLAN.md](../../RELIC_MIGRATION_PLAN.md): keep class-based Sarus APIs, configuration, middleware policy, logging, testing ergonomics, CLI and linting; delegate engine functions to Relic once compatibility is verified. Unresolved decisions include routing semantics, request caching/streaming, raw I/O APIs, synthetic testing, static options and WebSocket subprotocol/upgrade-header parity. **Planning only:** no implementation or dependency change approved or performed; the existing engine and independence requirement remain in effect until a subsequent implementation decision. [Conversation summary](conversations/01a298b9-c453-7ad1-a751-90b898e0e021.md).
- **2026-12-21 (Codex)** — User authorized starting the Relic migration via feasibility testing before replacing the existing engine. Added standalone `tool/relic_feasibility/` using published `relic: 2.1.1` and a path dependency on Sarus. All 17 feasibility tests passed: routing/middleware/error mapping, live request/response streaming, body limits, multipart and temp-file cleanup, static ranges/cache/containment, WebSockets, hijack, graceful and forced shutdown, socketless adapter, and an existing class-based Sarus app served via a buffered experimental bridge. Confirmed routing method-selection/wildcard differences, single-read body contract, missing negotiated WebSocket subprotocol and default response headers cleared by the I/O adapter (explicit headers work). Warmed loopback JSON benchmark median of five rounds: Sarus 20,887 req/s, bare Relic 20,190 req/s; this is a preliminary workload baseline, not a final performance comparison. Root `make check` and example checks passed (64/20/1/4 tests); root analyzer excludes the independently analyzed spike so fresh checkout checks work without resolving it. [Feasibility results](../../tool/relic_feasibility/README.md) and [migration plan](../../RELIC_MIGRATION_PLAN.md) updated. M1 complete; M2 request/result facade pending. Production library code and dependency manifest are unchanged; remaining compatibility choices must be resolved in the relevant migration phases.
- **2026-12-21 (Codex)** — User authorized M2. Added direct `relic: 2.1.1` in the root manifest; `Request` and `Response` now use Relic `Headers` and `Body`, with `Request.fromRelic`, `Response.fromRelic` and `Response.toRelic` for ordinary HTTP exchanges. Request copies share a buffer and locals, stricter size limits recheck cached data, and `byteStream()` is now genuinely incremental with a single-consumption contract unless buffering has begun. Response conversion preserves header/cookie policy, repeatable buffered sends, single-use streams and HEAD length metadata. Kept `Request.test`, raw I/O compatibility APIs, const response construction, the current listener/router, form parser and upgrade callbacks for later phases. Updated the example to use `request.header`, README, AGENTS and [migration plan](../../RELIC_MIGRATION_PLAN.md). Added seven interoperability/regression tests. Verified `make check` (71 core, 20 CLI, 1 lint), example checks (4), isolated feasibility suite (17), all passing. M2 complete; M3 router/middleware and endpoint method/route compatibility decisions are next, with M4 server lifecycle and M5 specialized features deferred.
