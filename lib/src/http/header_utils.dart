import 'dart:collection';

import 'package:http_parser/http_parser.dart';
import 'package:relic/relic.dart' as relic;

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

/// Converts Sarus header values into a Relic header store.
relic.Headers buildHeaders(Map<String, Object> headers) {
  return relic.Headers.fromMap({
    for (final entry in headers.entries)
      entry.key: coerceHeaderValues(entry.value),
  });
}

/// Provides the case-insensitive, immutable header map exposed by Sarus.
Map<String, List<String>> headerMap(relic.Headers headers) {
  return UnmodifiableMapView(
    CaseInsensitiveMap<List<String>>.from({
      for (final name in headers.names)
        name.lower: List.unmodifiable(headers.values(name)),
    }),
  );
}
