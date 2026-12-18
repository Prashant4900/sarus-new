import 'dart:convert';
import 'dart:io';

import 'package:sarus_cli/src/env_generator.dart';
import 'package:sarus_cli/src/templates/docker_template.dart';
import 'package:yaml/yaml.dart';

/// Callback signature for invoking external CLI tools such as `dart`.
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
    required this.outputDir,
    required this.precompiled,
    required this.elapsed,
    this.packageName = 'app',
    this.binaryPath,
    this.binarySizeBytes,
    this.generatedEnvFiles = const [],
    this.copiedFiles = const [],
  });

  /// Output build directory prepared as a Docker build context.
  final String outputDir;

  /// Whether a Linux executable was precompiled locally into [outputDir].
  final bool precompiled;

  /// Package name read from `pubspec.yaml` (defaults to `'app'`).
  final String packageName;

  /// Total duration of the build.
  final Duration elapsed;

  /// Path to the compiled executable when [precompiled] is `true`.
  final String? binaryPath;

  /// Size in bytes of the compiled executable when [precompiled] is `true`.
  final int? binarySizeBytes;

  /// Env files updated by `sarus.env` synchronization before building.
  final List<String> generatedEnvFiles;

  /// Relative source paths copied into [outputDir] when [precompiled] is
  /// `false`.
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

/// Prepares a self-contained Docker build bundle inside [output].
///
/// When [precompiled] is `true` (default), compiles a Linux server binary into
/// `<output>/server` along with a slim runtime `Dockerfile` and `.dockerignore`.
/// When [precompiled] is `false`, copies the project source files into
/// `<output>/` along with a multi-stage `Dockerfile` so compilation happens
/// during `docker build`.
class BuildRunner {
  /// Creates a [BuildRunner] targeting [target] inside [workingDirectory].
  new({
    this.workingDirectory = '.',
    this.target = 'bin/server.dart',
    this.output = 'build',
    this.precompiled = true,
    this.targetArch,
    StringSink? stdoutSink,
    StringSink? stderrSink,
    BuildProcessRunner? processRunner,
    String? dartExecutable,
  }) : _stdout = stdoutSink ?? stdout,
       _stderr = stderrSink ?? stderr,
       _processRunner = processRunner ?? _defaultProcessRunner,
       _dartExecutable = dartExecutable ?? Platform.resolvedExecutable;

  /// Supported Linux `--target-arch` values when [precompiled] is `true`.
  static const supportedTargetArchs = {'arm', 'arm64', 'riscv64', 'x64'};

  static const _ignoredDirectories = {
    '.dart_tool',
    '.git',
    '.idea',
    '.vscode',
    'build',
    'test',
  };

  static const _ignoredFiles = {'.dockerignore', '.DS_Store', 'Dockerfile'};

  /// Project root directory containing `pubspec.yaml`.
  final String workingDirectory;

  /// Dart server entrypoint relative to [workingDirectory].
  final String target;

  /// Output directory for the Docker build bundle (defaults to `'build'`).
  final String output;

  /// Whether to precompile `<output>/server` locally (`true`) or copy source
  /// files for compilation during `docker build` (`false`).
  final bool precompiled;

  /// Optional Linux CPU architecture (`arm`, `arm64`, `riscv64`, `x64`).
  final String? targetArch;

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

  /// Builds the `dart compile exe` argument list for compiling inside
  /// [output] to `server` targeting Linux.
  List<String> buildCompileArgs() {
    return [
      'compile',
      'exe',
      target,
      '-o',
      'server',
      '--verbosity=warning',
      '--target-os=linux',
      if (targetArch != null) '--target-arch=$targetArch',
      '-DSARUS_PRODUCTION=true',
    ];
  }

  /// Synchronizes env config, prepares a production source bundle in [output],
  /// optionally compiles `server` and removes staged sources when [precompiled]
  /// is `true`, and emits `Dockerfile` and `.dockerignore` inside [output].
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

    _stdout.writeln('[sarus] Preparing production bundle in $output/...');
    final stagedFiles = await _copyProjectSources();
    await EnvGenerator.prepareProductionBuild(outputDirPath);

    String? binaryPath;
    int? binarySizeBytes;

