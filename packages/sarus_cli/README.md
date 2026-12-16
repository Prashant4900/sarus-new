# sarus_cli

CLI package for Sarus, exposing the `sarus` command (`bin/sarus.dart`).

## Commands

- `sarus --version` (`-v` for Dart SDK details) — Print the CLI version.
- `sarus gen env` — Generate `lib/gen/env.g.dart` and `.env.example` from `pubspec.yaml` (`sarus.env`).
- `sarus create <name>` — Create a new Sarus project (dummy).
- `sarus dev` — Sync env config and run the server in development mode (dummy).
- `sarus build` — Sync env config and build the server for production (dummy).
- `sarus serve` — Sync env config and run the Sarus HTTP server (dummy).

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
