import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

/// Small JSON-backed in-memory store for the example application.
///
/// Seed data is read from `example/lib/data/*.json` on startup. Changes made by
/// POST and PATCH routes live only until the process exits.
class MockDatabase {
  MockDatabase.empty();

  List<Map<String, Object?>> users = [];
  List<Map<String, Object?>> products = [];
  List<Map<String, Object?>> orders = [];
  StreamController<Map<String, Object?>>? _orderChanges;

  /// Notifications when an order is created in the current lifecycle.
  Stream<Map<String, Object?>> get orderChanges => _orderChanges!.stream;

  /// Loads JSON fixtures into mutable in-memory collections.
  Future<void> loadSeedData() async {
    users = await _readCollection('users');
    products = await _readCollection('products');
    orders = await _readCollection('orders');
    _orderChanges = StreamController<Map<String, Object?>>.broadcast();
  }

  /// Stores an order and notifies the connected live order feeds.
  void addOrder(Map<String, Object?> order) {
    orders.add(order);
    _orderChanges!.add(order);
  }

  /// Releases the in-memory records when the application is disposed.
  Future<void> clear() async {
    await _orderChanges?.close();
    _orderChanges = null;
    users.clear();
    products.clear();
    orders.clear();
  }

  Future<List<Map<String, Object?>>> _readCollection(String name) async {
    final uri = await Isolate.resolvePackageUri(
      Uri.parse('package:example/data/$name.json'),
    );
    if (uri == null) {
      throw StateError('Could not resolve example/lib/data/$name.json.');
    }
    final decoded = jsonDecode(await File.fromUri(uri).readAsString());
    if (decoded is! List) {
      throw FormatException('Seed data "$name" must be a JSON array.');
    }
    return decoded.map((item) {
      if (item is! Map) {
        throw FormatException('Seed data "$name" must contain JSON objects.');
      }
      return Map<String, Object?>.from(item);
    }).toList();
  }

  /// Finds an item by its string `id` field.
  Map<String, Object?>? findById(
    List<Map<String, Object?>> collection,
    String id,
  ) {
    for (final item in collection) {
      if (item['id'] == id) return item;
    }
    return null;
  }
}
