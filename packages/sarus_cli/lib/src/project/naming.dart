final _packageNamePattern = RegExp(r'^[a-z][a-z0-9_]*$');

/// Returns `true` if [name] is a valid lowercase Dart package identifier.
bool isValidPackageName(String name) => _packageNamePattern.hasMatch(name);

/// Converts a `snake_case` module name to `PascalCase`.
String toPascalCase(String name) {
  return name
      .split('_')
      .where((part) => part.isNotEmpty)
      .map(_capitalize)
      .join();
}

/// Converts an `UPPER_SNAKE_CASE` environment variable name to `camelCase`.
String toCamelCase(String name) {
  final parts = name
      .split(RegExp('[^A-Za-z0-9]+'))
      .where((part) => part.isNotEmpty)
      .toList();
  if (parts.isEmpty) {
    return 'value';
  }

  final buffer = StringBuffer(parts.first.toLowerCase());
  for (final part in parts.skip(1)) {
    buffer.write(_capitalize(part.toLowerCase()));
  }
  return buffer.toString();
}

String _capitalize(String value) =>
    '${value[0].toUpperCase()}${value.substring(1)}';