    if (precompiled) {
      await _ensureDependencies();
      await _writeBuildPackageConfig(packageName, outputDirPath);

      binaryPath = _joinPath(output, 'server');
      _stdout.writeln('[sarus] Compiling $target -> $binaryPath...');
      await _runChecked(
        _dartExecutable,
        buildCompileArgs(),
        workingDirectory: outputDirPath,
        failurePrefix: 'Compilation failed',
      );

      final binaryFile = File(_resolvePath(binaryPath));
      if (binaryFile.existsSync()) {
        binarySizeBytes = binaryFile.lengthSync();
      }

      await _cleanupStagedFiles(outputDirPath);
      await File(_resolvePath(_joinPath(output, 'Dockerfile'))).writeAsString(
        buildPrecompiledDockerfile(
          port: envResult.defaultPort,
          envVariables: envResult.dockerVariables,
        ),
      );
    } else {
      await File(_resolvePath(_joinPath(output, 'Dockerfile'))).writeAsString(
        buildSourceDockerfile(
          target: target,
          port: envResult.defaultPort,
          envVariables: envResult.dockerVariables,
        ),
      );
    }

    await File(_resolvePath(_joinPath(output, '.dockerignore')))
        .writeAsString(buildDockerignore());

    stopwatch.stop();
    final seconds = (stopwatch.elapsedMilliseconds / 1000).toStringAsFixed(1);
    final sizeLabel = binarySizeBytes == null
        ? ''
        : ' (${_formatSize(binarySizeBytes)})';
    _stdout
      ..writeln(
        '[sarus] Built Docker bundle in $output/$sizeLabel in ${seconds}s.',
      )
      ..writeln()
      ..writeln('Next steps:')
      ..writeln('  docker build -t $packageName $output');

