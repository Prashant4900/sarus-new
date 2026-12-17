/// Generates a production multi-stage `Dockerfile` for compiling and running
/// a Sarus application targeting [target].
String buildDockerfile({String target = 'bin/server.dart', int port = 8080}) {
  return '''
# syntax=docker/dockerfile:1

FROM dart:stable AS build

WORKDIR /app

# Resolve dependencies first for better layer caching.
COPY pubspec.* ./
RUN dart pub get

COPY . .
RUN dart pub get --offline && \\
    dart compile exe $target -o /app/build/server

FROM debian:bookworm-slim

RUN apt-get update && \\
    apt-get install -y --no-install-recommends ca-certificates curl && \\
    rm -rf /var/lib/apt/lists/* && \\
    groupadd --system sarus && \\
    useradd --system --gid sarus --no-create-home sarus

WORKDIR /app

COPY --from=build --chown=sarus:sarus /app/build/server /app/server

ENV APP_ENV=production \\
    HOST=0.0.0.0 \\
    PORT=$port

EXPOSE $port

USER sarus

HEALTHCHECK --interval=30s --timeout=3s --start-period=5s --retries=3 \\
  CMD curl --fail --silent http://127.0.0.1:\${PORT}/health || exit 1

CMD ["/app/server"]
''';
}

/// Generates a `.dockerignore` excluding local build, VCS, and secret env
/// files.
String buildDockerignore() {
  return '''
.dart_tool/
.env
.env.*
!.env.example
.git/
.gitignore
.idea/
.vscode/
build/
Dockerfile
.dockerignore
README.md
test/
''';
}
