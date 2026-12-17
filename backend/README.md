# backend

Starter Sarus backend application.

## Run

```sh
dart pub get
sarus dev
```

`sarus dev` watches `.dart`, `pubspec.yaml`, and `.env` files for hot restart and logs lifecycle and HTTP request activity automatically. To run without the watcher:

```sh
dart run bin/server.dart
```

Built-in and starter endpoints:

- `GET /` — `200 OK`: `{"message":"Hello from Sarus!","env":"development"}`
- `GET /health` — `200 OK`: `{"status":"ok"}`
- Any other route — `404 Not Found`: `{"error":"Not Found"}`

## Environment & Modules

- Declare allowlisted variables and flavors in `pubspec.yaml` under `sarus.env` and regenerate `lib/gen/env.g.dart` with `sarus gen-env`.
- Scaffold feature modules under `lib/<name>/` with `sarus module <name>`.

## Test & Analyze

```sh
dart format --set-exit-if-changed .
dart analyze --fatal-infos
dart test
```
