import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:sarus_cli/src/build/build_exception.dart';
import 'package:sarus_cli/src/project/naming.dart';
import 'package:sarus_cli/src/project/project_files.dart';
import 'package:yaml/yaml.dart';

/// Stages source files and local dependencies into a production build context.
final class SourceStager {
  /// Creates a stager for a validated project and output directory.
  new({required this.workingDirectory, required String outputDirectory})
    : outputDirectory = p.normalize(p.absolute(outputDirectory));

  /// Project source directory.
  final String workingDirectory;

  /// Absolute path to the staged build directory.
  final String outputDirectory;

  final List<String> _copied = [];

  static const Set<String> _ignoredDirectories = {
    ...toolingDirectories,
    '.postman',
    '.sarus_packages',
    'test',
  };

  static const _ignoredFiles = {
    '.dockerignore',
    '.DS_Store',
    'Dockerfile',
    'pubspec_overrides.yaml',
  };

  /// Copies the project and local Dart library dependencies into the bundle.
  Future<List<String>> stage(List<String> envFiles) async {
    await _copyDirectory(
      source: Directory(workingDirectory),
      relativeDir: '',
      excludedPaths: resolveProjectPaths(workingDirectory, envFiles),
    );
    await _stagePathDependencies();
    _copied.sort();
    return _copied;
  }

  /// Makes local library dependencies portable inside the Docker context.
  Future<void> _stagePathDependencies() async {
    final sources = <String, String>{};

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
          final target = p.join(outputDirectory, relative);
          if (previous == null) {
            sources[name] = resolved;
            await Directory(target).create(recursive: true);
            for (final folder in ['lib', 'bin', 'hook', 'src', 'assets']) {
              final files = Directory(p.join(resolved, folder));
              if (files.existsSync()) {
                await _copyDirectory(
                  source: files,
                  relativeDir: p.posix.join('.sarus_packages', name, folder),
                );
              }
            }
            for (final filename in ['LICENSE', 'LICENSE.md', 'LICENSE.txt']) {
              final license = File(p.join(resolved, filename));
              if (license.existsSync()) {
                await license.copy(p.join(target, filename));
                _copied.add(p.posix.join('.sarus_packages', name, filename));
              }
            }
            await stage(resolved, target, root: false);
            _copied.add(p.posix.join('.sarus_packages', name, 'pubspec.yaml'));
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

    await stage(p.absolute(workingDirectory), outputDirectory, root: true);
  }

  Future<void> _copyDirectory({
    required Directory source,
    required String relativeDir,
    Set<String> excludedPaths = const {},
  }) async {
    final entities = source.listSync(followLinks: false);
    for (final entity in entities) {
      final canonical = p.normalize(p.absolute(entity.path));
      if (p.equals(canonical, outputDirectory) ||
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
        await Directory(p.join(outputDirectory, relativePath))
            .create(recursive: true);
        await _copyDirectory(
          source: entity,
          relativeDir: relativePath,
          excludedPaths: excludedPaths,
        );
      } else if (entity is File) {
        if (_isIgnoredFile(name)) {
          continue;
        }
        final destFile = File(p.join(outputDirectory, relativePath));
        await destFile.parent.create(recursive: true);
        await entity.copy(destFile.path);
        _copied.add(relativePath);
      }
    }
  }

  static bool _isIgnoredFile(String name) {
    if (_ignoredFiles.contains(name) || name.endsWith('.iml')) {
      return true;
    }
    return isLocalEnvFile(name);
  }
}