    return BuildResult(
      outputDir: output,
      precompiled: precompiled,
      packageName: packageName,
      elapsed: stopwatch.elapsed,
      binaryPath: binaryPath,
      binarySizeBytes: binarySizeBytes,
      generatedEnvFiles: envResult.changedFiles,
      copiedFiles: precompiled ? const [] : stagedFiles,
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

    final outputPath = _resolveCanonicalPath(_resolvePath(output));
    final rootPath = _resolveCanonicalPath(projectDir.path);
    if (outputPath == rootPath || rootPath.startsWith('$outputPath/')) {
      throw const BuildException(
        'Output directory cannot be the project root or a parent directory.',
        exitCode: 64,
      );
    }

    final parsed = loadYaml(pubspecFile.readAsStringSync());
    if (parsed is YamlMap) {
      final name = parsed['name'];
      if (name is String && name.trim().isNotEmpty) {
        return name.trim();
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

  Future<void> _ensureDependencies() async {
    if (_findPackageConfigFile() != null) {
      return;
    }

    _stdout.writeln('[sarus] Resolving dependencies (dart pub get)...');
    await _runChecked(_dartExecutable, const [
      'pub',
      'get',
    ], failurePrefix: 'Failed to resolve dependencies');
  }

  File? _findPackageConfigFile() {
    final localConfig = File(_resolvePath('.dart_tool/package_config.json'));
    if (localConfig.existsSync()) {
      return localConfig;
    }

    final pubspecFile = File(_resolvePath('pubspec.yaml'));
    final parsed = loadYaml(pubspecFile.readAsStringSync());
    if (parsed is YamlMap && parsed['resolution'] == 'workspace') {
      var current = Directory(_resolveCanonicalPath(workingDirectory));
      while (true) {
        final parent = current.parent;
        if (parent.path == current.path) {
          break;
        }
        current = parent;
        final candidate = File(
          '${current.path}/.dart_tool/package_config.json',
        );
        if (candidate.existsSync()) {
          return candidate;
        }
      }
    }
    return null;
  }

  Future<void> _writeBuildPackageConfig(
    String packageName,
    String outputDirPath,
  ) async {
    final sourceFile = _findPackageConfigFile();
    if (sourceFile == null) {
      return;
    }

    final rawContent = sourceFile.readAsStringSync().trim();
    if (rawContent.isEmpty) {
      return;
    }

    final decoded = jsonDecode(rawContent);
    if (decoded is! Map<String, dynamic>) {
      return;
    }

    final sourceUri = sourceFile.absolute.uri;
    final outputUri = Directory(outputDirPath).absolute.uri.normalizePath();
    final packages = decoded['packages'];
    if (packages is List) {
      final rewritten = <Map<String, dynamic>>[];
      for (final item in packages) {
        if (item is! Map<String, dynamic>) {
          continue;
        }
        final updated = Map<String, dynamic>.from(item);
        if (updated['name'] == packageName) {
          updated['rootUri'] = outputUri.toString();
        } else if (updated['rootUri'] is String) {
          final rawUri = Uri.parse(updated['rootUri'] as String);
          if (!rawUri.hasScheme) {
            updated['rootUri'] = sourceUri
                .resolveUri(rawUri)
                .normalizePath()
                .toString();
          }
        }
        rewritten.add(updated);
      }
      decoded['packages'] = rewritten;
    }

    final destFile = File('$outputDirPath/.dart_tool/package_config.json');
    await destFile.parent.create(recursive: true);
    await destFile.writeAsString(jsonEncode(decoded));
  }

  Future<void> _cleanupStagedFiles(String outputDirPath) async {
    final outputDir = Directory(outputDirPath);
    for (final entity in outputDir.listSync(followLinks: false)) {
      if (_basename(entity.path) == 'server') {
        continue;
      }
      await entity.delete(recursive: true);
    }
  }

  Future<List<String>> _copyProjectSources() async {
    final projectDir = Directory(workingDirectory);
    final rootPath = _resolveCanonicalPath(projectDir.path);
    final outputCanonical = _resolveCanonicalPath(_resolvePath(output));
    final copied = <String>[];

    await _copyDirectory(
      source: projectDir,
      rootPath: rootPath,
      outputCanonical: outputCanonical,
      relativeDir: '',
      copied: copied,
    );

    copied.sort();
    return copied;
  }

  Future<void> _copyDirectory({
    required Directory source,
    required String rootPath,
    required String outputCanonical,
    required String relativeDir,
    required List<String> copied,
  }) async {
    final entities = source.listSync(followLinks: false);
    for (final entity in entities) {
      final canonical = _resolveCanonicalPath(entity.path);
      if (canonical == outputCanonical) {
        continue;
      }

      final name = _basename(entity.path);
      final relativePath = relativeDir.isEmpty ? name : '$relativeDir/$name';

      if (entity is Directory) {
        if (_ignoredDirectories.contains(name)) {
          continue;
        }
        await Directory(_resolvePath(_joinPath(output, relativePath)))
            .create(recursive: true);
        await _copyDirectory(
          source: entity,
          rootPath: rootPath,
          outputCanonical: outputCanonical,
          relativeDir: relativePath,
          copied: copied,
        );
      } else if (entity is File) {
        if (_isIgnoredFile(name)) {
          continue;
        }
        final destFile = File(_resolvePath(_joinPath(output, relativePath)));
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

  Future<void> _runChecked(
    String executable,
    List<String> arguments, {
    required String failurePrefix,
    String? workingDirectory,
  }) async {
    final result = await _processRunner(
      executable,
      arguments,
      workingDirectory: workingDirectory ?? this.workingDirectory,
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

  static String _resolveCanonicalPath(String path) {
    final normalized = Directory(path).absolute.uri
        .normalizePath()
        .toFilePath();
    if (normalized.length > 1 && normalized.endsWith('/')) {
      return normalized.substring(0, normalized.length - 1);
    }
    return normalized;
  }

  static String _joinPath(String base, String child) {
    final normalized = base.endsWith('/')
        ? base.substring(0, base.length - 1)
        : base;
    return '$normalized/$child';
  }

  static String _basename(String path) {
    final normalized = path.endsWith('/')
        ? path.substring(0, path.length - 1)
        : path;
    final index = normalized.lastIndexOf(Platform.pathSeparator);
    final slashIndex = normalized.lastIndexOf('/');
    final cut = index > slashIndex ? index : slashIndex;
    return cut == -1 ? normalized : normalized.substring(cut + 1);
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
