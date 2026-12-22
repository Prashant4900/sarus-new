import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:sarus_cli/src/env_generator.dart';
import 'package:sarus_cli/src/templates/docker_template.dart';
import 'package:sarus_cli/src/templates/project_template.dart';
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

/// Exception thrown when [BuildRunner] fails validation or a build step.
class BuildException implements Exception {
  /// Creates a [BuildException] with a user-facing [message] and [exitCode].
  const new(this.message, {this.exitCode = 1});

  /// Description of the failure.
  final String message;

  /// Process exit code associated with the failure.
  final int exitCode;

  @override
  String toString() => message;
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

  static const _ignoredDirectories = {
    '.dart_tool',
    '.git',
    '.idea',
    '.vscode',
    '.postman',
    '.sarus_packages',
    'build',
    'test',
  };

  static const _ignoredFiles = {
    '.dockerignore',
    '.DS_Store',
    'Dockerfile',
    'pubspec_overrides.yaml',
  };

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
    final stagedFiles = await _copyProjectSources(envResult.envFiles);
    await _stagePathDependencies(stagedFiles);
    await EnvGenerator.prepareProductionBuild(outputDirPath);

    await File(_resolvePath(p.join(output, 'Dockerfile'))).writeAsString(
      buildSourceDockerfile(
        target: target,
        port: envResult.defaultPort,
        envVariables: envResult.dockerVariables,
      ),
    );
    await File(_resolvePath(p.join(output, '.dockerignore')))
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

  Future<List<String>> _copyProjectSources(List<String> envFiles) async {
    final projectDir = Directory(workingDirectory);
    final outputCanonical = p.normalize(p.absolute(_resolvePath(output)));
    final copied = <String>[];

    await _copyDirectory(
      source: projectDir,
      outputCanonical: outputCanonical,
      relativeDir: '',
      copied: copied,
      excludedPaths: envFiles
          .map(
            (file) => p.normalize(p.absolute(p.join(workingDirectory, file))),
          )
          .toSet(),
    );

    copied.sort();
    return copied;
  }

  /// Makes local library dependencies portable inside the Docker context.
  Future<void> _stagePathDependencies(List<String> copied) async {
    final sources = <String, String>{};
    final outputRoot = p.absolute(_resolvePath(output));

    Future<void> stage(
      String source,
      String destination, {
      required bool root,
    }) async {
      final file = File(p.join(source, 'pubspec.yaml'));
      if (!file.existsSync()) {
        throw BuildException('Local dependency has no pubspec.yaml: $source');
      }
      final parsed = loadYaml(file.readAsStringSync());
      if (parsed is! YamlMap) {
        throw BuildException('Invalid pubspec.yaml: $source');
      }
      final manifest = Map<Object?, Object?>.of(parsed);
      var changed = manifest.remove('resolution') != null;
      changed = manifest.remove('workspace') != null || changed;
      if (!root) {
        manifest
          ..remove('dev_dependencies')
          ..remove('dependency_overrides');
        changed = true;
      }
      for (final section in [
        'dependencies',
        'dev_dependencies',
        'dependency_overrides',
      ]) {
        final dependencies = manifest[section];
        if (dependencies is! YamlMap) continue;
        final entries = Map<Object?, Object?>.of(dependencies);
        for (final entry in dependencies.entries) {
          final value = entry.value;
          if (value is! YamlMap || value['path'] is! String) {
            continue;
          }
          final name = entry.key;
          if (name is! String || !isValidPackageName(name)) {
            throw BuildException('Invalid local package name: $name');
          }
          final directory = Directory(p.join(source, value['path'] as String));
          if (!directory.existsSync()) {
            throw BuildException(
              'Local package "$name" does not exist: ${directory.path}',
            );
          }
          final resolved = directory.resolveSymbolicLinksSync();
          final previous = sources[name];
          if (previous != null && previous != resolved) {
            throw BuildException(
              'Conflicting local paths for package "$name".',
            );
          }
          final relative = p.join('.sarus_packages', name);
          final target = p.join(outputRoot, relative);
          if (previous == null) {
            sources[name] = resolved;
            await Directory(target).create(recursive: true);
            for (final folder in ['lib', 'bin', 'hook', 'src', 'assets']) {
              final files = Directory(p.join(resolved, folder));
              if (files.existsSync()) {
                await _copyDirectory(
                  source: files,
                  outputCanonical: outputRoot,
                  relativeDir: p.posix.join('.sarus_packages', name, folder),
                  copied: copied,
                );
              }
            }
            for (final filename in ['LICENSE', 'LICENSE.md', 'LICENSE.txt']) {
              final license = File(p.join(resolved, filename));
              if (license.existsSync()) {
                await license.copy(p.join(target, filename));
                copied.add(p.posix.join('.sarus_packages', name, filename));
              }
            }
            await stage(resolved, target, root: false);
            copied.add(p.posix.join('.sarus_packages', name, 'pubspec.yaml'));
          }
          entries[name] = {
            'path': p
                .relative(target, from: destination)
                .split(p.separator)
                .join('/'),
          };
          changed = true;
        }
        manifest[section] = entries;
      }
      if (changed) {
        await File(p.join(destination, 'pubspec.yaml')).writeAsString(
          '${const JsonEncoder.withIndent('  ').convert(manifest)}\n',
        );
      }
    }

    await stage(p.absolute(workingDirectory), outputRoot, root: true);
    copied.sort();
  }

  Future<void> _copyDirectory({
    required Directory source,
    required String outputCanonical,
    required String relativeDir,
    required List<String> copied,
    Set<String> excludedPaths = const {},
  }) async {
    final entities = source.listSync(followLinks: false);
    for (final entity in entities) {
      final canonical = p.normalize(p.absolute(entity.path));
      if (p.equals(canonical, outputCanonical) ||
          excludedPaths.contains(canonical)) {
        continue;
      }

      final name = p.basename(entity.path);
      final relativePath = relativeDir.isEmpty
          ? name
          : p.posix.join(relativeDir, name);

      if (entity is Directory) {
        if (_ignoredDirectories.contains(name)) {
          continue;
        }
        await Directory(_resolvePath(p.join(output, relativePath)))
            .create(recursive: true);
        await _copyDirectory(
          source: entity,
          outputCanonical: outputCanonical,
          relativeDir: relativePath,
          copied: copied,
          excludedPaths: excludedPaths,
        );
      } else if (entity is File) {
        if (_isIgnoredFile(name)) {
          continue;
        }
        final destFile = File(_resolvePath(p.join(output, relativePath)));
        await destFile.parent.create(recursive: true);
        await entity.copy(destFile.path);
        copied.add(relativePath);
      }
    }
  }

  static bool _isIgnoredFile(String name) {
    if (_ignoredFiles.contains(name) || name.endsWith('.iml')) {
      return true;
    }
    if (name == '.env' ||
        (name.startsWith('.env.') && name != '.env.example')) {
      return true;
    }
    return false;
  }

  String _resolvePath(String relativeOrAbsolute) {
    return p.normalize(p.join(workingDirectory, relativeOrAbsolute));
  }
}
