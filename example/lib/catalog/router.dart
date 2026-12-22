import 'package:sarus/sarus.dart';

import '../data/mock_database.dart';
import 'controller.dart';

/// Public product catalog routes under `/catalog`.
class CatalogRouter extends SarusRouter {
  const new({required this.database}) : super(prefix: '/catalog');

  /// Demo database.
  final MockDatabase database;

  @override
  List<SarusController> get controllers => [CatalogController(database)];
}
