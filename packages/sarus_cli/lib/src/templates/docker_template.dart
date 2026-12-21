import 'package:sarus_cli/src/env_generator.dart';

final _bareEnvValuePattern = RegExp(r'^[A-Za-z0-9_./:-]+$');

/// Generates a multi-stage `Dockerfile` that compiles [target] inside a
/// `dart:stable` builder stage before copying the binary to a slim runtime
/// image.
String buildSourceDockerfile({
  String target = 'bin/server.dart',
  int port = 8080,
  List<DockerEnvVariable> envVariables = const [],
}) {
  final effectiveEnv = envVariables.isEmpty
      ? [
          const DockerEnvVariable(name: 'APP_ENV', value: 'production'),
          const DockerEnvVariable(name: 'HOST', value: '0.0.0.0'),
          DockerEnvVariable(name: 'PORT', value: '$port'),
        ]
      : envVariables;
  final envBlock = _formatDockerEnvBlock(effectiveEnv);

  return '''
FROM dart:stable AS build

WORKDIR /app

# Resolve dependencies first for better layer caching.
COPY pubspec.* ./
RUN dart pub get

COPY . .
RUN mkdir -p /app/assets && dart pub get --offline && \\
    dart compile exe -DSARUS_PRODUCTION=true $target -o /app/server

FROM debian:bookworm-slim

RUN apt-get update && \\
    apt-get install -y --no-install-recommends ca-certificates curl && \\
    rm -rf /var/lib/apt/lists/* && \\
    groupadd --system sarus && \\
    useradd --system --gid sarus --no-create-home sarus

WORKDIR /app

COPY --from=build --chown=sarus:sarus /app/server /app/server
COPY --from=build --chown=sarus:sarus /app/assets /app/assets

$envBlock

EXPOSE $port

USER sarus

HEALTHCHECK --interval=30s --timeout=3s --start-period=5s --retries=3 \\
  CMD curl --fail --silent http://127.0.0.1:\${PORT}/health || exit 1

CMD ["/app/server"]
''';
}

/// Generates a `.dockerignore` inside `build/` excluding local tooling and
/// secret `.env` files while keeping `.env.example`.
String buildDockerignore() {
  return '''
.dart_tool/
.env
.env.*
!.env.example
.git/
Dockerfile
.dockerignore
''';
}

String _formatDockerEnvBlock(List<DockerEnvVariable> variables) {
  final lines = <String>[];
  for (var i = 0; i < variables.length; i++) {
    final variable = variables[i];
    final prefix = i == 0 ? 'ENV ' : '    ';
    final suffix = i < variables.length - 1 ? r' \' : '';
    final formattedValue = _formatDockerEnvValue(variable.value);
    lines.add('$prefix${variable.name}=$formattedValue$suffix');
  }
  return lines.join('\n');
}

String _formatDockerEnvValue(String value) {
  if (value.isEmpty) {
    return '""';
  }
  if (_bareEnvValuePattern.hasMatch(value)) {
    return value;
  }
  final escaped = value
      .replaceAll(r'\', r'\\')
      .replaceAll('"', r'\"')
      .replaceAll(r'$', r'\$')
      .replaceAll('\n', r'\n');
  return '"$escaped"';
}
