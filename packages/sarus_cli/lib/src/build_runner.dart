import 'dart:io';

import 'package:sarus_cli/src/env_generator.dart';
import 'package:sarus_cli/src/templates/docker_template.dart';

/// Callback signature for invoking external CLI tools such as `dart` and
/// `docker`.
typedef BuildProcessRunner = Future<ProcessResult> Function(
  String executable,
  List<String> arguments, {
  String? workingDirectory,
  Map<String, String>? environment,
});

/// Summary returned after a successful [BuildRunner.run].
class BuildResult {
  /// Creates a [BuildResult].
  const new({
    required this.outputPath,
    required this.elapsed,
    this.binarySizeBytes,
    this.generatedEnvFiles = const [],
    this.generatedDockerFiles = const [],
    this.imageTag,
  });

  /// Path to the compiled executable relative to the project (or absolute).
  final String outputPath;

  /// Total duration of the build.
  final Duration elapsed;

  /// Size in bytes of the compiled executable when available.
  final int? binarySizeBytes;

  /// Env files updated by `sarus.env` synchronization before compiling.
  final List<String> generatedEnvFiles;

  /// Docker files created or updated when `docker` / `imageTag` is enabled.
  final List<String> generatedDockerFiles;

  /// Docker image tag built when `imageTag` was provided.
  final String? imageTag;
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

/// Compiles a Sarus backend application into a self-contained production binary
/// and optionally prepares or builds Docker artifacts.
class BuildRunner {
  /// Creates a [BuildRunner] targeting [target] inside [workingDirectory].
  new({
    this.workingDirectory = '.',
    this.target = 'bin/server.dart',
    this.output = 'build/server',
    this.targetOs,
    this.targetArch,
    this.verbosity = 'warning',
    this.defines = const [],
    this.debugInfoPath,
    this.runPubGet,
    this.analyze = false,
    this.docker = false,
    this.imageTag,
    this.force = false,
    StringSink? stdoutSink,
    StringSink? stderrSink,
    BuildProcessRunner? processRunner,
    String? dartExecutable,
  }) : _stdout = stdoutSink ?? stdout,
       _stderr = stderrSink ?? stderr,
       _processRunner = processRunner ?? _defaultProcessRunner,
       _dartExecutable = dartExecutable ?? Platform.resolvedExecutable;

  /// Supported `--target-os` values for `dart compile exe`.
  static const supportedTargetOses = {
    'android',
    'fuchsia',
    'ios',
    'linux',
    'macos',
    'windows',
  };

  /// Supported `--target-arch` values for `dart compile exe`.
  static const supportedTargetArchs = {
    'arm',
    'arm64',
    'arm64e',
    'ia32',
    'riscv32',
    'riscv64',
    'x64',
  };

  /// Supported `--verbosity` values for `dart compile exe`.
  static const supportedVerbosities = {'error', 'warning', 'info', 'all'};

  /// Project root directory containing `pubspec.yaml`.
  final String workingDirectory;

  /// Dart server entrypoint relative to [workingDirectory].
  final String target;

  /// Output path for the compiled executable.
  final String output;

  /// Optional cross-compilation target OS (`linux`, `macos`, `windows`, etc.).
  final String? targetOs;

  /// Optional cross-compilation target CPU architecture (`x64`, `arm64`, etc.).
  final String? targetArch;

  /// Compiler log verbosity (`error`, `warning`, `info`, `all`).
  final String verbosity;

  /// Compile-time `-Dkey=value` environment declarations passed to
  /// `dart compile exe`.
  final List<String> defines;

  /// Optional path passed to `--save-debugging-info` (`-S`).
  final String? debugInfoPath;

  /// Controls running `dart pub get` before compiling (`null` = auto when
  /// missing).
  final bool? runPubGet;

  /// Whether to run `dart analyze --fatal-infos` before compiling.
  final bool analyze;

  /// Whether to generate production `Dockerfile` and `.dockerignore`.
  final bool docker;

  /// Optional Docker image tag to build with `docker build -t <imageTag>`.
  final String? imageTag;

  /// Whether to overwrite existing `Dockerfile` and `.dockerignore`.
  final bool force;

  final StringSink _stdout;
  final StringSink _stderr;
  final BuildProcessRunner _processRunner;
  final String _dartExecutable;

  static Future<ProcessResult> _defaultProcessRunner(
    String executable,
    List<String> arguments, {
    String? workingDirectory,
    Map<String, String>? environment,
  }) {
    return Process.run(
      executable,
      arguments,
      workingDirectory: workingDirectory,
      environment: environment,
    );
  }

  /// Builds the `dart compile exe` argument list for the current configuration.
  List<String> buildCompileArgs() {
    return [
      'compile',
      'exe',
      target,
      '-o',
      output,
      '--verbosity=$verbosity',
      if (targetOs != null) '--target-os=$targetOs',
      if (targetArch != null) '--target-arch=$targetArch',
      if (debugInfoPath != null) '--save-debugging-info=$debugInfoPath',
      for (final define in defines) '-D$define',
    ];
  }

  /// Builds the `docker build` argument list for [tag].
  List<String> buildDockerBuildArgs(String tag) {
    final platform = _dockerPlatformFor(targetArch);
    return [
      'build',
      if (platform != null) ...['--platform', platform],
      '-t',
      tag,
      '.',
    ];
  }

