import 'dart:io';

final _packageNamePattern = RegExp(r'^[a-z][a-z0-9_]*$');
final _sdkVersionPattern = RegExp(r'^(\d+\.\d+\.\d+)');

/// Returns the host Dart SDK `major.minor.patch` version from
/// [Platform.version].
String detectSdkVersion([String? platformVersion]) {
  final raw = platformVersion ?? Platform.version;
  return _sdkVersionPattern.firstMatch(raw)?.group(1) ?? '3.14.3';
}

/// Returns `true` if [name] is a valid lowercase Dart package identifier.
bool isValidPackageName(String name) => _packageNamePattern.hasMatch(name);

/// Builds the simple starter project file map (relative path -> contents)
/// for [projectName].
///
/// `lib/gen/env.g.dart` and `.env.example` are generated afterward from the
/// emitted `sarus.yaml` via `EnvGenerator.generateIfConfigured`.
Map<String, String> buildProjectTemplate(
  String projectName, {
  String? sdkVersion,
}) {
  final resolvedSdk = sdkVersion ?? detectSdkVersion();
  return {
    '.gitignore': '''
.dart_tool/
build/
pubspec.lock
pubspec_overrides.yaml
.env
.env.*
!.env.example
''',
    'pubspec.yaml':
        '''
name: $projectName
description: A Sarus backend application.
publish_to: none

environment:
  sdk: ^$resolvedSdk

dependencies:
  sarus:
    git:
      url: https://github.com/Prashant4900/sarus-new.git

dev_dependencies:
  sarus_lint:
    git:
      url: https://github.com/Prashant4900/sarus-new.git
      path: packages/sarus_lint
  test: ^1.25.6
''',
    'sarus.yaml': '''
env:
  default: development

  flavors:
    development: .env
    staging: .env.staging
    production: .env.prod

  variables:
    APP_ENV:
      type: string
      default: development
    HOST:
      type: string
      default: 0.0.0.0
    PORT:
      type: int
      default: 8080
    CORS_ORIGINS:
      type: list
      default:
        - "*"
''',
    'analysis_options.yaml': '''
include: package:sarus_lint/analysis_options.yaml
''',
    'bin/server.dart':
        '''
import 'package:$projectName/main.dart';
import 'package:sarus/sarus.dart';

Future<void> main() => Sarus.start(App());
''',
    'lib/config/app_config.dart':
        '''
import 'package:sarus/sarus.dart';

import '../gen/env.g.dart';

/// Centralized configuration for $projectName.
class AppConfig {
  AppConfig({AppEnv? env}) : env = env ?? AppEnv.load();

  /// Allowlisted environment variables loaded from `.env` and OS env.
  final AppEnv env;

  /// CORS policy applied to responses.
  CorsConfig get cors => CorsConfig(allowedOrigins: env.corsOrigins);

  /// Host address the server binds to.
  String get host => env.host;

  /// Port the server listens on.
  int get port => env.port;

  /// Whether the application is running in the `production` flavor.
  bool get isProduction => env.appEnv == 'production';
}
''',
    'lib/main.dart': '''
import 'package:sarus/sarus.dart';

import 'config/app_config.dart';

/// Root Sarus application.
class App extends SarusApplication {
  App({AppConfig? config}) : config = config ?? AppConfig();

  final AppConfig config;

  @override
  Object get host => config.host;

  @override
  int get port => config.port;

  @override
  CorsConfig? get cors => config.cors;

  @override
  void routes(RelicRouter router) {
    router.get('/', (_) {
      return Response.json({
        'message': 'Hello from Sarus!',
        'env': config.env.appEnv,
      });
    });
  }
}
''',
    'test/server_test.dart':
        '''
import 'dart:io';

import 'package:$projectName/config/app_config.dart';
import 'package:$projectName/gen/env.g.dart';
import 'package:$projectName/main.dart';
import 'package:sarus/sarus.dart';
import 'package:test/test.dart';

void main() {
  group('$projectName server', () {
    test('responds to /, /health, CORS preflight, and 404', () async {
      final app = App(
        config: AppConfig(env: AppEnv.fromMap({'APP_ENV': 'test'})),
      );
      final client = SarusTestClient(app);
      addTearDown(app.stop);

      final rootRes = await client.get('/');
      expect(rootRes.statusCode, HttpStatus.ok);
      expect(rootRes.headers['access-control-allow-origin']?.firstOrNull, '*');
      expect(await rootRes.readAsJson(), {
        'message': 'Hello from Sarus!',
        'env': 'test',
      });

      final healthRes = await client.get('/health');
      expect(healthRes.statusCode, HttpStatus.ok);
      expect(await healthRes.readAsJson(), {'status': 'ok'});

      final optionsRes = await client.options('/');
      expect(optionsRes.statusCode, HttpStatus.noContent);
      expect(optionsRes.headers['access-control-allow-origin']?.firstOrNull, '*');

      final missingRes = await client.get('/missing');
      expect(missingRes.statusCode, HttpStatus.notFound);
      expect(await missingRes.readAsJson(), {'error': 'Not Found'});
    });
  });
}
''',
    'README.md':
        '''
# $projectName

Starter Sarus backend application.

## Run

```sh
dart pub get
sarus dev
```

`sarus dev` watches Dart, configuration and `assets/` files for hot restart and logs lifecycle and HTTP request activity automatically. To run without the watcher:

```sh
dart run bin/server.dart
```

Built-in and starter endpoints:

- `GET /` — `200 OK`: `{"message":"Hello from Sarus!","env":"development"}`
- `GET /health` — `200 OK`: `{"status":"ok"}`
- Any other route — `404 Not Found`: `{"error":"Not Found"}`

## Environment & Modules

- Declare allowlisted variables and flavors in `sarus.yaml` under `env` and regenerate `lib/gen/env.g.dart` with `sarus env`.
- Scaffold feature modules under `lib/<name>/` with `sarus module <name>`.

## Build & Docker

```sh
# Create Docker-ready build/ with multi-stage Dockerfile:
sarus build
```

Place runtime files under `assets/` and read them relative to the project working directory. The Docker image copies this directory alongside the compiled server. Serve only explicitly public assets using Relic's `StaticHandler`.

## Test & Analyze

```sh
dart format --set-exit-if-changed .
dart analyze --fatal-infos
dart test
```
''',
  };
}
