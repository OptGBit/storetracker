import 'package:flutter/foundation.dart';

import '../models/models.dart';

class ScannedCartItem {
  final String key;
  final int? productId;
  final String name;
  final String sku;
  final double unitPrice;
  final int quantity;

  const ScannedCartItem({
    required this.key,
    this.productId,
    required this.name,
    required this.sku,
    required this.unitPrice,
    required this.quantity,
  });

  double get lineTotal => unitPrice * quantity;

  ScannedCartItem copyWith({
    String? name,
    double? unitPrice,
    int? quantity,
  }) {
    return ScannedCartItem(
      key: key,
      productId: productId,
      name: name ?? this.name,
      sku: sku,
      unitPrice: unitPrice ?? this.unitPrice,
      quantity: quantity ?? this.quantity,
    );
  }
}

/// Shared in-memory session connecting the barcode scanner to the calculator.
class ScanCartService extends ChangeNotifier {
  ScanCartService._();
  static final ScanCartService instance = ScanCartService._();

  final List<ScannedCartItem> _items = [];

  List<ScannedCartItem> get items => List.unmodifiable(_items);

  int get totalItemCount =>
      _items.fold<int>(0, (sum, item) => sum + item.quantity);

  double get total =>
      _items.fold<double>(0.0, (sum, item) => sum + item.lineTotal);

  static String _keyFor(Product product) =>
      product.id != null ? 'id:${product.id}' : 'sku:${product.sku.trim()}';

  /// Adds a scanned product (or increments its quantity if already scanned).
  ScannedCartItem addProduct(Product product) {
    final key = _keyFor(product);
    final idx = _items.indexWhere((i) => i.key == key);
    final ScannedCartItem updated;
    if (idx >= 0) {
      final existing = _items[idx];
      updated = existing.copyWith(
        name: product.name,
        unitPrice: product.retailPrice,
        quantity: existing.quantity + 1,
      );
      _items[idx] = updated;
    } else {
      updated = ScannedCartItem(
        key: key,
        productId: product.id,
        name: product.name,
        sku: product.sku,
        unitPrice: product.retailPrice,
        quantity: 1,
      );
      _items.add(updated);
    }
    notifyListeners();
    return updated;
  }

  void incrementItem(String key) {
    final idx = _items.indexWhere((i) => i.key == key);
    if (idx < 0) return;
    _items[idx] = _items[idx].copyWith(quantity: _items[idx].quantity + 1);
    notifyListeners();
  }

  void decrementItem(String key) {
    final idx = _items.indexWhere((i) => i.key == key);
    if (idx < 0) return;
    final nextQty = _items[idx].quantity - 1;
    if (nextQty <= 0) {
      _items.removeAt(idx);
    } else {
      _items[idx] = _items[idx].copyWith(quantity: nextQty);
    }
    notifyListeners();
  }

  ScannedCartItem? removeItem(String key) {
    final idx = _items.indexWhere((i) => i.key == key);
    if (idx < 0) return null;
    final removed = _items.removeAt(idx);
    notifyListeners();
    return removed;
  }

  void restoreItem(ScannedCartItem item) {
    final idx = _items.indexWhere((i) => i.key == item.key);
    if (idx >= 0) {
      _items[idx] = _items[idx].copyWith(
        quantity: _items[idx].quantity + item.quantity,
      );
    } else {
      _items.add(item);
    }
    notifyListeners();
  }

  void clearAll() {
    if (_items.isEmpty) return;
    _items.clear();
    notifyListeners();
  }
}
