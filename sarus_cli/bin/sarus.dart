import 'dart:io';

import 'package:sarus_cli/sarus_cli.dart';

Future<void> main(List<String> arguments) async {
  exitCode = await SarusCommandRunner().run(arguments);
}
