import 'dart:io';

import 'package:path/path.dart' as p;

/// Local directories excluded from source watching and production staging.
const toolingDirectories = {'.dart_tool', '.git', '.idea', '.vscode', 'build'};

/// Whether a filename denotes a private dotenv file.
bool isLocalEnvFile(String name) =>
    name == '.env' || (name.startsWith('.env.') && name != '.env.example');

/// Resolves configured paths against the project directory.
Set<String> resolveProjectPaths(String directory, Iterable<String> paths) =>
    paths
        .map((file) => p.normalize(p.absolute(p.join(directory, file))))
        .toSet();

/// Writes a file, creating its parent directory if it does not exist.
Future<void> writeProjectFile(String path, String content) async {
  final file = File(path);
  await file.parent.create(recursive: true);
  await file.writeAsString(content);
}

/// Writes template files into the given project or module directory.
Future<void> writeTemplateFiles(
  String directory,
  Map<String, String> files,
) async {
  for (final entry in files.entries) {
    await writeProjectFile(p.join(directory, entry.key), entry.value);
  }
}

/// Writes a generated file only when its content differs.
Future<bool> writeIfChanged(String path, String content) async {
  final file = File(path);
  if (file.existsSync() && file.readAsStringSync() == content) return false;
  await writeProjectFile(path, content);
  return true;
}
