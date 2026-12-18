# example

Starter template for a Sarus backend application.

## Structure

```text
example/
├── bin/
│   └── server.dart           # Framework bootstrap (`Sarus.start(App())`)
├── lib/
│   ├── main.dart             # Application class (`App extends SarusApplication`)
│   ├── auth/
│   │   ├── router.dart           # AuthRouter extends SarusRouter (/auth)
│   │   ├── controller.dart       # AuthController extends SarusController
│   │   ├── middleware.dart       # AuthMiddleware extends SarusMiddleware
│   │   └── endpoint.dart         # MeEndpoint extends SarusEndpoint (/auth/me)
│   ├── config/
│   │   └── app_config.dart   # Centralized config using generated AppEnv
│   └── gen/
│       └── env.g.dart        # Generated allowlisted env & flavor schema
├── test/
│   └── server_test.dart      # Config & HTTP integration tests
├── .env.example              # Generated sample env variables
├── analysis_options.yaml     # Uses package:sarus_lint/analysis_options.yaml
├── pubspec.yaml              # Dart package dependencies
└── sarus.yaml                # Project config (env flavors & allowlisted variables)
```

## Environment & Flavors

Allowed variables and flavor mappings are declared in `sarus.yaml` under `env`. Running `sarus gen-env` (or `sarus dev` / `sarus build`) generates `lib/gen/env.g.dart` and `.env.example`.

`.env` files are optional. Only declared variables are loaded, and real OS environment variables always override `.env` files:

- `development` (default): `.env`
- `staging`: `.env.staging`
- `production`: `.env.prod`

```sh
# With sarus globally activated (`make activate-cli`), or from repo root:
# dart run sarus_cli:sarus gen-env -d example
sarus gen-env
cp .env.example .env
APP_ENV=staging PORT=3000 dart run bin/server.dart
```

## Run

```sh
dart pub get
# Run with hot restart (`make activate-cli`, or from repo root: dart run sarus_cli:sarus dev -d example):
sarus dev
# Or run the server directly:
dart run bin/server.dart
```

Lifecycle events and incoming HTTP requests are logged automatically by `SarusApplication` via `SarusLogger` and `LoggingMiddleware`.

Built-in and example endpoints:

- `GET /` — `200 OK`: `{"message":"Hello from Sarus!","env":"development"}`
- `GET /health` — `200 OK`: `{"status":"ok"}`
- `POST /auth/login` — `200 OK`: `{"token":"dev-token","email":"..."}`
- `GET /auth/me` (Bearer `dev-token`) — `200 OK`: `{"user":"demo-user"}`
- Any other route — `404 Not Found`: `{"error":"Not Found"}`

## Build & Docker

```sh
dart run sarus_cli:sarus build -d example
docker build -t example example/build
```

## Test & Analyze

```sh
dart format --set-exit-if-changed .
dart analyze --fatal-infos
dart test
```
