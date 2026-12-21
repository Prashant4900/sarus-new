import 'dart:io';

import 'package:sarus/sarus.dart';

import '../core/mock_database.dart';
import 'controller.dart';

/// File and upload routes under `/assets`.
class AssetsRouter extends SarusRouter {
  AssetsRouter({
    required this.database,
    required this.publicDirectory,
    required this.uploadStorage,
  });

  final MockDatabase database;
  final Directory publicDirectory;
  final UploadStorage uploadStorage;

  @override
  String get prefix => '/assets';

  @override
  List<SarusController> get controllers => [
    AssetsController(
      database: database,
      publicDirectory: publicDirectory,
      uploadStorage: uploadStorage,
    ),
  ];
}