  /// Executes env sync, dependency resolution, compilation, and optional Docker
  /// generation/image build.
  Future<BuildResult> run() async {
    final stopwatch = Stopwatch()..start();
    _validateProject();

    final envResult = await EnvGenerator.generateIfConfigured(workingDirectory);
    if (envResult.changedFiles.isNotEmpty) {
      _stdout.writeln(
        '[sarus] Synced env files: ${envResult.changedFiles.join(', ')}.',
      );
    }

    await _ensureDependencies();
    if (analyze) {
      await _runAnalyze();
    }

    await _compileBinary();

    final generatedDockerFiles = <String>[];
    if (docker || imageTag != null) {
      generatedDockerFiles.addAll(await _ensureDockerFiles());
    }

    if (imageTag != null) {
      await _buildDockerImage(imageTag!);
    }

    stopwatch.stop();
    final outputFile = File(_resolvePath(output));
    final sizeBytes = outputFile.existsSync() ? outputFile.lengthSync() : null;
    final sizeLabel = sizeBytes == null ? '' : ' (${_formatSize(sizeBytes)})';
    final seconds = (stopwatch.elapsedMilliseconds / 1000).toStringAsFixed(1);
    _stdout.writeln('[sarus] Built $output$sizeLabel in ${seconds}s.');

    return BuildResult(
      outputPath: output,
      elapsed: stopwatch.elapsed,
      binarySizeBytes: sizeBytes,
      generatedEnvFiles: envResult.changedFiles,
      generatedDockerFiles: generatedDockerFiles,
      imageTag: imageTag,
    );
  }

  void _validateProject() {
    if (!Directory(workingDirectory).existsSync()) {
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
  }

  Future<void> _ensureDependencies() async {
    final packageConfig = File(_resolvePath('.dart_tool/package_config.json'));
    final shouldRun = runPubGet ?? !packageConfig.existsSync();
    if (!shouldRun) {
      return;
    }

    _stdout.writeln('[sarus] Resolving dependencies (dart pub get)...');
    await _runChecked(_dartExecutable, const [
      'pub',
      'get',
    ], failurePrefix: 'Failed to resolve dependencies');
  }

  Future<void> _runAnalyze() async {
    _stdout.writeln('[sarus] Analyzing project...');
    await _runChecked(_dartExecutable, const [
      'analyze',
      '--fatal-infos',
    ], failurePrefix: 'Static analysis failed');
  }

  Future<void> _compileBinary() async {
    final outputFile = File(_resolvePath(output));
    await outputFile.parent.create(recursive: true);
    if (debugInfoPath != null) {
      await File(_resolvePath(debugInfoPath!)).parent.create(recursive: true);
    }

    _stdout.writeln('[sarus] Compiling $target -> $output...');
    await _runChecked(
      _dartExecutable,
      buildCompileArgs(),
      failurePrefix: 'Compilation failed',
    );
  }

  Future<List<String>> _ensureDockerFiles() async {
    final written = <String>[];
    final skipped = <String>[];

    final candidates = <String, String>{
      'Dockerfile': buildDockerfile(target: target),
      '.dockerignore': buildDockerignore(),
    };

    for (final entry in candidates.entries) {
      final file = File(_resolvePath(entry.key));
      if (file.existsSync() && !force) {
        skipped.add(entry.key);
        continue;
      }
      await file.writeAsString(entry.value);
      written.add(entry.key);
    }

    if (written.isNotEmpty) {
      _stdout.writeln('[sarus] Generated ${written.join(', ')}.');
    }
    if (skipped.isNotEmpty) {
      _stdout.writeln(
        '[sarus] Keeping existing ${skipped.join(', ')} '
        '(pass --force to overwrite).',
      );
    }

    return written;
  }

  Future<void> _buildDockerImage(String tag) async {
    _stdout.writeln('[sarus] Building Docker image "$tag"...');
    try {
      await _runChecked(
        'docker',
        buildDockerBuildArgs(tag),
        failurePrefix: 'Docker build failed',
      );
    } on ProcessException catch (error) {
      throw BuildException(
        'Unable to run "docker": ${error.message}. '
        'Ensure Docker is installed and on PATH.',
      );
    }
    _stdout.writeln('[sarus] Built Docker image "$tag".');
  }

  Future<void> _runChecked(
    String executable,
    List<String> arguments, {
    required String failurePrefix,
  }) async {
    final result = await _processRunner(
      executable,
      arguments,
      workingDirectory: workingDirectory,
    );

    final out = '${result.stdout}'.trim();
    if (out.isNotEmpty) {
      _stdout.writeln(out);
    }

    final err = '${result.stderr}'.trim();
    if (err.isNotEmpty) {
      _stderr.writeln(err);
    }

    if (result.exitCode != 0) {
      throw BuildException(
        '$failurePrefix (exit code ${result.exitCode}).',
        exitCode: result.exitCode,
      );
    }
  }

  String _resolvePath(String relativeOrAbsolute) {
    final file = File(relativeOrAbsolute);
    if (file.isAbsolute) {
      return relativeOrAbsolute;
    }
    if (workingDirectory == '.') {
      return relativeOrAbsolute;
    }
    final normalizedDir = workingDirectory.endsWith('/')
        ? workingDirectory.substring(0, workingDirectory.length - 1)
        : workingDirectory;
    return '$normalizedDir/$relativeOrAbsolute';
  }

  static String? _dockerPlatformFor(String? arch) {
    return switch (arch) {
      'x64' => 'linux/amd64',
      'arm64' => 'linux/arm64',
      'arm' => 'linux/arm/v7',
      'riscv64' => 'linux/riscv64',
      _ => null,
    };
  }

  static String _formatSize(int bytes) {
    if (bytes >= 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    if (bytes >= 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    return '$bytes B';
  }
}
