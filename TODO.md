# TODO

See the [Relic integration plan](RELIC_MIGRATION_PLAN.md) for the completed migration and deployment verification status.

## Phase 2 — CLI & Developer Tooling

- [x] **Project scaffolding (`sarus create <name>`)**: Generate a simple starter Sarus project (`pubspec.yaml`, `sarus.yaml`, `bin/server.dart`, `lib/main.dart`, `lib/config/app_config.dart`, `lib/gen/env.g.dart`).
- [x] **Module scaffolding (`sarus module <name>`)**: Generate a self-contained feature module (`router.dart`, `controller.dart`, optional `endpoint.dart` & `middleware.dart`).
- [x] **Dev-only hot restart (`sarus dev`)**: Watch `.dart` files, `sarus.yaml`, `pubspec.yaml`, and `.env*` files, debounce saves, gracefully stop the running server process, and restart with clean state (excluded from production builds/runtime).
- [x] **Build command (`sarus build`)**: Prepare a self-contained source-based Docker bundle inside `build/` (staged sources, production `sarus.yaml`/`env.g.dart`, multi-stage `Dockerfile` with `sarus.yaml` `ENV` entries, and `.dockerignore`).

## Pending Before Release

- [ ] **Template hosted dependencies (`sarus create`)**: Switch `packages/sarus_cli/lib/src/templates/project_template.dart` from the temporary `git:` dependency (`https://github.com/Prashant4900/sarus-new.git`) back to hosted `pub.dev` versions (or add an opt-in `--local` flag for workspace dev).
- [x] **Path dependencies in Docker builds (`sarus build`)**: Vendor or rewrite local `path:` dependencies inside `build/` so source-based Docker builds also work when a project uses local `path:` dependencies.
- [ ] **Docker verification**: Build and run the example image on a Docker-enabled host, verify health, assets, and graceful shutdown. Local staged dependency resolution and AOT smoke tests have passed.
- [ ] **Package publication**: Confirm package metadata, licensing and hosted versions before publishing.

## Optional follow-ups

- [ ] **Precompiled binary builds (`sarus build --precompiled`)**: Re-introduce optional local Linux binary compilation once core/deployment behavior is stable.
- [ ] **Auto `dart pub get` in `sarus create`**: Optionally run `dart pub get` (via `--[no-]pub`) right after scaffolding a new project.
- [ ] **Global `--verbose` (`-v`) logging in `sarus_cli`**: Wire `-v`/`--verbose` across `create`, `module`, `env`, `dev`, and `build` (currently only used by `--version --verbose`).
- [ ] **Root workspace hygiene (`make check`)**: Keep untracked/scratch apps (like `backend/` without `.dart_tool/package_config.json`) out of the repo root or excluded before running root `make check` / release checks.
