/// A minimal raw HTTP backend built directly on `dart:io`.
///
/// Build applications by extending [SarusApplication] and starting them with
/// [Sarus.start], or use [SarusServer] directly with a custom [RequestHandler].
///
/// @docImport 'dart:io';
/// @docImport 'src/application.dart';
/// @docImport 'src/server.dart';
library;

export 'src/application.dart';
export 'src/server.dart';
