import '../data/app_database.dart';
import '../models/models.dart';

class SyncMergeStats {
  final int added;
  final int updated;
  final int skipped;

  const SyncMergeStats({
    required this.added,
    required this.updated,
    required this.skipped,
  });

  int get totalChanged => added + updated;

  @override
  String toString() =>
      'added: $added, updated: $updated, unchanged: $skipped';
}

/// Builds a portable JSON snapshot of categories & products keyed by name/SKU.
Map<String, Object?> buildSyncPayload({
  required List<Category> categories,
  required List<Product> products,
  DateTime? exportedAt,
}) {
  final categoryNames = <int, String>{
    for (final c in categories)
      if (c.id != null) c.id!: c.name,
  };

  return {
    'version': 1,
    'exportedAt': (exportedAt ?? DateTime.now()).toUtc().toIso8601String(),
    'categories': categories.map((c) => c.name.trim()).where((n) => n.isNotEmpty).toList(),
    'products': products.map((p) {
      final map = Map<String, Object?>.from(p.toMap());
      map.remove('id');
      map.remove('category_id');
      map.remove('photo_filename');
      map['category_name'] = p.categoryName ??
          (p.categoryId != null ? categoryNames[p.categoryId] : null);
      return map;
    }).toList(),
  };
}

/// Pure merge planner comparing remote payload maps against local products by SKU.
/// Returns incoming products that should be inserted or updated (Last-Write-Wins by `updated_at`).
({
  List<String> categoryNames,
  List<Map<String, Object?>> toInsert,
  List<({int localId, Map<String, Object?> incoming, String? existingPhoto})> toUpdate,
  int skipped,
}) planSyncMerge({
  required Map<String, dynamic> payload,
  required List<Product> localProducts,
}) {
  final rawCategories = payload['categories'];
  final rawProducts = payload['products'];
  if (rawProducts is! List) {
    throw const FormatException('Sync payload is missing products list.');
  }

  final categoryNames = <String>[
    if (rawCategories is List)
      for (final c in rawCategories)
        if (c is String && c.trim().isNotEmpty) c.trim(),
  ];

  final localBySku = <String, Product>{
    for (final p in localProducts) p.sku.trim().toLowerCase(): p,
  };

  final toInsert = <Map<String, Object?>>[];
  final toUpdate = <({
    int localId,
    Map<String, Object?> incoming,
    String? existingPhoto,
  })>[];
  var skipped = 0;

  for (final item in rawProducts) {
    if (item is! Map) {
      skipped++;
      continue;
    }
    final map = Map<String, Object?>.from(item);
    final sku = (map['sku'] as String?)?.trim() ?? '';
    final name = (map['name'] as String?)?.trim() ?? '';
    final updatedRaw = map['updated_at'] as String?;
    final incomingUpdated =
        updatedRaw != null ? DateTime.tryParse(updatedRaw) : null;
    if (sku.isEmpty || name.isEmpty || incomingUpdated == null) {
      skipped++;
      continue;
    }

    final existing = localBySku[sku.toLowerCase()];
    if (existing == null) {
      toInsert.add(map);
    } else if (existing.id != null &&
        incomingUpdated.toUtc().isAfter(existing.updatedAt.toUtc())) {
      toUpdate.add((
        localId: existing.id!,
        incoming: map,
        existingPhoto: existing.photoFilename,
      ));
    } else {
      skipped++;
    }
  }

  return (
    categoryNames: categoryNames,
    toInsert: toInsert,
    toUpdate: toUpdate,
    skipped: skipped,
  );
}

/// Applies an incoming sync payload into [AppDatabase] using Last-Write-Wins merge.
Future<SyncMergeStats> mergeSyncPayloadIntoDb(
  Map<String, dynamic> payload,
) async {
  final db = AppDatabase.instance;
  final localProducts = await db.getProducts();
  final plan = planSyncMerge(payload: payload, localProducts: localProducts);

  final categoryIds = <String, int>{};
  Future<int?> resolveCategoryId(String? name) async {
    final trimmed = name?.trim() ?? '';
    if (trimmed.isEmpty) return null;
    final key = trimmed.toLowerCase();
    if (categoryIds.containsKey(key)) return categoryIds[key];
    final cat = await db.getOrCreateCategory(trimmed);
    if (cat.id != null) categoryIds[key] = cat.id!;
    return cat.id;
  }

  for (final catName in plan.categoryNames) {
    await resolveCategoryId(catName);
  }

  var added = 0;
  var updated = 0;
  var skipped = plan.skipped;

  for (final map in plan.toInsert) {
    try {
      final catId = await resolveCategoryId(map['category_name'] as String?);
      final product = Product.fromMap({
        ...map,
        'id': null,
        'category_id': catId,
        'photo_filename': null,
      });
      await db.insertProduct(product);
      added++;
    } catch (_) {
      skipped++;
    }
  }

  for (final entry in plan.toUpdate) {
    try {
      final catId =
          await resolveCategoryId(entry.incoming['category_name'] as String?);
      final product = Product.fromMap({
        ...entry.incoming,
        'id': entry.localId,
        'category_id': catId,
        'photo_filename': entry.existingPhoto,
      });
      await db.updateProduct(product);
      updated++;
    } catch (_) {
      skipped++;
    }
  }

  return SyncMergeStats(added: added, updated: updated, skipped: skipped);
}

/// Builds the full local sync snapshot from [AppDatabase].
Future<Map<String, Object?>> exportDbSyncPayload() async {
  final db = AppDatabase.instance;
  final categories = await db.getCategories();
  final products = await db.getProducts();
  return buildSyncPayload(categories: categories, products: products);
}
