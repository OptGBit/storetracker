import 'dart:typed_data';

enum StockStatus { inStock, lowStock, outOfStock }

enum StockMovementType {
  restock('Restock', true),
  sale('Sale', false),
  damaged('Damaged', false),
  transfer('Transfer', false),
  adjustment('Adjustment', true);

  const StockMovementType(this.label, this.isDefaultPositive);
  final String label;
  final bool isDefaultPositive;

  static StockMovementType fromName(String raw) {
    return StockMovementType.values.firstWhere(
      (e) => e.name == raw,
      orElse: () => StockMovementType.adjustment,
    );
  }
}

class Category {
  final int? id;
  final String name;

  const Category({this.id, required this.name});

  factory Category.fromMap(Map<String, Object?> map) => Category(
        id: map['id'] as int?,
        name: map['name'] as String,
      );

  Map<String, Object?> toMap() => {
        if (id != null) 'id': id,
        'name': name,
      };
}

class Product {
  final int? id;
  final String name;
  final String sku;
  final String? barcode;
  final int? categoryId;
  final String? categoryName;
  final String supplier;
  final int quantity;
  final int minStock;
  final double costPrice;
  final double retailPrice;
  final String aisle;
  final String shelf;
  final String bin;
  final DateTime? expirationDate;
  final String notes;
  final String? photoFilename;
  final DateTime createdAt;
  final DateTime updatedAt;

  const Product({
    this.id,
    required this.name,
    required this.sku,
    this.barcode,
    this.categoryId,
    this.categoryName,
    this.supplier = '',
    this.quantity = 0,
    this.minStock = 5,
    this.costPrice = 0.0,
    this.retailPrice = 0.0,
    this.aisle = '',
    this.shelf = '',
    this.bin = '',
    this.expirationDate,
    this.notes = '',
    this.photoFilename,
    required this.createdAt,
    required this.updatedAt,
  });

  StockStatus get stockStatus {
    if (quantity <= 0) return StockStatus.outOfStock;
    if (quantity <= minStock) return StockStatus.lowStock;
    return StockStatus.inStock;
  }

  double get inventoryValue => quantity * costPrice;
  double get retailValue => quantity * retailPrice;
  double get unitProfit => retailPrice - costPrice;

  String get formattedLocation {
    final parts = <String>[
      if (aisle.trim().isNotEmpty) 'Aisle ${aisle.trim()}',
      if (shelf.trim().isNotEmpty) 'Shelf ${shelf.trim()}',
      if (bin.trim().isNotEmpty) 'Bin ${bin.trim()}',
    ];
    return parts.isEmpty ? 'Unassigned' : parts.join(' • ');
  }

  bool isExpired([DateTime? now]) {
    if (expirationDate == null) return false;
    final today = now ?? DateTime.now();
    final cutoff = DateTime(today.year, today.month, today.day);
    return expirationDate!.isBefore(cutoff);
  }

  bool isExpiringSoon({int withinDays = 14, DateTime? now}) {
    if (expirationDate == null) return false;
    final today = now ?? DateTime.now();
    final start = DateTime(today.year, today.month, today.day);
    final limit = DateTime(today.year, today.month, today.day + withinDays);
    return !expirationDate!.isBefore(start) && !expirationDate!.isAfter(limit);
  }

