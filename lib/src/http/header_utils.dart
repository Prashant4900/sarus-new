/// Converts a header value (`String`, `Iterable<String>`, or `Object`) into an
/// unmodifiable list of string values.
List<String> coerceHeaderValues(Object value) {
  if (value is Iterable<String>) {
    return List.unmodifiable(value);
  }
  if (value is Iterable<Object?>) {
    return List.unmodifiable(value.map((item) => '$item'));
  }
  return List.unmodifiable(['$value']);
}
