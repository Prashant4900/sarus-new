import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:sarus_cli/src/environment/env_generation_result.dart';
import 'package:sarus_cli/src/environment/env_spec.dart';
import 'package:sarus_cli/src/environment/env_template.dart';
import 'package:sarus_cli/src/project/project_files.dart';
import 'package:yaml/yaml.dart';

/// Generates `lib/gen/env.g.dart` and `.env.example` from `sarus.yaml`
/// (with fallback to `pubspec.yaml`'s `sarus.env` section).
abstract final class EnvGenerator {
  /// Relative path of the Sarus project configuration file.
  static const configFilePath = 'sarus.yaml';

  /// Relative path of the generated Dart environment class.
  static const generatedDartPath = 'lib/gen/env.g.dart';

  /// Relative path of the generated example env file.
  static const exampleEnvPath = '.env.example';

  /// Reads `env` configuration from `$directory/sarus.yaml` (or falls back to
  /// `sarus.env` in `$directory/pubspec.yaml`) and generates files if
  /// configured.
  static Future<EnvGenerationResult> generateIfConfigured(
    String directory,
  ) async {
    final loaded = _loadEnvSection(directory);
    if (loaded == null) {
      return EnvGenerationResult.skipped;
    }

    final (sourceLabel, envSection) = loaded;
    final spec = EnvSpec.fromYaml(envSection);
    final changedFiles = await _writeGeneratedFiles(
      directory,
      spec,
      sourceLabel,
    );

    final (defaultPort, dockerVariables) = buildDockerEnv(spec);

    return EnvGenerationResult(
      configured: true,
      changedFiles: List.unmodifiable(changedFiles),
      variableCount: spec.variables.length,
      defaultPort: defaultPort,
      dockerVariables: List.unmodifiable(dockerVariables),
      envFiles: List.unmodifiable(
        spec.flavors.isEmpty ? ['.env'] : spec.flavors.values,
      ),
    );
  }

  /// Rewrites staged config inside [buildDirectory] for production by removing
  /// `flavors`, setting `default: production`, and regenerating
  /// `lib/gen/env.g.dart` and `.env.example`.
  static Future<void> prepareProductionBuild(String buildDirectory) async {
    final loaded = _loadEnvSection(buildDirectory);
    if (loaded == null) {
      return;
    }

    final (_, envSection) = loaded;
    final prodSpec = EnvSpec.fromYaml(envSection).toProduction();

    await writeIfChanged(
      p.join(buildDirectory, configFilePath),
      renderProductionConfigYaml(prodSpec),
    );
    await _writeGeneratedFiles(buildDirectory, prodSpec, 'sarus.yaml (env)');
  }

  static Future<List<String>> _writeGeneratedFiles(
    String directory,
    EnvSpec spec,
    String sourceLabel,
  ) async {
    final files = {
      generatedDartPath: renderEnvDart(spec, sourceLabel: sourceLabel),
      exampleEnvPath: renderExampleEnv(spec),
    };
    final changedFiles = <String>[];
    for (final entry in files.entries) {
      if (await writeIfChanged(p.join(directory, entry.key), entry.value)) {
        changedFiles.add(entry.key);
      }
    }
    return changedFiles;
  }

  static (String, YamlMap)? _loadEnvSection(String directory) {
    final config = File(p.join(directory, configFilePath));
    final fromConfig = config.existsSync();
    final file = fromConfig ? config : File(p.join(directory, 'pubspec.yaml'));
    if (!file.existsSync()) return null;

    final parsed = loadYaml(file.readAsStringSync());
    if (parsed is! YamlMap) return null;

    final section = fromConfig ? parsed : parsed['sarus'];
    if (section is! YamlMap) return null;

    final env = section['env'];
    if (env == null) return null;
    if (env is! YamlMap) {
      final name = fromConfig ? 'env' : 'sarus.env';
      throw FormatException('Expected "$name" to be a YAML map.');
    }
    return (fromConfig ? 'sarus.yaml (env)' : 'pubspec.yaml (sarus.env)', env);
  }
}
