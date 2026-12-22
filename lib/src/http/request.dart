import 'dart:convert';

import 'package:relic/relic.dart';
import 'package:sarus/src/exceptions/http_exception.dart';

/// JSON conveniences on native Relic requests and responses.
extension JsonRequest on Request {
  /// Reads a JSON value once, using Relic's streaming body limit.
  Future<Object?> json({int maxLength = 10 * 1024 * 1024}) async {
    try {
      return jsonDecode(await readAsString(maxLength: maxLength));
    } on FormatException {
      throw const BadRequestException('Invalid JSON body.');
    }
  }

  /// Reads a JSON object once, using Relic's streaming body limit.
  Future<Map<String, dynamic>> jsonMap({
    int maxLength = 10 * 1024 * 1024,
  }) async {
    final data = await json(maxLength: maxLength);
    if (data is Map<String, dynamic>) return data;
    throw const BadRequestException('Expected a JSON object.');
  }
}

/// JSON decoding convenience for a native Relic response.
extension JsonResponse on Response {
  /// Reads the response body once as JSON.
  Future<Object?> readAsJson() async => jsonDecode(await readAsString());
}
