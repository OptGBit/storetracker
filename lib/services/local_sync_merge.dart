import 'dart:convert';
import 'dart:typed_data';

import '../data/app_database.dart';
import '../models/models.dart';

class ConnectedSyncDevice {
  final String name;
  final String address;
  final DateTime lastSyncedAt;
  final int syncCount;

  const ConnectedSyncDevice({
    required this.name,
    required this.address,
    required this.lastSyncedAt,
    required this.syncCount,
  });
}

class SyncMergeStats {
  final int added;
  final int updated;
  final int photosSynced;
  final int skipped;

  const SyncMergeStats({
    required this.added,
    required this.updated,
    this.photosSynced = 0,
    required this.skipped,
  });

  int get totalChanged => added + updated + photosSynced;

  @override
  String toString() =>
      'added: $added, updated: $updated, photos: $photosSynced, unchanged: $skipped';
}

/// Builds a portable JSON snapshot of categories & products keyed by name/SKU.
Map<String, Object?> buildSyncPayload({
  required List<Category> categories,
  required List<Product> products,
  Map<String, Map<String, String>>? photos,
  DateTime? exportedAt,
}) {
  final categoryNames = <int, String>{
    for (final c in categories)
      if (c.id != null) c.id!: c.name,
  };

  return {
    'version': 2,
    'exportedAt': (exportedAt ?? DateTime.now()).toUtc().toIso8601String(),
    'categories':
        categories.map((c) => c.name.trim()).where((n) => n.isNotEmpty).toList(),
    'products': products.map((p) {
      final map = Map<String, Object?>.from(p.toMap());
      map.remove('id');
      map.remove('category_id');
      map.remove('photo_filename');
      map['category_name'] = p.categoryName ??
          (p.categoryId != null ? categoryNames[p.categoryId] : null);
      return map;
    }).toList(),
    if (photos != null && photos.isNotEmpty) 'photos': photos,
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

  final rawPhotos = payload['photos'] is Map
      ? Map<String, dynamic>.from(payload['photos'] as Map)
      : const <String, dynamic>{};

  Future<String?> saveIncomingPhoto(String sku) async {
    final entry = rawPhotos[sku] ?? rawPhotos[sku.toLowerCase()];
    if (entry is! Map) return null;
    final b64 = entry['b64'];
    if (b64 is! String || b64.isEmpty) return null;
    final rawExt = (entry['ext'] is String ? entry['ext'] as String : '')
        .trim()
        .toLowerCase();
    final ext = RegExp(r'^\.[a-z0-9]{1,5}$').hasMatch(rawExt) ? rawExt : '.jpg';
    try {
      final bytes = Uint8List.fromList(base64Decode(b64));
      if (bytes.isEmpty) return null;
      return await db.saveProductPhotoBytes(bytes, ext: ext);
    } catch (_) {
      return null;
    }
  }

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
  var photosSynced = 0;
  var skipped = plan.skipped;

  final updatedIds = <int>{};

  for (final map in plan.toInsert) {
    String? savedPhoto;
    try {
      final sku = (map['sku'] as String?)?.trim() ?? '';
      savedPhoto = await saveIncomingPhoto(sku);
      final catId = await resolveCategoryId(map['category_name'] as String?);
      final product = Product.fromMap({
        ...map,
        'id': null,
        'category_id': catId,
        'photo_filename': savedPhoto,
      });
      await db.insertProduct(product);
      added++;
      if (savedPhoto != null) photosSynced++;
    } catch (_) {
      if (savedPhoto != null) await db.deletePhotoFile(savedPhoto);
      skipped++;
    }
  }

  for (final entry in plan.toUpdate) {
    String? savedPhoto;
    try {
      final sku = (entry.incoming['sku'] as String?)?.trim() ?? '';
      savedPhoto = await saveIncomingPhoto(sku);
      final catId =
          await resolveCategoryId(entry.incoming['category_name'] as String?);
      final product = Product.fromMap({
        ...entry.incoming,
        'id': entry.localId,
        'category_id': catId,
        'photo_filename': savedPhoto ?? entry.existingPhoto,
      });
      await db.updateProduct(product);
      updated++;
      updatedIds.add(entry.localId);
      if (savedPhoto != null) photosSynced++;
    } catch (_) {
      if (savedPhoto != null) await db.deletePhotoFile(savedPhoto);
      skipped++;
    }
  }

  // Backfill photos for existing products that don't have a photo locally yet.
  if (rawPhotos.isNotEmpty) {
    for (final local in localProducts) {
      if (local.id == null ||
          updatedIds.contains(local.id) ||
          (local.photoFilename != null && local.photoFilename!.isNotEmpty)) {
        continue;
      }
      final savedPhoto = await saveIncomingPhoto(local.sku);
      if (savedPhoto == null) continue;
      try {
        await db.updateProduct(local.copyWith(photoFilename: savedPhoto));
        photosSynced++;
      } catch (_) {
        await db.deletePhotoFile(savedPhoto);
      }
    }
  }

  return SyncMergeStats(
    added: added,
    updated: updated,
    photosSynced: photosSynced,
    skipped: skipped,
  );
}

const int _maxSyncPhotoBytes = 512 * 1024;

/// Builds the full local sync snapshot from [AppDatabase].
Future<Map<String, Object?>> exportDbSyncPayload({
  bool includePhotos = true,
}) async {
  final db = AppDatabase.instance;
  final categories = await db.getCategories();
  final products = await db.getProducts();
  Map<String, Map<String, String>>? photos;
  if (includePhotos) {
    photos = <String, Map<String, String>>{};
    for (final p in products) {
      final fname = p.photoFilename;
      if (fname == null || fname.isEmpty) continue;
      final bytes = await db.readProductPhotoBytes(fname);
      if (bytes == null || bytes.isEmpty || bytes.length > _maxSyncPhotoBytes) {
        continue;
      }
      final dotIdx = fname.lastIndexOf('.');
      final ext = dotIdx >= 0 ? fname.substring(dotIdx).toLowerCase() : '.jpg';
      photos[p.sku.trim()] = {
        'ext': ext,
        'b64': base64Encode(bytes),
      };
    }
  }
  return buildSyncPayload(
    categories: categories,
    products: products,
    photos: photos,
  );
}
