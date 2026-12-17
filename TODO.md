# TODO

## Phase 2 — CLI & Developer Tooling

- [ ] **Dev-only hot restart (`sarus dev`)**: Add a `dev` command to `sarus_cli` (invoked via `sarus dev`) that watches `.dart` files and `pubspec.yaml`, debounces saves, gracefully stops the running server process, and restarts it with clean state (excluded from production builds/runtime).
- [ ] **Project scaffolding (`sarus create <name>`)**: Generate a starter Sarus project matching the `example/` template structure.
- [ ] **Run & build commands (`sarus serve`, `sarus build`)**: Wire `serve` to run the project entrypoint and `build` to compile production binaries (`dart compile exe`).
