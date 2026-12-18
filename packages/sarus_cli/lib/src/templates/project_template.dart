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
/// emitted `pubspec.yaml` via `EnvGenerator.generateIfConfigured`.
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
class AppConfig extends SarusConfig {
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
  void routes(SarusRouter router) {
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
import 'dart:convert';
import 'dart:io';

import 'package:$projectName/config/app_config.dart';
import 'package:$projectName/gen/env.g.dart';
import 'package:$projectName/main.dart';
import 'package:test/test.dart';

Future<(int, String, HttpHeaders)> _request(
  String method,
  int port,
  String path,
) async {
  final client = HttpClient()..findProxy = (_) => 'DIRECT';
  try {
    final request = await client.open(method, '127.0.0.1', port, path);
    final response = await request.close();
    final body = await utf8.decodeStream(response);
    return (response.statusCode, body, response.headers);
  } finally {
    client.close(force: true);
  }
}

void main() {
  group('$projectName server', () {
    test('responds to /, /health, CORS preflight, and 404', () async {
      final app = App(
        config: AppConfig(env: AppEnv.fromMap({'APP_ENV': 'test'})),
      );
      await app.start(host: InternetAddress.loopbackIPv4, port: 0);
      addTearDown(app.stop);

      final (rootStatus, rootBody, rootHeaders) = await _request(
        'GET',
        app.boundPort,
        '/',
      );
      expect(rootStatus, HttpStatus.ok);
      expect(rootHeaders.value('Access-Control-Allow-Origin'), '*');
      expect(jsonDecode(rootBody), {
        'message': 'Hello from Sarus!',
        'env': 'test',
      });

      final (healthStatus, healthBody, _) = await _request(
        'GET',
        app.boundPort,
        '/health',
      );
      expect(healthStatus, HttpStatus.ok);
      expect(jsonDecode(healthBody), {'status': 'ok'});

      final (optionsStatus, _, optionsHeaders) = await _request(
        'OPTIONS',
        app.boundPort,
        '/',
      );
      expect(optionsStatus, HttpStatus.noContent);
      expect(optionsHeaders.value('Access-Control-Allow-Origin'), '*');

      final (missingStatus, missingBody, _) = await _request(
        'GET',
        app.boundPort,
        '/missing',
      );
      expect(missingStatus, HttpStatus.notFound);
      expect(jsonDecode(missingBody), {'error': 'Not Found'});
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

`sarus dev` watches `.dart`, `pubspec.yaml`, and `.env` files for hot restart and logs lifecycle and HTTP request activity automatically. To run without the watcher:

```sh
dart run bin/server.dart
```

Built-in and starter endpoints:

- `GET /` — `200 OK`: `{"message":"Hello from Sarus!","env":"development"}`
- `GET /health` — `200 OK`: `{"status":"ok"}`
- Any other route — `404 Not Found`: `{"error":"Not Found"}`

## Environment & Modules

- Declare allowlisted variables and flavors in `sarus.yaml` under `env` and regenerate `lib/gen/env.g.dart` with `sarus gen-env`.
- Scaffold feature modules under `lib/<name>/` with `sarus module <name>`.

## Build & Docker

```sh
# Create Docker-ready build/ with precompiled Linux binary + Dockerfile:
sarus build
# Or copy sources into build/ to compile inside Docker:
sarus build --no-precompiled
```

## Test & Analyze

```sh
dart format --set-exit-if-changed .
dart analyze --fatal-infos
dart test
```
''',
  };
}
