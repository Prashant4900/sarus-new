import 'dart:io';

import 'package:sarus/sarus.dart';

import '../data/mock_database.dart';
import 'controller.dart';

/// File and upload routes under `/assets`.
class AssetsRouter extends SarusRouter {
  const new({
    required this.database,
    required this.publicDirectory,
    required this.uploadStorage,
  }) : super(prefix: '/assets');

  final MockDatabase database;
  final Directory publicDirectory;
  final UploadStorage uploadStorage;

  @override
  List<SarusController> get controllers => [
    AssetsController(
      database: database,
      publicDirectory: publicDirectory,
      uploadStorage: uploadStorage,
    ),
  ];
}
