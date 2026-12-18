# TODO

## Phase 2 — CLI & Developer Tooling

- [x] **Project scaffolding (`sarus create <name>`)**: Generate a simple starter Sarus project (`bin/server.dart`, `lib/main.dart`, `lib/config/app_config.dart`, `lib/gen/env.g.dart`).
- [x] **Module scaffolding (`sarus module <name>`)**: Generate a self-contained feature module (`router.dart`, `controller.dart`, optional `endpoint.dart` & `middleware.dart`).
- [x] **Dev-only hot restart (`sarus dev`)**: Add a `dev` command to `sarus_cli` (invoked via `sarus dev`) that watches `.dart` files and `pubspec.yaml`, debounces saves, gracefully stops the running server process, and restarts it with clean state (excluded from production builds/runtime).
- [x] **Build command (`sarus build`)**: Compile production binaries (`dart compile exe bin/server.dart`) and generate Docker deployment artifacts.
- [ ] **Path dependencies in Docker builds (`--no-precompiled`)**: Vendor or rewrite local `path:` dependencies cleanly inside `build/` when building source Docker bundles without precompiling.
