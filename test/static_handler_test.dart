import 'dart:convert';
import 'dart:io';

import 'package:sarus/sarus.dart';
import 'package:test/test.dart';

class _StaticTestApp extends SarusApplication {
  new(this._staticRoot, {this._spaFallback});

  final String _staticRoot;
  final String? _spaFallback;

  @override
  bool get logRequests => false;

  @override
  void routes(SarusRouter router) {
    router
      ..get(
        '/assets/**',
        createStaticHandler(
          _staticRoot,
          maxAge: const Duration(hours: 1),
          useHeaderBytesForContentType: true,
          spaFallback: _spaFallback,
        ),
      )
      ..all('/all-assets/**', createStaticHandler(_staticRoot))
      ..get('/check-segment/:kind', (request) {
        final handler = createStaticHandler(_staticRoot);
        final bad = switch (request.param('kind')) {
          'dot' => const ['.'],
          'dotdot' => const ['..', 'secret.txt'],
          'slash' => const ['a/b'],
          'backslash' => const [r'a\b'],
          'nul' => const ['a\x00b'],
          _ => const <String>[],
        };
        return handler(request.withParams(const {}, remaining: bad));
      });
  }
}

Future<String> _rawGet(int port, String rawTarget) async {
  final socket = await Socket.connect(InternetAddress.loopbackIPv4, port);
  try {
    socket.write(
      'GET $rawTarget HTTP/1.1\r\n'
      'Host: localhost:$port\r\n'
      'Connection: close\r\n\r\n',
    );
    await socket.flush();
    return await utf8.decoder.bind(socket).join();
  } finally {
    await socket.close();
  }
}

