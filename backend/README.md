# backend

Starter Sarus backend application.

## Run

```sh
dart pub get
dart run bin/server.dart
```

Built-in and starter endpoints:

- `GET /` — `200 OK`: `{"message":"Hello from Sarus!","env":"development"}`
- `GET /health` — `200 OK`: `{"status":"ok"}`
- Any other route — `404 Not Found`: `{"error":"Not Found"}`

## Test & Analyze

```sh
dart format --set-exit-if-changed .
dart analyze --fatal-infos
dart test
```
