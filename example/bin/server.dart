import 'dart:async';
import 'dart:io';

import 'package:example/main.dart';
import 'package:sarus/sarus.dart';

Future<void> main() async {
  final rawPort = Platform.environment['PORT'];
  final port = rawPort == null ? 8080 : int.parse(rawPort);

  final server = SarusServer(port: port, handler: handleRequest);
  await server.start();

  stdout.writeln('Listening on http://localhost:${server.port}');

  final shutdownCompleter = Completer<void>();

  void onSignal(ProcessSignal _) {
    if (!shutdownCompleter.isCompleted) {
      shutdownCompleter.complete();
    }
  }

  final sigintSub = ProcessSignal.sigint.watch().listen(onSignal);
  StreamSubscription<ProcessSignal>? sigtermSub;
  if (!Platform.isWindows) {
    sigtermSub = ProcessSignal.sigterm.watch().listen(onSignal);
  }

  await shutdownCompleter.future;

  await sigintSub.cancel();
  await sigtermSub?.cancel();
  await server.stop();
}
