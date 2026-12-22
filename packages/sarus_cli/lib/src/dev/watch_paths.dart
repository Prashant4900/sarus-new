import 'package:path/path.dart' as p;
import 'package:sarus_cli/src/project/project_files.dart';

/// Returns `true` if a file system change at [path] (or move [destination])
/// should trigger a development server restart.
///
/// Matches `.dart` files, `sarus.yaml`, `pubspec.yaml`, and `.env` / `.env.*`
/// files (excluding `.env.example`) and runtime `assets/` outside ignored directories such as
/// `.dart_tool`, `.git`, `build`, `.idea`, and `.vscode`.
bool shouldTriggerRestart(String path, {String? destination}) {
  return _isWatchedPath(path) ||
      (destination != null && _isWatchedPath(destination));
}

bool _isWatchedPath(String rawPath) {
  final segments = p.split(rawPath);
  if (segments.any(toolingDirectories.contains)) {
    return false;
  }

  final fileName = p.basename(rawPath);
  if (fileName == '.env.example') {
    return false;
  }

  return segments.contains('assets') ||
      fileName.endsWith('.dart') ||
      fileName == 'sarus.yaml' ||
      fileName == 'pubspec.yaml' ||
      isLocalEnvFile(fileName);
}
