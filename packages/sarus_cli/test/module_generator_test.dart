import 'dart:io';

import 'package:sarus_cli/sarus_cli.dart';
import 'package:test/test.dart';

void main() {
  group('ModuleCommand', () {
    late StringBuffer stdoutBuffer;
    late StringBuffer stderrBuffer;
    late SarusCommandRunner runner;

    setUp(() {
      stdoutBuffer = StringBuffer();
      stderrBuffer = StringBuffer();
      runner = SarusCommandRunner(
        stdoutSink: stdoutBuffer,
        stderrSink: stderrBuffer,
      );
    });

    test('validates missing and invalid module names', () async {
      expect(await runner.run(['module']), 64);
      expect(
        stderrBuffer.toString(),
        contains('Missing required module name.'),
      );

      stderrBuffer.clear();
      expect(await runner.run(['module', 'Users-Api']), 64);
      expect(stderrBuffer.toString(), contains('Invalid module name'));
    });

    test(
      'scaffolds default module with router.dart and controller.dart',
      () async {
        final tempDir = await Directory.systemTemp.createTemp('sarus_mod_');
        addTearDown(() => tempDir.delete(recursive: true));

        final code = await runner.run(['module', 'users', '-d', tempDir.path]);
        expect(code, 0);
        expect(stderrBuffer.toString(), isEmpty);
        expect(
          stdoutBuffer.toString(),
          allOf(
            contains('Created module "users" in lib/users.'),
            contains('UsersRouter()'),
          ),
        );

        final routerFile = File('${tempDir.path}/lib/users/router.dart');
        final controllerFile = File(
          '${tempDir.path}/lib/users/controller.dart',
        );
        expect(routerFile.existsSync(), isTrue);
        expect(controllerFile.existsSync(), isTrue);
        expect(
          File('${tempDir.path}/lib/users/endpoint.dart').existsSync(),
          isFalse,
        );
        expect(
          File('${tempDir.path}/lib/users/middleware.dart').existsSync(),
          isFalse,
        );

        expect(
          routerFile.readAsStringSync(),
          allOf(
            contains('class UsersRouter extends SarusRouter'),
            contains("super(prefix: '/users')"),
            contains('const [UsersController()]'),
          ),
        );
        expect(
          controllerFile.readAsStringSync(),
          allOf(
            contains('class UsersController extends SarusController'),
            contains("router.get('/', _index);"),
          ),
        );

        // Refuses to overwrite existing non-empty module folder.
        stderrBuffer.clear();
        expect(await runner.run(['module', 'users', '-d', tempDir.path]), 64);
        expect(stderrBuffer.toString(), contains('already exists'));
      },
    );

    test('escapes custom prefixes in generated Dart source', () {
      final files = buildModuleTemplate(name: 'users', prefix: r"/items/$id's");
      expect(
        files['router.dart'],
        contains(r"super(prefix: '/items/\$id\'s')"),
      );
    });

    test('wires middleware when no endpoint is generated', () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'sarus_mod_middleware_',
      );
      addTearDown(() => tempDir.delete(recursive: true));
      final code = await runner.run([
        'module',
        'users',
        '-d',
        tempDir.path,
        '--middleware',
      ]);
      expect(code, 0);
      final controller = File('${tempDir.path}/lib/users/controller.dart');
      expect(
        controller.readAsStringSync(),
        allOf(
          contains("import 'middleware.dart';"),
          contains('const [UsersMiddleware()]'),
        ),
      );
      expect(
        File('${tempDir.path}/lib/users/endpoint.dart').existsSync(),
        isFalse,
      );
    });

    test(
      'supports custom prefix, --endpoint, and --middleware flags',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'sarus_mod_full_',
        );
        addTearDown(() => tempDir.delete(recursive: true));

        final code = await runner.run([
          'module',
          'user_profile',
          '-d',
          tempDir.path,
          '--prefix',
          '',
          '--endpoint',
          '--middleware',
        ]);
        expect(code, 0);

        final router = File('${tempDir.path}/lib/user_profile/router.dart');
        final controller = File(
          '${tempDir.path}/lib/user_profile/controller.dart',
        );
        final endpoint = File('${tempDir.path}/lib/user_profile/endpoint.dart');
        final middleware = File(
          '${tempDir.path}/lib/user_profile/middleware.dart',
        );

        expect(router.existsSync(), isTrue);
        expect(controller.existsSync(), isTrue);
        expect(endpoint.existsSync(), isTrue);
        expect(middleware.existsSync(), isTrue);

        expect(
          router.readAsStringSync(),
          allOf(
            contains('class UserProfileRouter extends SarusRouter'),
            isNot(contains('super(prefix:')),
          ),
        );
        expect(
          controller.readAsStringSync(),
          contains('const [UserProfileEndpoint()]'),
        );
        expect(
          endpoint.readAsStringSync(),
          allOf(
            contains('class UserProfileEndpoint extends SarusEndpoint'),
            contains('const [UserProfileMiddleware()]'),
          ),
        );
        expect(
          middleware.readAsStringSync(),
          contains('class UserProfileMiddleware extends MiddlewareObject'),
        );
      },
    );
  });
}