void main() {
  late Directory tempParent;
  late Directory publicDir;
  late Directory siblingDir;
  late File secretFile;
  late _StaticTestApp app;
  late SarusServer server;
  late HttpClient client;

  setUp(() async {
    tempParent = await Directory.systemTemp.createTemp('sarus_static_test_');
    publicDir = await Directory('${tempParent.path}/public').create();
    siblingDir = await Directory('${tempParent.path}/public_secret').create();
    secretFile = File('${siblingDir.path}/secret.txt')
      ..writeAsStringSync('TOP_SECRET');

    File('${publicDir.path}/index.html')
        .writeAsStringSync('<!doctype html><html><body>Home</body></html>');
    File('${publicDir.path}/hello.txt').writeAsStringSync('Hello static!');
    File('${publicDir.path}/empty.txt').writeAsStringSync('');
    File('${publicDir.path}/app.js').writeAsStringSync('console.log(1);');
    // Extensionless PNG magic bytes for header-byte MIME sniffing.
    File('${publicDir.path}/mystery').writeAsBytesSync(const [
      0x89,
      0x50,
      0x4E,
      0x47,
      0x0D,
      0x0A,
      0x1A,
      0x0A,
      0x00,
    ]);

    final docsDir = await Directory('${publicDir.path}/docs').create();
    File('${docsDir.path}/index.html').writeAsStringSync('<h1>Docs</h1>');

    final escapedLink = Link('${publicDir.path}/escape.txt');
    await escapedLink.create(secretFile.path);

    final escapedDirLink = Link('${publicDir.path}/escape_dir');
    await escapedDirLink.create(siblingDir.path);

    final brokenLink = Link('${publicDir.path}/broken.txt');
    await brokenLink.create('${tempParent.path}/does_not_exist.txt');

    app = _StaticTestApp(publicDir.path);
    server = await app.start(host: InternetAddress.loopbackIPv4, port: 0);
    client = HttpClient()..findProxy = (_) => 'DIRECT';
  });

  tearDown(() async {
    client.close(force: true);
    await app.stop(force: true);
    await tempParent.delete(recursive: true);
  });

  test(
    'serves files with MIME, Cache-Control, ETag, and HEAD support',
    () async {
      final getReq = await client.getUrl(
        Uri.parse('http://localhost:${server.port}/assets/app.js'),
      );
      final getRes = await getReq.close();
      final body = await utf8.decoder.bind(getRes).join();

      expect(getRes.statusCode, HttpStatus.ok);
      expect(body, 'console.log(1);');
      expect(
        getRes.headers.value(HttpHeaders.contentTypeHeader),
        contains('text/javascript'),
      );
      expect(
        getRes.headers.value(HttpHeaders.cacheControlHeader),
        'public, max-age=3600',
      );
      final etag = getRes.headers.value(HttpHeaders.etagHeader);
      expect(etag, isNotNull);
      expect(getRes.headers.value(HttpHeaders.lastModifiedHeader), isNotNull);

      final headReq = await client.headUrl(
        Uri.parse('http://localhost:${server.port}/assets/app.js'),
      );
      final headRes = await headReq.close();
      final headBody = await headRes.fold<List<int>>(
        <int>[],
        (acc, chunk) => acc..addAll(chunk),
      );
      expect(headRes.statusCode, HttpStatus.ok);
      expect(headBody, isEmpty);
      expect(headRes.contentLength, 'console.log(1);'.length);
    },
  );

  test('sniffs MIME type from leading header bytes', () async {
    final req = await client.getUrl(
      Uri.parse('http://localhost:${server.port}/assets/mystery'),
    );
    final res = await req.close();
    await res.drain<void>();

    expect(res.statusCode, HttpStatus.ok);
    expect(res.headers.value(HttpHeaders.contentTypeHeader), 'image/png');
  });

  test('handles If-None-Match and If-Modified-Since with 304', () async {
    final firstReq = await client.getUrl(
      Uri.parse('http://localhost:${server.port}/assets/hello.txt'),
    );
    final firstRes = await firstReq.close();
    await firstRes.drain<void>();
    final etag = firstRes.headers.value(HttpHeaders.etagHeader)!;
    final lastModified = firstRes.headers.value(
      HttpHeaders.lastModifiedHeader,
    )!;

    // Matching ETag (including strong form against weak server ETag).
    final strongTag = etag.replaceFirst('W/', '');
    final etagReq = await client.getUrl(
      Uri.parse('http://localhost:${server.port}/assets/hello.txt'),
    );
    etagReq.headers.set(HttpHeaders.ifNoneMatchHeader, '"other", $strongTag');
    final etagRes = await etagReq.close();
    final etagBody = await utf8.decoder.bind(etagRes).join();
    expect(etagRes.statusCode, HttpStatus.notModified);
    expect(etagBody, isEmpty);

    // Wildcard ETag.
    final starReq = await client.getUrl(
      Uri.parse('http://localhost:${server.port}/assets/hello.txt'),
    );
    starReq.headers.set(HttpHeaders.ifNoneMatchHeader, '*');
    final starRes = await starReq.close();
    await starRes.drain<void>();
    expect(starRes.statusCode, HttpStatus.notModified);

    // Matching If-Modified-Since.
    final imsReq = await client.getUrl(
      Uri.parse('http://localhost:${server.port}/assets/hello.txt'),
    );
    imsReq.headers.set(HttpHeaders.ifModifiedSinceHeader, lastModified);
    final imsRes = await imsReq.close();
    await imsRes.drain<void>();
    expect(imsRes.statusCode, HttpStatus.notModified);

    // Malformed If-Modified-Since is ignored per RFC 9110.
    final badImsReq = await client.getUrl(
      Uri.parse('http://localhost:${server.port}/assets/hello.txt'),
    );
    badImsReq.headers.set(HttpHeaders.ifModifiedSinceHeader, 'not-a-date');
    final badImsRes = await badImsReq.close();
    final badImsBody = await utf8.decoder.bind(badImsRes).join();
    expect(badImsRes.statusCode, HttpStatus.ok);
    expect(badImsBody, 'Hello static!');
  });

  test(
    'serves defaultDocument and redirects directories lacking slash',
    () async {
      final redirectReq =
          await client.getUrl(
              Uri.parse('http://localhost:${server.port}/assets/docs?v=1'),
            )
            ..followRedirects = false;
      final redirectRes = await redirectReq.close();
      await redirectRes.drain<void>();
      expect(redirectRes.statusCode, HttpStatus.movedPermanently);
      expect(
        redirectRes.headers.value(HttpHeaders.locationHeader),
        '/assets/docs/?v=1',
      );

      final indexReq = await client.getUrl(
        Uri.parse('http://localhost:${server.port}/assets/docs/'),
      );
      final indexRes = await indexReq.close();
      final indexBody = await utf8.decoder.bind(indexRes).join();
      expect(indexRes.statusCode, HttpStatus.ok);
      expect(indexBody, '<h1>Docs</h1>');
    },
  );

  test('rejects path traversal, encoded separators, and NUL bytes', () async {
    final attacks = [
      '/assets/../public_secret/secret.txt',
      '/assets/%2e%2e/public_secret/secret.txt',
      '/assets/..%2Fpublic_secret%2Fsecret.txt',
      '/assets/..%5Cpublic_secret%5Csecret.txt',
      '/assets/hello.txt%00.png',
    ];

    for (final target in attacks) {
      final raw = await _rawGet(server.port, target);
      expect(
        raw,
        anyOf(startsWith('HTTP/1.1 404'), startsWith('HTTP/1.1 400')),
        reason: 'Expected 404/400 for $target, got:\n$raw',
      );
      expect(raw, isNot(contains('TOP_SECRET')));
    }

    // Also verify createStaticHandler rejects raw unsafe segments directly even
    // if an upstream HTTP adapter did not normalize them before dispatch.
    for (final kind in ['dot', 'dotdot', 'slash', 'backslash', 'nul']) {
      final req = await client.getUrl(
        Uri.parse('http://localhost:${server.port}/check-segment/$kind'),
      );
      final res = await req.close();
      await res.drain<void>();
      expect(res.statusCode, HttpStatus.notFound, reason: kind);
    }
  });

  test('rejects symlinks escaping root and broken symlinks', () async {
    for (final path in [
      '/assets/escape.txt',
      '/assets/escape_dir/secret.txt',
      '/assets/broken.txt',
    ]) {
      final req = await client.getUrl(
        Uri.parse('http://localhost:${server.port}$path'),
      );
      final res = await req.close();
      final body = await utf8.decoder.bind(res).join();
      expect(res.statusCode, HttpStatus.notFound, reason: path);
      expect(body, isNot(contains('TOP_SECRET')));
    }
  });

  test('returns 405 for non-GET/HEAD requests', () async {
    final req = await client.postUrl(
      Uri.parse('http://localhost:${server.port}/all-assets/hello.txt'),
    );
    final res = await req.close();
    await res.drain<void>();
    expect(res.statusCode, HttpStatus.methodNotAllowed);
    expect(res.headers.value(HttpHeaders.allowHeader), 'GET, HEAD');
  });

  test('supports spaFallback only for valid GET/HEAD misses', () async {
    final spaApp = _StaticTestApp(publicDir.path, spaFallback: 'index.html');
    final spaServer = await spaApp.start(
      host: InternetAddress.loopbackIPv4,
      port: 0,
    );
    addTearDown(() => spaApp.stop(force: true));

    final req = await client.getUrl(
      Uri.parse('http://localhost:${spaServer.port}/assets/dashboard/settings'),
    );
    final res = await req.close();
    final body = await utf8.decoder.bind(res).join();
    expect(res.statusCode, HttpStatus.ok);
    expect(body, contains('Home'));

    // Traversal must still fail even with spaFallback enabled.
    final attack = await _rawGet(
      spaServer.port,
      '/assets/%2e%2e/public_secret/secret.txt',
    );
    expect(attack, startsWith('HTTP/1.1 404'));
    expect(attack, isNot(contains('Home')));
  });

  test('validates createStaticHandler constructor arguments', () {
    expect(
      () => createStaticHandler('${tempParent.path}/missing'),
      throwsArgumentError,
    );
    expect(
      () =>
          createStaticHandler(publicDir.path, defaultDocument: '../secret.txt'),
      throwsArgumentError,
    );
    expect(
      () => createStaticHandler(publicDir.path, spaFallback: '../secret.txt'),
      throwsArgumentError,
    );
    expect(
      () => createStaticHandler(
        publicDir.path,
        maxAge: const Duration(seconds: -1),
      ),
      throwsArgumentError,
    );
  });

  test(
    'supports single byte Range requests, HEAD, 416, and invalid ranges',
    () async {
      Future<HttpClientResponse> getRange(
        String path, {
        String? range,
        bool head = false,
      }) async {
        final uri = Uri.parse('http://localhost:${server.port}$path');
        final req = head ? await client.headUrl(uri) : await client.getUrl(uri);
        if (range != null) {
          req.headers.set(HttpHeaders.rangeHeader, range);
        }
        return await req.close();
      }

      // Full response advertises Accept-Ranges: bytes.
      final fullRes = await getRange('/assets/hello.txt');
      final fullBody = await utf8.decoder.bind(fullRes).join();
      expect(fullRes.statusCode, HttpStatus.ok);
      expect(fullRes.headers.value(HttpHeaders.acceptRangesHeader), 'bytes');
      expect(fullBody, 'Hello static!');

      // Bounded range (case-insensitive unit name).
      final boundedRes = await getRange(
        '/assets/hello.txt',
        range: 'Bytes=0-4',
      );
      final boundedBody = await utf8.decoder.bind(boundedRes).join();
      expect(boundedRes.statusCode, HttpStatus.partialContent);
      expect(boundedRes.headers.value(HttpHeaders.acceptRangesHeader), 'bytes');
      expect(
        boundedRes.headers.value(HttpHeaders.contentRangeHeader),
        'bytes 0-4/13',
      );
      expect(boundedRes.contentLength, 5);
      expect(boundedBody, 'Hello');

      // Open-ended prefix range.
      final prefixRes = await getRange('/assets/hello.txt', range: 'bytes=6-');
      final prefixBody = await utf8.decoder.bind(prefixRes).join();
      expect(prefixRes.statusCode, HttpStatus.partialContent);
      expect(
        prefixRes.headers.value(HttpHeaders.contentRangeHeader),
        'bytes 6-12/13',
      );
      expect(prefixBody, 'static!');

      // Suffix range.
      final suffixRes = await getRange('/assets/hello.txt', range: 'bytes=-7');
      final suffixBody = await utf8.decoder.bind(suffixRes).join();
      expect(suffixRes.statusCode, HttpStatus.partialContent);
      expect(
        suffixRes.headers.value(HttpHeaders.contentRangeHeader),
        'bytes 6-12/13',
      );
      expect(suffixBody, 'static!');

      // Suffix longer than file size clamps to entire file.
      final longSuffixRes = await getRange(
        '/assets/hello.txt',
        range: 'bytes=-100',
      );
      final longSuffixBody = await utf8.decoder.bind(longSuffixRes).join();
      expect(longSuffixRes.statusCode, HttpStatus.partialContent);
      expect(
        longSuffixRes.headers.value(HttpHeaders.contentRangeHeader),
        'bytes 0-12/13',
      );
      expect(longSuffixBody, 'Hello static!');

      // Clamped end beyond EOF.
      final clampedRes = await getRange(
        '/assets/hello.txt',
        range: 'bytes=6-99',
      );
      final clampedBody = await utf8.decoder.bind(clampedRes).join();
      expect(clampedRes.statusCode, HttpStatus.partialContent);
      expect(
        clampedRes.headers.value(HttpHeaders.contentRangeHeader),
        'bytes 6-12/13',
      );
      expect(clampedBody, 'static!');

      // HEAD with Range returns partial Content-Length and empty body.
      final headRangeRes = await getRange(
        '/assets/hello.txt',
        range: 'bytes=0-4',
        head: true,
      );
      final headBytes = await headRangeRes.fold<List<int>>(
        <int>[],
        (acc, chunk) => acc..addAll(chunk),
      );
      expect(headRangeRes.statusCode, HttpStatus.partialContent);
      expect(
        headRangeRes.headers.value(HttpHeaders.contentRangeHeader),
        'bytes 0-4/13',
      );
      expect(headRangeRes.contentLength, 5);
      expect(headBytes, isEmpty);

      // Unsatisfiable ranges return 416 with Content-Range: bytes */<size>.
      for (final (path, range, expectedSize) in [
        ('/assets/hello.txt', 'bytes=100-200', 13),
        ('/assets/hello.txt', 'bytes=13-', 13),
        ('/assets/hello.txt', 'bytes=-0', 13),
        ('/assets/empty.txt', 'bytes=-5', 0),
      ]) {
        final res = await getRange(path, range: range);
        await res.drain<void>();
        expect(
          res.statusCode,
          HttpStatus.requestedRangeNotSatisfiable,
          reason: '$path $range',
        );
        expect(
          res.headers.value(HttpHeaders.contentRangeHeader),
          'bytes */$expectedSize',
          reason: '$path $range',
        );
      }

      // Invalid, non-bytes, empty, or multi-range headers are ignored (200).
      for (final badRange in [
        'bytes=5-2',
        'items=0-4',
        'bytes=0-1, 3-4',
        'bytes=-',
      ]) {
        final res = await getRange('/assets/hello.txt', range: badRange);
        final body = await utf8.decoder.bind(res).join();
        expect(res.statusCode, HttpStatus.ok, reason: badRange);
        expect(body, 'Hello static!', reason: badRange);
      }
    },
  );
}
