# sarus_cli

CLI package for Sarus, exposing the `sarus` command (`bin/sarus.dart`).

## Commands

- `sarus --version` (`-v` for Dart SDK details) — Print the CLI version.
- `sarus create <name>` — Create a simple starter Sarus backend project.
- `sarus module <name>` — Create a self-contained feature module (`router.dart`, `controller.dart`, optional `--endpoint` / `--middleware`).
- `sarus gen-env` — Generate `lib/gen/env.g.dart` and `.env.example` from `sarus.yaml` (`env`).
- `sarus dev` — Sync env config and run the server in development mode with hot restart.
- `sarus build` — Sync env config and create a Docker-ready bundle in `build/` (`--precompiled` by default, or `--no-precompiled`).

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
