import 'package:sarus/sarus.dart';

import '../core/mock_database.dart';
import 'controller.dart';

/// Public product catalog routes under `/catalog`.
class CatalogRouter extends SarusRouter {
  CatalogRouter({required this.database});

  /// Demo database.
  final MockDatabase database;

  @override
  String get prefix => '/catalog';

  @override
  List<SarusController> get controllers => [CatalogController(database)];
}
