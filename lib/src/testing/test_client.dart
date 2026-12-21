import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:relic/relic.dart';
import 'package:sarus/src/core/application.dart';
import 'package:stream_channel/stream_channel.dart';

/// In-process test client using Relic's public adapter interface.
class SarusTestClient {
  /// Creates a test client for an application.
  new(this.application, {this.defaultHeaders = const {}});

  /// Application under test.
  final SarusApplication application;

  /// Default request headers.
  final Map<String, String> defaultHeaders;

  /// Sends a synthetic request to the native Relic pipeline.
  Future<Response> send(
    String method,
    String path, {
    Map<String, String>? headers,
    Object? json,
    String? body,
  }) async {
    if (json != null && body != null) {
      throw ArgumentError('Pass either json or body.');
    }
    final adapter = _MemoryAdapter();
    final server = RelicServer(() => adapter);
    final handler = await application.buildHandler();
    await server.mountAndStart(handler);
    try {
      final uri = Uri.parse('http://localhost').resolve(path);
      final requestHeaders = Headers.build((target) {
        defaultHeaders.forEach((name, value) => target[name] = [value]);
        headers?.forEach((name, value) => target[name] = [value]);
        if (json != null) target['content-type'] = ['application/json'];
      });
      final exchange = _MemoryExchange(
        Method.parse(method),
        uri,
        requestHeaders,
        body == null && json == null
            ? Body.empty()
            : Body(
                bytes: Uint8List.fromList(
                  utf8.encode(json == null ? body! : jsonEncode(json)),
                ),
              ),
      );
      await adapter.sink(exchange);
      return await exchange.response.future;
    } finally {
      await server.close();
    }
  }

  /// Sends GET.
  Future<Response> get(String path, {Map<String, String>? headers}) =>
      send('GET', path, headers: headers);

  /// Sends POST.
  Future<Response> post(
    String path, {
    Map<String, String>? headers,
    Object? json,
    String? body,
  }) => send('POST', path, headers: headers, json: json, body: body);

  /// Sends PUT.
  Future<Response> put(
    String path, {
    Map<String, String>? headers,
    Object? json,
    String? body,
  }) => send('PUT', path, headers: headers, json: json, body: body);

  /// Sends PATCH.
  Future<Response> patch(
    String path, {
    Map<String, String>? headers,
    Object? json,
    String? body,
  }) => send('PATCH', path, headers: headers, json: json, body: body);

  /// Sends DELETE.
  Future<Response> delete(String path, {Map<String, String>? headers}) =>
      send('DELETE', path, headers: headers);

  /// Sends HEAD.
  Future<Response> head(String path, {Map<String, String>? headers}) =>
      send('HEAD', path, headers: headers);

  /// Sends OPTIONS.
  Future<Response> options(String path, {Map<String, String>? headers}) =>
      send('OPTIONS', path, headers: headers);
}

final class _MemoryAdapter implements Adapter {
  late ExchangeSink sink;
  @override
  AdapterCapabilities get capabilities => const AdapterCapabilities();
  @override
  List<Listener> get listeners => const [];
  @override
  ConnectionsInfo get connectionsInfo => (active: 0, closing: 0, idle: 0);
  @override
  void start(ExchangeSink sink) => this.sink = sink;
  @override
  Future<void> close({bool force = false}) async {}
}

final class _MemoryExchange implements AdapterExchange {
  new(this.method, this.url, this.headers, this.body);
  final Method method;
  final Uri url;
  final Headers headers;
  final Body body;
  final response = Completer<Response>();
  final _finished = Completer<ExchangeEnd>();
  final _cancelled = Completer<void>();
  @override
  HttpProtocol get protocol => HttpProtocol.http11;
  @override
  Request toRequest(RequestFactory create) =>
      create(method, this, url: url, headers: headers, body: body);
  @override
  void respond(Response result) {
    response.complete(result);
    _finished.complete(ExchangeEnd.completed);
  }

  @override
  void abort() {
    response.completeError(StateError('Exchange aborted'));
    _finished.complete(ExchangeEnd.aborted);
  }

  @override
  Future<void> get cancelled => _cancelled.future;
  @override
  Future<ExchangeEnd> get done => _finished.future;
  @override
  StreamChannel<Uint8List> hijack() =>
      throw UnsupportedError('Use a network test for hijacks.');
  @override
  RelicWebSocket upgradeWebSocket(String acceptKey) =>
      throw UnsupportedError('Use a network test for WebSockets.');
}