  Product copyWith({
    int? id,
    String? name,
    String? sku,
    String? barcode,
    bool clearBarcode = false,
    int? categoryId,
    bool clearCategory = false,
    String? categoryName,
    String? supplier,
    int? quantity,
    int? minStock,
    double? costPrice,
    double? retailPrice,
    String? aisle,
    String? shelf,
    String? bin,
    DateTime? expirationDate,
    bool clearExpirationDate = false,
    String? notes,
    String? photoFilename,
    bool clearPhoto = false,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return Product(
      id: id ?? this.id,
      name: name ?? this.name,
      sku: sku ?? this.sku,
      barcode: clearBarcode ? null : (barcode ?? this.barcode),
      categoryId: clearCategory ? null : (categoryId ?? this.categoryId),
      categoryName: clearCategory ? null : (categoryName ?? this.categoryName),
      supplier: supplier ?? this.supplier,
      quantity: quantity ?? this.quantity,
      minStock: minStock ?? this.minStock,
      costPrice: costPrice ?? this.costPrice,
      retailPrice: retailPrice ?? this.retailPrice,
      aisle: aisle ?? this.aisle,
      shelf: shelf ?? this.shelf,
      bin: bin ?? this.bin,
      expirationDate:
          clearExpirationDate ? null : (expirationDate ?? this.expirationDate),
      notes: notes ?? this.notes,
      photoFilename: clearPhoto ? null : (photoFilename ?? this.photoFilename),
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  factory Product.fromMap(Map<String, Object?> map) {
    final expRaw = map['expiration_date'] as String?;
    return Product(
      id: map['id'] as int?,
      name: map['name'] as String,
      sku: map['sku'] as String,
      barcode: map['barcode'] as String?,
      categoryId: map['category_id'] as int?,
      categoryName: map['category_name'] as String?,
      supplier: (map['supplier'] as String?) ?? '',
      quantity: (map['quantity'] as int?) ?? 0,
      minStock: (map['min_stock'] as int?) ?? 5,
      costPrice: ((map['cost_price'] as num?) ?? 0).toDouble(),
      retailPrice: ((map['retail_price'] as num?) ?? 0).toDouble(),
      aisle: (map['aisle'] as String?) ?? '',
      shelf: (map['shelf'] as String?) ?? '',
      bin: (map['bin'] as String?) ?? '',
      expirationDate:
          expRaw != null && expRaw.isNotEmpty ? DateTime.tryParse(expRaw) : null,
      notes: (map['notes'] as String?) ?? '',
      photoFilename: map['photo_filename'] as String?,
      createdAt: DateTime.parse(map['created_at'] as String),
      updatedAt: DateTime.parse(map['updated_at'] as String),
    );
  }

  Map<String, Object?> toMap() => {
        if (id != null) 'id': id,
        'name': name.trim(),
        'sku': sku.trim(),
        'barcode': barcode?.trim().isEmpty == true ? null : barcode?.trim(),
        'category_id': categoryId,
        'supplier': supplier.trim(),
        'quantity': quantity,
        'min_stock': minStock,
        'cost_price': costPrice,
        'retail_price': retailPrice,
        'aisle': aisle.trim(),
        'shelf': shelf.trim(),
        'bin': bin.trim(),
        'expiration_date': expirationDate?.toIso8601String().split('T').first,
        'notes': notes.trim(),
        'photo_filename':
            photoFilename?.trim().isEmpty == true ? null : photoFilename?.trim(),
        'created_at': createdAt.toIso8601String(),
        'updated_at': updatedAt.toIso8601String(),
      };
}

class ProductEmbedding {
  final int productId;
  final String modelId;
  final int dimensions;
  final Float32List vector;
  final DateTime updatedAt;

  const ProductEmbedding({
    required this.productId,
    required this.modelId,
    required this.dimensions,
    required this.vector,
    required this.updatedAt,
  });
}

class VisualMatch {
  final Product product;
  final double similarity;

  const VisualMatch({required this.product, required this.similarity});
}

class StockTransaction {
  final int? id;
  final int productId;
  final String? productName;
  final int delta;
  final int resultingQuantity;
  final StockMovementType type;
  final String note;
  final DateTime createdAt;

  const StockTransaction({
    this.id,
    required this.productId,
    this.productName,
    required this.delta,
    required this.resultingQuantity,
    required this.type,
    this.note = '',
    required this.createdAt,
  });

  factory StockTransaction.fromMap(Map<String, Object?> map) => StockTransaction(
        id: map['id'] as int?,
        productId: map['product_id'] as int,
        productName: map['product_name'] as String?,
        delta: map['delta'] as int,
        resultingQuantity: map['resulting_quantity'] as int,
        type: StockMovementType.fromName(map['type'] as String),
        note: (map['note'] as String?) ?? '',
        createdAt: DateTime.parse(map['created_at'] as String),
      );

  Map<String, Object?> toMap() => {
        if (id != null) 'id': id,
        'product_id': productId,
        'delta': delta,
        'resulting_quantity': resultingQuantity,
        'type': type.name,
        'note': note.trim(),
        'created_at': createdAt.toIso8601String(),
      };
}

class ScanHistoryEntry {
  final int? id;
  final int? productId;
  final String? productName;
  final String scanMode; // 'barcode' | 'visual'
  final String rawValue;
  final bool matched;
  final DateTime createdAt;

  const ScanHistoryEntry({
    this.id,
    this.productId,
    this.productName,
    required this.scanMode,
    required this.rawValue,
    required this.matched,
    required this.createdAt,
  });

  factory ScanHistoryEntry.fromMap(Map<String, Object?> map) => ScanHistoryEntry(
        id: map['id'] as int?,
        productId: map['product_id'] as int?,
        productName: map['product_name'] as String?,
        scanMode: map['scan_mode'] as String,
        rawValue: map['raw_value'] as String,
        matched: (map['matched'] as int) == 1,
        createdAt: DateTime.parse(map['created_at'] as String),
      );
}

class DashboardSummary {
  final int totalProducts;
  final int totalUnits;
  final double totalCostValue;
  final double totalRetailValue;
  final int lowStockCount;
  final int outOfStockCount;

  const DashboardSummary({
    required this.totalProducts,
    required this.totalUnits,
    required this.totalCostValue,
    required this.totalRetailValue,
    required this.lowStockCount,
    required this.outOfStockCount,
  });
}
