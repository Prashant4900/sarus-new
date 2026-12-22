/// Parses `.env` file [content] into a key-value map.
Map<String, String> parseDotEnv(String content) {
  final result = <String, String>{};

  for (final rawLine in content.split(RegExp(r'\r?\n'))) {
    var line = rawLine.trim();
    if (line.isEmpty || line.startsWith('#')) {
      continue;
    }

    if (line.startsWith('export ')) {
      line = line.substring(7).trimLeft();
    }

    final separatorIndex = line.indexOf('=');
    if (separatorIndex <= 0) {
      continue;
    }

    final key = line.substring(0, separatorIndex).trim();
    if (key.isEmpty) {
      continue;
    }

    final rawValue = line.substring(separatorIndex + 1).trim();
    result[key] = _parseDotEnvValue(rawValue);
  }

  return result;
}

String _parseDotEnvValue(String raw) {
  if (raw.length >= 2 && raw.startsWith('"') && raw.endsWith('"')) {
    return raw
        .substring(1, raw.length - 1)
        .replaceAll(r'\n', '\n')
        .replaceAll(r'\r', '\r')
        .replaceAll(r'\t', '\t')
        .replaceAll(r'\"', '"')
        .replaceAll(r'\\', r'\');
  }

  if (raw.length >= 2 && raw.startsWith("'") && raw.endsWith("'")) {
    return raw.substring(1, raw.length - 1);
  }

  final commentIndex = raw.indexOf(' #');
  if (commentIndex >= 0) {
    return raw.substring(0, commentIndex).trimRight();
  }

  return raw;
}
