import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:sarus_cli/src/build/build_exception.dart';
import 'package:sarus_cli/src/build/source_stager.dart';
import 'package:sarus_cli/src/environment/env_generator.dart';
import 'package:sarus_cli/src/templates/docker_template.dart';
import 'package:yaml/yaml.dart';

/// Summary returned after a successful [BuildRunner.run].
class BuildResult {
  /// Creates a [BuildResult].
  const new({
    required this.outputDir,
    required this.elapsed,
    this.packageName = 'app',
    this.generatedEnvFiles = const [],
    this.copiedFiles = const [],
  });

  /// Output build directory prepared as a Docker build context.
  final String outputDir;

  /// Package name read from `pubspec.yaml` (defaults to `'app'`).
  final String packageName;

  /// Total duration of the build.
  final Duration elapsed;

  /// Env files updated by `sarus.env` synchronization before building.
  final List<String> generatedEnvFiles;

  /// Relative source paths copied into [outputDir].
  final List<String> copiedFiles;
}

/// Prepares a self-contained source-based Docker build bundle inside [output].
///
/// Copies project source files into `<output>/`, rewrites staged config for
/// production (stripping `flavors` and defaulting `APP_ENV` to `production`),
/// and emits a multi-stage `Dockerfile` and `.dockerignore` so compilation
/// happens cleanly inside Docker.
class BuildRunner {
  /// Creates a [BuildRunner] targeting [target] inside [workingDirectory].
  new({
    this.workingDirectory = '.',
    this.target = 'bin/server.dart',
    this.output = 'build',
    StringSink? stdoutSink,
  }) : _stdout = stdoutSink ?? stdout;

  /// Project root directory containing `pubspec.yaml`.
  final String workingDirectory;

  /// Dart server entrypoint relative to [workingDirectory].
  final String target;

  /// Output directory for the Docker build bundle (defaults to `'build'`).
  final String output;

  final StringSink _stdout;

  /// Synchronizes env config, copies production sources into [output], and
  /// emits a multi-stage `Dockerfile` and `.dockerignore`.
  Future<BuildResult> run() async {
    final stopwatch = Stopwatch()..start();
    final packageName = _validateAndReadPackageName();

    final envResult = await EnvGenerator.generateIfConfigured(workingDirectory);
    if (envResult.changedFiles.isNotEmpty) {
      _stdout.writeln(
        '[sarus] Synced env files: ${envResult.changedFiles.join(', ')}.',
      );
    }

    await _resetOutputDirectory();
    final outputDirPath = _resolvePath(output);

    _stdout.writeln('[sarus] Preparing Docker bundle in $output/...');
    final stagedFiles = await SourceStager(
      workingDirectory: workingDirectory,
      outputDirectory: outputDirPath,
    ).stage(envResult.envFiles);
    await EnvGenerator.prepareProductionBuild(outputDirPath);

    await File(p.join(outputDirPath, 'Dockerfile')).writeAsString(
      buildSourceDockerfile(
        target: target,
        port: envResult.defaultPort,
        envVariables: envResult.dockerVariables,
      ),
    );
    await File(p.join(outputDirPath, '.dockerignore'))
        .writeAsString(buildDockerignore());

    stopwatch.stop();
    final seconds = (stopwatch.elapsedMilliseconds / 1000).toStringAsFixed(1);
    _stdout
      ..writeln('[sarus] Built Docker bundle in $output/ in ${seconds}s.')
      ..writeln()
      ..writeln('Next steps:')
      ..writeln('  docker build -t $packageName $output');

    return BuildResult(
      outputDir: output,
      packageName: packageName,
      elapsed: stopwatch.elapsed,
      generatedEnvFiles: envResult.changedFiles,
      copiedFiles: stagedFiles,
    );
  }

  String _validateAndReadPackageName() {
    final projectDir = Directory(workingDirectory);
    if (!projectDir.existsSync()) {
      throw BuildException(
        'Project directory "$workingDirectory" does not exist.',
        exitCode: 64,
      );
    }

    final pubspecFile = File(_resolvePath('pubspec.yaml'));
    if (!pubspecFile.existsSync()) {
      throw BuildException(
        'No "pubspec.yaml" found in "$workingDirectory".',
        exitCode: 64,
      );
    }

    final entryFile = File(_resolvePath(target));
    if (!entryFile.existsSync()) {
      throw BuildException(
        'Server entrypoint "$target" not found in "$workingDirectory".',
        exitCode: 64,
      );
    }

    final outputPath = p.normalize(p.absolute(_resolvePath(output)));
    final rootPath = p.normalize(p.absolute(projectDir.path));
    if (p.equals(outputPath, rootPath) || p.isWithin(outputPath, rootPath)) {
      throw const BuildException(
        'Output directory cannot be the project root or a parent directory.',
        exitCode: 64,
      );
    }

    final parsed = loadYaml(pubspecFile.readAsStringSync());
    if (parsed is YamlMap) {
      final rawName = parsed['name'];
      if (rawName is String && rawName.trim().isNotEmpty) {
        return rawName.trim();
      }
    }
    return 'app';
  }

  Future<void> _resetOutputDirectory() async {
    final outputDir = Directory(_resolvePath(output));
    if (outputDir.existsSync()) {
      await outputDir.delete(recursive: true);
    }
    await outputDir.create(recursive: true);
  }

  String _resolvePath(String relativeOrAbsolute) {
    return p.normalize(p.join(workingDirectory, relativeOrAbsolute));
  }
}
