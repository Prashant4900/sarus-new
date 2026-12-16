# sarus_cli

CLI package for Sarus, exposing the `sarus` command (`bin/sarus.dart`).

## Commands

- `sarus --version` (`-v` for Dart SDK details) — Print the CLI version.
- `sarus create <name>` — Create a new Sarus project (dummy).
- `sarus dev` — Run the server in development mode with hot restart (dummy).
- `sarus build` — Build the server for production (dummy).
- `sarus serve` — Run the Sarus HTTP server (dummy).

## Usage

Run directly from the workspace:

```sh
dart run sarus_cli:sarus --help
```

Or activate globally to use the `sarus` command anywhere:

```sh
dart pub global activate --source path packages/sarus_cli
sarus --help
```
