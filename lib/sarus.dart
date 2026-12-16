/// A minimal raw HTTP backend built directly on `dart:io`.
///
/// Build applications by extending [SarusApplication] and starting them with
/// [Sarus.start], register routes on [SarusRouter] returning [Response], group
/// configuration by extending [SarusConfig], load allowlisted env variables
/// with [SarusEnv], or use [SarusServer] directly.
///
/// @docImport 'src/config/cors_config.dart';
/// @docImport 'src/config/sarus_config.dart';
/// @docImport 'src/config/sarus_env.dart';
/// @docImport 'src/core/application.dart';
/// @docImport 'src/core/server.dart';
/// @docImport 'src/http/response.dart';
/// @docImport 'src/http/router.dart';
library;

export 'src/config/cors_config.dart';
export 'src/config/sarus_config.dart';
export 'src/config/sarus_env.dart';
export 'src/core/application.dart';
export 'src/core/server.dart';
export 'src/http/response.dart';
export 'src/http/router.dart';
