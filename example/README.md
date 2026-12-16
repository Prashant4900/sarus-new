# example

Starter template for a Sarus backend application.

## Structure

```text
example/
├── bin/
│   └── server.dart           # Framework bootstrap (`Sarus.start(App())`)
├── lib/
│   ├── main.dart             # Application class (`App extends SarusApplication`)
│   ├── config/
│   │   └── app_config.dart   # Centralized config using generated AppEnv
│   └── gen/
│       └── env.g.dart        # Generated allowlisted env & flavor schema
├── test/
│   └── server_test.dart      # Config & HTTP integration tests
├── .env.example              # Generated sample env variables
├── analysis_options.yaml     # Uses package:sarus_lint/analysis_options.yaml
└── pubspec.yaml              # Declares sarus.env flavors & variables
```

## Environment & Flavors

Allowed variables and flavor mappings are declared in `pubspec.yaml` under `sarus.env`. Running `sarus gen env` (or `sarus dev` / `sarus serve` / `sarus build`) generates `lib/gen/env.g.dart` and `.env.example`.

`.env` files are optional. Only declared variables are loaded, and real OS environment variables always override `.env` files:

- `development` (default): `.env`
- `staging`: `.env.staging`
- `production`: `.env.prod`

```sh
dart run sarus_cli:sarus gen env -d .
cp .env.example .env
APP_ENV=staging PORT=3000 dart run bin/server.dart
```

## Run

```sh
dart pub get
dart run bin/server.dart
```

Built-in and example endpoints:

- `GET /` — `200 OK`: `{"message":"Hello from Sarus!","env":"development"}`
- `GET /health` — `200 OK`: `{"status":"ok"}`
- Any other route — `404 Not Found`: `{"error":"Not Found"}`

## Test & Analyze

```sh
dart format --set-exit-if-changed .
dart analyze --fatal-infos
dart test
```
