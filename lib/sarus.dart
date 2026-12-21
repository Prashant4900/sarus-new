/// A lightweight HTTP backend with Relic-backed request and response APIs.
///
/// Build applications by extending [SarusApplication] and starting them with
/// [Sarus.start], compose features with [SarusRouter], [SarusController],
/// [SarusEndpoint], and [SarusMiddleware], manage config with [SarusConfig] and
/// [SarusEnv], log activity with [SarusLogger] and [LoggingMiddleware], or use
/// [SarusServer] directly.
///
/// @docImport 'src/config/config.dart';
/// @docImport 'src/core/core.dart';
/// @docImport 'src/http/http.dart';
/// @docImport 'src/logging/logging.dart';
/// @docImport 'src/realtime/realtime.dart';
/// @docImport 'src/routing/routing.dart';
/// @docImport 'src/static/static.dart';
/// @docImport 'src/testing/testing.dart';
library;

export 'src/config/config.dart';
export 'src/core/core.dart';
export 'src/http/http.dart';
export 'src/logging/logging.dart';
export 'src/realtime/realtime.dart';
export 'src/routing/routing.dart';
export 'src/static/static.dart';
export 'src/testing/testing.dart';
