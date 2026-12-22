import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:example/config/app_config.dart';
import 'package:example/gen/env.g.dart';
import 'package:example/main.dart';
import 'package:sarus/sarus.dart';
import 'package:test/test.dart';

void main() {
  group('AppConfig', () {
    test('selects the exact configured environment filename', () async {
      final dir = await Directory.systemTemp.createTemp('sarus_app_env_');
      addTearDown(() => dir.delete(recursive: true));
      await File('${dir.path}/${AppEnv.flavors['development']}')
          .writeAsString('PORT=8081');
      await File('${dir.path}/${AppEnv.flavors['staging']}')
          .writeAsString('PORT=8082');
      await File('${dir.path}/.env').writeAsString('PORT=9999');
      expect(AppEnv.load(baseDirectory: dir.path, environment: {}).port, 8081);
      expect(
        AppEnv.load(
          baseDirectory: dir.path,
          environment: {'APP_ENV': 'staging'},
        ).port,
        8082,
      );
    });

    test('loads environment defaults and allowlisted overrides', () {
      final env = AppEnv.fromMap({
        'APP_ENV': 'production',
        'HOST': '127.0.0.1',
        'PORT': '9090',
        'CORS_ORIGINS': 'https://app.example.com, https://admin.example.com',
        'EXTRA_SYSTEM_VAR': 'ignored',
      });
      final config = AppConfig(env: env);

      expect(config.env.appEnv, 'production');
      expect(config.isProduction, isTrue);
      expect(config.host, '127.0.0.1');
      expect(config.port, 9090);
      expect(config.cors.allowedOrigins, [
        'https://app.example.com',
        'https://admin.example.com',
      ]);
    });
  });

  group('store API modules', () {
    late App app;
    late SarusTestClient client;

    setUp(() {
      app = App(config: AppConfig(env: AppEnv.fromMap({'APP_ENV': 'test'})));
      client = SarusTestClient(app);
      addTearDown(app.stop);
    });

    test('loads JSON fixtures and exposes module routes', () async {
      final root = await client.get('/');
      expect(root.statusCode, HttpStatus.ok);
      expect(root.headers['x-request-id'], hasLength(1));
      expect(root.headers['x-content-type-options'], ['nosniff']);
      expect(await root.readAsJson(), {
        'name': 'Sarus Store API',
        'environment': 'test',
        'modules': [
          'auth',
          'users',
          'catalog',
          'orders',
          'admin',
          'reports',
          'assets',
        ],
      });

      final health = await client.get('/health');
      expect(health.statusCode, HttpStatus.ok);

      final products = await client.get('/catalog?category=stationery');
      expect(await products.readAsJson(), {
        'products': [
          {
            'id': 'prd_001',
            'name': 'Field Notes',
            'description': 'Pocket notebook with a durable kraft cover.',
            'price': 12.5,
            'stock': 40,
            'category': 'stationery',
          },
        ],
      });

      final product = await client.get('/catalog/prd_002');
      final productBody = await product.readAsJson() as Map;
      expect(productBody['product'], containsPair('name', 'Canvas Tote'));
    });

    test('authenticates, scopes users, and protects admin reports', () async {
      final login = await client.post(
        '/auth/login',
        json: {'email': 'sam@example.com'},
      );
      expect(login.statusCode, HttpStatus.ok);
      final loginBody = await login.readAsJson() as Map;
      expect(loginBody['token'], 'demo-user-token');

      final unauthorized = await client.get('/orders');
      expect(unauthorized.statusCode, HttpStatus.unauthorized);

      final userHeaders = {
        HttpHeaders.authorizationHeader: 'Bearer demo-user-token',
      };
      final me = await client.get('/auth/me', headers: userHeaders);
      final meBody = await me.readAsJson() as Map;
      expect(meBody['user'], containsPair('id', 'usr_002'));
      final lowerCaseScheme = await client.get(
        '/auth/me',
        headers: {HttpHeaders.authorizationHeader: 'bearer demo-user-token'},
      );
      expect(lowerCaseScheme.statusCode, HttpStatus.ok);
      final malformed = await client.get(
        '/auth/me',
        headers: {HttpHeaders.authorizationHeader: 'Bearer'},
      );
      expect(malformed.statusCode, HttpStatus.unauthorized);

      final orders = await client.get('/orders', headers: userHeaders);
      final ordersBody = await orders.readAsJson() as Map;
      expect(ordersBody['orders'], hasLength(2));

      final forbidden = await client.get(
        '/admin/summary',
        headers: userHeaders,
      );
      expect(forbidden.statusCode, HttpStatus.forbidden);

      final adminHeaders = {
        HttpHeaders.authorizationHeader: 'Bearer demo-admin-token',
      };
      final summary = await client.get('/admin/summary', headers: adminHeaders);
      expect(summary.statusCode, HttpStatus.ok);
      expect(await summary.readAsJson(), {
        'users': 3,
        'products': 3,
        'orders': 2,
        'lowStockProducts': 1,
      });

      final report = await client.get('/reports/sales', headers: adminHeaders);
      expect(await report.readAsJson(), {'orders': 2, 'revenue': 49});
    });

    test('creates orders and mutates only in-memory stock', () async {
      final response = await client.post(
        '/orders',
        headers: {HttpHeaders.authorizationHeader: 'Bearer demo-user-token'},
        json: {'productId': 'prd_001', 'quantity': 3},
      );
      expect(response.statusCode, HttpStatus.created);
      final body = await response.readAsJson() as Map;
      final order = body['order'] as Map;
      expect(order['total'], 37.5);
      expect(app.database.orders, hasLength(3));
      expect(app.database.products.first['stock'], 37);
    });

    test('uses endpoint methods and returns structured errors', () async {
      final wrongMethod = await client.delete('/catalog/prd_001');
      expect(wrongMethod.statusCode, HttpStatus.methodNotAllowed);

      final missing = await client.get('/catalog/no-such-product');
      expect(missing.statusCode, HttpStatus.notFound);
      expect(await missing.readAsJson(), {'error': 'Product not found.'});

      final badOrder = await client.post(
        '/orders',
        headers: {HttpHeaders.authorizationHeader: 'Bearer demo-user-token'},
        json: {'productId': 'prd_001', 'quantity': 0},
      );
      expect(badOrder.statusCode, HttpStatus.badRequest);
    });

    test('serves the configured app over a real HTTP socket', () async {
      await app.start(host: InternetAddress.loopbackIPv4, port: 0);

      final http = HttpClient()..findProxy = (_) => 'DIRECT';
      addTearDown(http.close);
      final request = await http.getUrl(
        Uri.parse('http://127.0.0.1:${app.boundPort}/catalog/prd_003'),
      );
      final response = await request.close();
      final body = await utf8.decodeStream(response);

      expect(response.statusCode, HttpStatus.ok);
      expect(response.headers.value('x-request-id'), isNotEmpty);
      expect(response.headers.value('x-content-type-options'), 'nosniff');
      expect(jsonDecode(body), {
        'product': {
          'id': 'prd_003',
          'name': 'Desk Lamp',
          'description': 'Compact warm LED lamp with an adjustable neck.',
          'price': 48.75,
          'stock': 7,
          'category': 'home',
        },
      });
    });

    test('restarts on the same port with fresh seed data', () async {
      await app.start(host: '127.0.0.1', port: 0);
      final port = app.boundPort;
      final response = await client.post(
        '/orders',
        headers: {HttpHeaders.authorizationHeader: 'Bearer demo-user-token'},
        json: {'productId': 'prd_001', 'quantity': 3},
      );
      expect(response.statusCode, HttpStatus.created);
      expect(app.database.orders, hasLength(3));

      await app.stop();
      expect(app.isRunning, isFalse);
      expect(app.database.orders, isEmpty);
      await app.start(host: '127.0.0.1', port: port);
      final http = HttpClient()..findProxy = (_) => 'DIRECT';
      addTearDown(() => http.close(force: true));
      final request = await http.getUrl(
        Uri.parse('http://127.0.0.1:$port/orders'),
      );
      request.headers.set(
        HttpHeaders.authorizationHeader,
        'Bearer demo-user-token',
      );
      final orders = await request.close();
      expect(orders.statusCode, HttpStatus.ok);
      final body = jsonDecode(await utf8.decodeStream(orders)) as Map;
      expect(body['orders'], hasLength(2));
      expect(app.database.products.first['stock'], 40);
    });
  });

  for (final signal in [ProcessSignal.sigint, ProcessSignal.sigterm]) {
    test('server entrypoint shuts down on $signal', () async {
      const timeout = Duration(seconds: 15);
      final process = await Process.start(
        Platform.resolvedExecutable,
        ['run', 'bin/server.dart'],
        environment: {'HOST': '127.0.0.1', 'PORT': '0'},
      );
      addTearDown(() => process.kill(ProcessSignal.sigkill));
      final errors = process.stderr.transform(utf8.decoder).join();
      final ready = Completer<int>();
      final logs = <String>[];
      final drained = process.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .forEach((line) {
            logs.add(line);
            final match = RegExp(
              r'Sarus server listening on 127\.0\.0\.1:(\d+)',
            ).firstMatch(line);
            if (match != null && !ready.isCompleted) {
              ready.complete(int.parse(match[1]!));
            }
          });
      final port = await ready.future.timeout(timeout);
      final http = HttpClient()..findProxy = (_) => 'DIRECT';
      addTearDown(() => http.close(force: true));
      final request = await http.getUrl(
        Uri.parse('http://127.0.0.1:$port/health'),
      );
      final response = await request.close();
      expect(response.statusCode, HttpStatus.ok);
      await response.drain<void>();

      expect(process.kill(signal), isTrue);
      final code = await process.exitCode.timeout(timeout);
      await drained.timeout(timeout);
      expect(code, 0, reason: await errors);
      expect(logs, contains(contains('Sarus server stopped.')));
    }, skip: Platform.isWindows);
  }
}
