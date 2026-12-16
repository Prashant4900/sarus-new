# TODO

- [ ] **Dev-only hot restart (`sarus dev`)**: Add a `dev` command to `sarus_cli` (invoked via `sarus dev`) that watches `.dart` files and `pubspec.yaml`, debounces saves, gracefully stops the running server process, and restarts it with clean state (excluded from production builds/runtime).
