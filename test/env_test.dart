import 'dart:io';

import 'package:sarus/sarus.dart';
import 'package:test/test.dart';

void main() {
  group('SarusEnv', () {
    const appEnv = EnvString('APP_ENV', defaultValue: 'development');
    const host = EnvString('HOST', defaultValue: '0.0.0.0');
    const port = EnvInt('PORT', defaultValue: 8080);
    const debug = EnvBool('DEBUG', defaultValue: false);
    const origins = EnvList('CORS_ORIGINS', defaultValue: ['*']);
    const apiKey = EnvString('API_KEY', isRequired: true, isSecret: true);
    const optionalKey = EnvString('OPTIONAL_KEY');
    const undeclared = EnvString('SECRET_SYSTEM_VAR');

    test('ignores undeclared system env vars and blocks access', () {
      final env = SarusEnv.fromMap(
        [port, host],
        {
          'PORT': '3000',
          'SECRET_SYSTEM_VAR': 'should-not-leak',
          'PATH': '/usr/bin',
        },
      );

      expect(env.get(port), 3000);
      expect(env.get(host), '0.0.0.0');
      expect(env.has('SECRET_SYSTEM_VAR'), isFalse);
      expect(() => env.get(undeclared), throwsStateError);
      expect(() => env.optional(undeclared), throwsStateError);
      expect(env.toString(), isNot(contains('3000')));
      expect(env.toString(), isNot(contains('should-not-leak')));
    });

    test('loads flavor .env file and gives OS env higher precedence', () async {
      final tempDir = await Directory.systemTemp.createTemp('sarus_env_');
      addTearDown(() async {
        if (tempDir.existsSync()) {
          await tempDir.delete(recursive: true);
        }
      });

      await File('${tempDir.path}/.env.staging').writeAsString('''
# Staging config
HOST=10.0.0.1
PORT=9000 # overridden by OS env below
DEBUG=true
CORS_ORIGINS=https://staging.example.com, https://admin.staging.example.com
export API_KEY="staging-secret"
''');

      final env = SarusEnv.load(
        [appEnv, host, port, debug, origins, apiKey, optionalKey],
        baseDirectory: tempDir.path,
        environment: {'APP_ENV': 'staging', 'PORT': '9090'},
      );

      expect(env.flavor, 'staging');
      expect(env.get(host), '10.0.0.1');
      expect(env.get(port), 9090);
      expect(env.get(debug), isTrue);
      expect(env.get(origins), [
        'https://staging.example.com',
        'https://admin.staging.example.com',
      ]);
      expect(env.get(apiKey), 'staging-secret');
      expect(env.optional(optionalKey), isNull);
    });

    test('works when flavor .env file is missing using defaults/OS env', () {
      final env = SarusEnv.load(
        [appEnv, port],
        flavor: 'production',
        environment: {'PORT': '4000'},
      );

      expect(env.flavor, 'production');
      expect(env.get(port), 4000);
      expect(env.get(appEnv), 'development');
    });

    test('treats empty placeholder env values as unset', () async {
      final tempDir = await Directory.systemTemp.createTemp('sarus_empty_env_');
      addTearDown(() => tempDir.delete(recursive: true));
      await File('${tempDir.path}/.env.prod')
          .writeAsString('API_KEY=from-file\n');

      const optionalPort = EnvInt('OPTIONAL_PORT');
      final fromDotEnv = SarusEnv.load(
        [appEnv, port, optionalPort, apiKey],
        baseDirectory: tempDir.path,
        flavor: 'production',
        environment: {'PORT': '', 'OPTIONAL_PORT': '', 'API_KEY': ''},
      );

      expect(fromDotEnv.get(port), 8080);
      expect(fromDotEnv.optional(optionalPort), isNull);
      expect(fromDotEnv.get(apiKey), 'from-file');

      expect(
        () => SarusEnv.fromMap([apiKey], {'API_KEY': ''}),
        throwsA(
          isA<SarusEnvException>().having(
            (e) => e.toString(),
            'toString',
            contains('Missing required env "API_KEY".'),
          ),
        ),
      );
    });

    test(
      'production mode defaults to production and ignores .env files',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'sarus_prod_env_',
        );
        addTearDown(() => tempDir.delete(recursive: true));
        await File('${tempDir.path}/.env.prod').writeAsString('PORT=9999\n');

        final env = SarusEnv.load(
          [appEnv, port],
          baseDirectory: tempDir.path,
          environment: const {},
          isProduction: true,
        );

        expect(env.flavor, 'production');
        expect(env.get(appEnv), 'production');
        expect(env.get(port), 8080);
      },
    );

    test('aggregates missing/invalid errors and redacts secret values', () {
      const secretPort = EnvInt('SECRET_PORT', isSecret: true);

      expect(
        () => SarusEnv.fromMap(
          [port, debug, apiKey, secretPort],
          {
            'PORT': 'not-an-int',
            'DEBUG': 'maybe',
            'SECRET_PORT': 'super-secret-value',
          },
        ),
        throwsA(
          isA<SarusEnvException>().having(
            (e) => e.toString(),
            'toString',
            allOf(
              contains('Invalid integer for env "PORT": "not-an-int".'),
              contains('Invalid boolean for env "DEBUG": "maybe".'),
              contains('Missing required env "API_KEY".'),
              contains('Invalid integer for secret env "SECRET_PORT".'),
              isNot(contains('super-secret-value')),
            ),
          ),
        ),
      );
    });
  });

  group('parseDotEnv', () {
    test('parses quotes, escapes, exports, and comments', () {
      final parsed = parseDotEnv(r'''
# Comment line
PLAIN=hello world # trailing comment
DOUBLE="line1\nline2\t\"quoted\"\\end"
SINGLE='literal $value # kept'
export EXPORTED=yes
''');

      expect(parsed, {
        'PLAIN': 'hello world',
        'DOUBLE': 'line1\nline2\t"quoted"\\end',
        'SINGLE': r'literal $value # kept',
        'EXPORTED': 'yes',
      });
    });
  });
}
