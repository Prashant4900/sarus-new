import 'dart:async';
import 'dart:io';

import 'package:sarus/sarus.dart';

Future<void> main() async {
  final rawPort = Platform.environment['PORT'];
  final port = rawPort == null ? 8080 : int.parse(rawPort);

  final server = SarusServer(port: port);
  await server.start();

  stdout.writeln('Saruss server listening on http://localhost:${server.port}');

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
  stdout.writeln('Sarus server stopped.');
}
