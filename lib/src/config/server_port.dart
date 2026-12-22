/// Parses an optional server port, validating the TCP port range.
int? parseServerPort(String? rawPort) {
  final trimmed = rawPort?.trim();
  if (trimmed == null || trimmed.isEmpty) {
    return null;
  }
  final parsed = int.tryParse(trimmed);
  if (parsed == null || parsed < 0 || parsed > 65535) {
    throw FormatException(
      'Invalid PORT environment variable "$rawPort". '
      'Expected an integer between 0 and 65535.',
    );
  }
  return parsed;
}
