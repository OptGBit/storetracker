import 'dart:convert';
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:shared_preferences/shared_preferences.dart';

import '../models/models.dart';
import 'app_database.dart' show sanitizePhotoFilename;

class AppDatabase {
  AppDatabase._();
  static final AppDatabase instance = AppDatabase._();

  static const String dbFileName = 'storetracker_web.json';
  static const String _storageKey = 'storetracker_web_db_v1';
  static const String _photoPrefix = 'storetracker_web_photo_';
  static const int _maxWebPhotoDimension = 640;
  static const int _webJpegQuality = 78;

  bool _loaded = false;
  Future<void>? _loading;
  int _photoSeq = 0;

  int _nextCategoryId = 1;
  int _nextProductId = 1;
  int _nextTxId = 1;
  int _nextScanId = 1;

  final List<Category> _categories = [];
  final List<Product> _products = [];
  final Map<int, ProductEmbedding> _embeddings = {};
  final List<StockTransaction> _transactions = [];
  final List<ScanHistoryEntry> _scans = [];
  final Map<String, Uint8List> _photoCache = {};

  /// Resets in-memory state so unit tests can re-initialize against fresh mock prefs.
  void resetForTest() {
    _loaded = false;
    _loading = null;
    _photoSeq = 0;
    _clearMemory();
    _photoCache.clear();
  }

  Future<void> _ensureLoaded() async {
    if (_loaded) return;
    if (_loading != null) return _loading!;
    _loading = _loadFromPrefs();
    try {
      await _loading!;
      _loaded = true;
    } finally {
      _loading = null;
    }
  }

  Future<void> _loadFromPrefs() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_storageKey);
    if (raw == null || raw.isEmpty) {
      _seedDefaultCategories();
      await _persist();
      return;
    }

    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      _applyParsedSnapshot(_parseSnapshot(decoded));
    } catch (_) {
      _clearMemory();
      _seedDefaultCategories();
      await _persist();
    }
  }

  void _clearMemory() {
    _nextCategoryId = 1;
    _nextProductId = 1;
    _nextTxId = 1;
    _nextScanId = 1;
    _categories.clear();
    _products.clear();
    _embeddings.clear();
    _transactions.clear();
    _scans.clear();
  }

  void _seedDefaultCategories() {
    const defaults = [
      'General',
      'Food & Beverage',
      'Canned Goods',
      'Hygiene',
      'School Supplies',
      'Electronics',
      'Hardware',
      'Supplies',
    ];
    for (final name in defaults) {
      _categories.add(Category(id: _nextCategoryId++, name: name));
    }
  }

  _ParsedWebSnapshot _parseSnapshot(Map<String, dynamic> decoded) {
    final catsRaw = decoded['categories'];
    final prodsRaw = decoded['products'];
    if (catsRaw is! List || prodsRaw is! List) {
      throw const FormatException(
        'Backup JSON is missing required categories or products lists',
      );
    }

    final categories = <Category>[];
    var maxCatId = 0;
    for (final item in catsRaw) {
      final cat = Category.fromMap(Map<String, Object?>.from(item as Map));
      categories.add(cat);
      if ((cat.id ?? 0) > maxCatId) maxCatId = cat.id!;
    }

    final products = <Product>[];
    var maxProdId = 0;
    for (final item in prodsRaw) {
      final prod = Product.fromMap(Map<String, Object?>.from(item as Map));
      products.add(prod);
      if ((prod.id ?? 0) > maxProdId) maxProdId = prod.id!;
    }

    final embeddings = <int, ProductEmbedding>{};
    final embsRaw = (decoded['embeddings'] as List<dynamic>?) ?? const [];
    for (final item in embsRaw) {
      final map = Map<String, Object?>.from(item as Map);
      final rawBytes = base64Decode(map['vector_b64'] as String);
      if (rawBytes.length % 4 != 0) {
        throw const FormatException('Corrupt embedding vector length');
      }
      final aligned = Uint8List.fromList(rawBytes);
      final emb = ProductEmbedding(
        productId: map['product_id'] as int,
        modelId: map['model_id'] as String,
        dimensions: map['dimensions'] as int,
        vector: aligned.buffer.asFloat32List(),
        updatedAt: DateTime.parse(map['updated_at'] as String),
      );
      embeddings[emb.productId] = emb;
    }

    final transactions = <StockTransaction>[];
    var maxTxId = 0;
    final txsRaw =
        (decoded['stock_transactions'] as List<dynamic>?) ?? const [];
    for (final item in txsRaw) {
      final tx =
          StockTransaction.fromMap(Map<String, Object?>.from(item as Map));
      transactions.add(tx);
      if ((tx.id ?? 0) > maxTxId) maxTxId = tx.id!;
    }

    final scans = <ScanHistoryEntry>[];
    var maxScanId = 0;
    final scansRaw = (decoded['scan_history'] as List<dynamic>?) ?? const [];
    for (final item in scansRaw) {
      final scan =
          ScanHistoryEntry.fromMap(Map<String, Object?>.from(item as Map));
      scans.add(scan);
      if ((scan.id ?? 0) > maxScanId) maxScanId = scan.id!;
    }

    int clampNext(Object? rawVal, int maxId) {
      final parsed = rawVal is int ? rawVal : 1;
      return parsed > maxId ? parsed : maxId + 1;
    }

    return _ParsedWebSnapshot(
      nextCategoryId: clampNext(decoded['nextCategoryId'], maxCatId),
      nextProductId: clampNext(decoded['nextProductId'], maxProdId),
      nextTxId: clampNext(decoded['nextTxId'], maxTxId),
      nextScanId: clampNext(decoded['nextScanId'], maxScanId),
      categories: categories,
      products: products,
      embeddings: embeddings,
      transactions: transactions,
      scans: scans,
    );
  }

  void _applyParsedSnapshot(_ParsedWebSnapshot parsed) {
    _clearMemory();
    _nextCategoryId = parsed.nextCategoryId;
    _nextProductId = parsed.nextProductId;
    _nextTxId = parsed.nextTxId;
    _nextScanId = parsed.nextScanId;
    _categories.addAll(parsed.categories);
    _products.addAll(parsed.products);
    _embeddings.addAll(parsed.embeddings);
    _transactions.addAll(parsed.transactions);
    _scans.addAll(parsed.scans);
  }

  Map<String, Object?> _buildSnapshotMap() {
    return {
      'version': 1,
      'nextCategoryId': _nextCategoryId,
      'nextProductId': _nextProductId,
      'nextTxId': _nextTxId,
      'nextScanId': _nextScanId,
      'categories': _categories.map((c) => c.toMap()).toList(),
      'products': _products.map((p) => p.toMap()).toList(),
      'embeddings': _embeddings.values.map((e) {
        final bytes = e.vector.buffer.asUint8List(
          e.vector.offsetInBytes,
          e.vector.lengthInBytes,
        );
        return {
          'product_id': e.productId,
          'model_id': e.modelId,
          'dimensions': e.dimensions,
          'vector_b64': base64Encode(bytes),
          'updated_at': e.updatedAt.toIso8601String(),
        };
      }).toList(),
      'stock_transactions': _transactions.map((t) => t.toMap()).toList(),
      'scan_history': _scans.map((s) {
        return {
          if (s.id != null) 'id': s.id,
          'product_id': s.productId,
          'scan_mode': s.scanMode,
          'raw_value': s.rawValue,
          'matched': s.matched ? 1 : 0,
          'created_at': s.createdAt.toIso8601String(),
        };
      }).toList(),
    };
  }

  Future<void> _persist() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final ok =
          await prefs.setString(_storageKey, jsonEncode(_buildSnapshotMap()));
      if (!ok) {
        throw StateError('Failed to write inventory data to browser storage.');
      }
    } catch (e) {
      throw StateError(
        'Browser storage is full or unavailable. Export a backup or remove unused photos ($e).',
      );
    }
  }

  /// Runs a mutation against in-memory state and persists it, rolling back memory on any failure.
  Future<T> _mutateAndPersist<T>(T Function() mutate) async {
    final backup = _parseSnapshot(_buildSnapshotMap());
    try {
      final result = mutate();
      await _persist();
      return result;
    } catch (_) {
      _applyParsedSnapshot(backup);
      rethrow;
    }
  }

  /// Compresses large photos to keep Web localStorage (~5 MB quota) healthy.
  Uint8List _compressPhotoForWeb(Uint8List rawBytes) {
    try {
      final decoded = img.decodeImage(rawBytes);
      if (decoded == null) return rawBytes;
      var processed = img.bakeOrientation(decoded);
      if (processed.width > _maxWebPhotoDimension ||
          processed.height > _maxWebPhotoDimension) {
        if (processed.width >= processed.height) {
          processed = img.copyResize(processed, width: _maxWebPhotoDimension);
        } else {
          processed = img.copyResize(processed, height: _maxWebPhotoDimension);
        }
      }
      final encoded = Uint8List.fromList(
        img.encodeJpg(processed, quality: _webJpegQuality),
      );
      return encoded.length < rawBytes.length ? encoded : rawBytes;
    } catch (_) {
      return rawBytes;
    }
  }

  String? _categoryNameById(int? categoryId) {
    if (categoryId == null) return null;
    for (final c in _categories) {
      if (c.id == categoryId) return c.name;
    }
    return null;
  }

  String? _productNameById(int? productId) {
    if (productId == null) return null;
    for (final p in _products) {
      if (p.id == productId) return p.name;
    }
    return null;
  }

  Product _hydrateProduct(Product p) {
    return p.copyWith(categoryName: _categoryNameById(p.categoryId));
  }

  // ---------------------------------------------------------------------------
  // Web Snapshot Helpers (used by backup_web.dart)
  // ---------------------------------------------------------------------------

  Future<Map<String, Object?>> exportWebSnapshot() async {
    await _ensureLoaded();
    return _buildSnapshotMap();
  }

  Future<Map<String, Uint8List>> exportWebPhotos() async {
    await _ensureLoaded();
    final prefs = await SharedPreferences.getInstance();
    final photos = <String, Uint8List>{};
    for (final key in prefs.getKeys()) {
      if (!key.startsWith(_photoPrefix)) continue;
      final filename = key.substring(_photoPrefix.length);
      final safe = sanitizePhotoFilename(filename);
      if (safe == null) continue;
      final b64 = prefs.getString(key);
      if (b64 != null && b64.isNotEmpty) {
        try {
          photos[safe] = base64Decode(b64);
        } catch (_) {
          // Skip corrupted photo entry.
        }
      }
    }
    return photos;
  }

  Future<void> restoreWebSnapshot(
    Map<String, dynamic> snapshot,
    Map<String, Uint8List> photos,
  ) async {
    await _ensureLoaded();
    // Validate & parse entire snapshot BEFORE mutating live memory or storage.
    final parsed = _parseSnapshot(snapshot);
    final previousSnapshot = _parseSnapshot(_buildSnapshotMap());
    final previousPhotos = await exportWebPhotos();

    final prefs = await SharedPreferences.getInstance();
    final sanitizedPhotos = <String, Uint8List>{};
    for (final entry in photos.entries) {
      final safe = sanitizePhotoFilename(entry.key);
      if (safe != null) {
        sanitizedPhotos[safe] = _compressPhotoForWeb(entry.value);
      }
    }

    try {
      // Remove existing stored photos before writing restored ones.
      for (final key in prefs.getKeys().toList()) {
        if (key.startsWith(_photoPrefix)) {
          await prefs.remove(key);
        }
      }
      _photoCache.clear();

      for (final entry in sanitizedPhotos.entries) {
        final ok = await prefs.setString(
          '$_photoPrefix${entry.key}',
          base64Encode(entry.value),
        );
        if (!ok) {
          throw StateError('Browser storage quota exceeded while restoring photos.');
        }
        _photoCache[entry.key] = entry.value;
      }

      _applyParsedSnapshot(parsed);
      await _persist();
    } catch (e) {
      // Roll back both memory and SharedPreferences to previous state.
      _applyParsedSnapshot(previousSnapshot);
      _photoCache.clear();
      try {
        for (final key in prefs.getKeys().toList()) {
          if (key.startsWith(_photoPrefix)) {
            await prefs.remove(key);
          }
        }
        for (final entry in previousPhotos.entries) {
          await prefs.setString(
            '$_photoPrefix${entry.key}',
            base64Encode(entry.value),
          );
          _photoCache[entry.key] = entry.value;
        }
        await prefs.setString(_storageKey, jsonEncode(_buildSnapshotMap()));
      } catch (_) {
        // Best-effort rollback.
      }
      if (e is FormatException) rethrow;
      throw StateError(
        'Could not restore backup into browser storage (quota exceeded or invalid data). Previous data was kept.',
      );
    }
  }

  // ---------------------------------------------------------------------------
  // Photo Bytes API
  // ---------------------------------------------------------------------------

  Future<String> saveProductPhotoBytes(
    Uint8List bytes, {
    String ext = '.jpg',
  }) async {
    await _ensureLoaded();
    final compressed = _compressPhotoForWeb(bytes);
    final cleanExt = ext.trim().isEmpty
        ? '.jpg'
        : (ext.startsWith('.') ? ext.toLowerCase() : '.${ext.toLowerCase()}');
    final filename =
        'prod_${DateTime.now().microsecondsSinceEpoch}_${_photoSeq++}$cleanExt';

    try {
      final prefs = await SharedPreferences.getInstance();
      final ok = await prefs.setString(
        '$_photoPrefix$filename',
        base64Encode(compressed),
      );
      if (!ok) {
        throw StateError('Storage write returned false');
      }
    } catch (_) {
      throw StateError(
        'Browser storage is full — could not save product photo. Try removing unused photos or exporting a backup.',
      );
    }
    _photoCache[filename] = compressed;
    return filename;
  }

  Future<Uint8List?> readProductPhotoBytes(String? filename) async {
    final safeName = sanitizePhotoFilename(filename);
    if (safeName == null) return null;
    if (_photoCache.containsKey(safeName)) return _photoCache[safeName];
    final prefs = await SharedPreferences.getInstance();
    final b64 = prefs.getString('$_photoPrefix$safeName');
    if (b64 == null || b64.isEmpty) return null;
    try {
      final bytes = base64Decode(b64);
      _photoCache[safeName] = bytes;
      return bytes;
    } catch (_) {
      return null;
    }
  }

  Future<void> deletePhotoFile(String? filename) async {
    final safeName = sanitizePhotoFilename(filename);
    if (safeName == null) return;
    _photoCache.remove(safeName);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('$_photoPrefix$safeName');
    } catch (_) {
      // Best-effort cleanup.
    }
  }

  // ---------------------------------------------------------------------------
  // Categories & Suppliers
  // ---------------------------------------------------------------------------

  Future<List<Category>> getCategories() async {
    await _ensureLoaded();
    final list = List<Category>.from(_categories);
    list.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return list;
  }

  Future<Category> getOrCreateCategory(String name) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError.value(name, 'name', 'Category name cannot be empty');
    }
    await _ensureLoaded();
    final lower = trimmed.toLowerCase();
    for (final c in _categories) {
      if (c.name.toLowerCase() == lower) return c;
    }
    return _mutateAndPersist(() {
      final created = Category(id: _nextCategoryId++, name: trimmed);
      _categories.add(created);
      return created;
    });
  }

  Future<void> renameCategory(int id, String newName) async {
    final trimmed = newName.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError.value(
        newName,
        'newName',
        'Category name cannot be empty',
      );
    }
    await _ensureLoaded();
    final idx = _categories.indexWhere((c) => c.id == id);
    if (idx < 0) return;
    final lower = trimmed.toLowerCase();
    if (_categories.any((c) => c.id != id && c.name.toLowerCase() == lower)) {
      throw StateError('UNIQUE constraint failed: categories.name');
    }
    await _mutateAndPersist(() {
      _categories[idx] = Category(id: id, name: trimmed);
    });
  }

  Future<void> deleteCategory(int id) async {
    await _ensureLoaded();
    await _mutateAndPersist(() {
      _categories.removeWhere((c) => c.id == id);
      for (var i = 0; i < _products.length; i++) {
        if (_products[i].categoryId == id) {
          _products[i] = _products[i].copyWith(clearCategory: true);
        }
      }
    });
  }

  Future<List<String>> getSuppliers() async {
    await _ensureLoaded();
    final set = <String>{};
    for (final p in _products) {
      final s = p.supplier.trim();
      if (s.isNotEmpty) set.add(s);
    }
    final list = set.toList();
    list.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return list;
  }

  // ---------------------------------------------------------------------------
  // Products CRUD & Search
  // ---------------------------------------------------------------------------

  Future<int> insertProduct(Product product) async {
    await _ensureLoaded();
    final sku = product.sku.trim();
    final barcode =
        product.barcode?.trim().isEmpty == true ? null : product.barcode?.trim();

    if (_products.any((p) => p.sku == sku)) {
      throw StateError('UNIQUE constraint failed: products.sku');
    }
    if (barcode != null && _products.any((p) => p.barcode == barcode)) {
      throw StateError('UNIQUE constraint failed: products.barcode');
    }

    return _mutateAndPersist(() {
      final id = _nextProductId++;
      final normalizedPhoto = product.photoFilename?.trim().isEmpty == true
          ? null
          : product.photoFilename?.trim();
      final stored = product.copyWith(
        id: id,
        name: product.name.trim(),
        sku: sku,
        barcode: barcode,
        clearBarcode: barcode == null,
        supplier: product.supplier.trim(),
        aisle: product.aisle.trim(),
        shelf: product.shelf.trim(),
        bin: product.bin.trim(),
        notes: product.notes.trim(),
        photoFilename: normalizedPhoto,
        clearPhoto: normalizedPhoto == null,
      );
      _products.add(stored);

      if (stored.quantity > 0) {
        _transactions.add(
          StockTransaction(
            id: _nextTxId++,
            productId: id,
            delta: stored.quantity,
            resultingQuantity: stored.quantity,
            type: StockMovementType.restock,
            note: 'Initial stock',
            createdAt: stored.createdAt,
          ),
        );
      }
      return id;
    });
  }

  Future<void> updateProduct(Product product) async {
    if (product.id == null) {
      throw ArgumentError('Cannot update a product without an id');
    }
    await _ensureLoaded();
    final idx = _products.indexWhere((p) => p.id == product.id);
    if (idx < 0) return;

    final existing = _products[idx];
    final sku = product.sku.trim();
    final barcode =
        product.barcode?.trim().isEmpty == true ? null : product.barcode?.trim();

    if (_products.any((p) => p.id != product.id && p.sku == sku)) {
      throw StateError('UNIQUE constraint failed: products.sku');
    }
    if (barcode != null &&
        _products.any((p) => p.id != product.id && p.barcode == barcode)) {
      throw StateError('UNIQUE constraint failed: products.barcode');
    }

    final oldPhotoToDelete = await _mutateAndPersist<String?>(() {
      final now = DateTime.now();
      final nextPhoto = product.photoFilename?.trim().isEmpty == true
          ? null
          : product.photoFilename?.trim();
      final updated = product.copyWith(
        name: product.name.trim(),
        sku: sku,
        barcode: barcode,
        clearBarcode: barcode == null,
        supplier: product.supplier.trim(),
        aisle: product.aisle.trim(),
        shelf: product.shelf.trim(),
        bin: product.bin.trim(),
        notes: product.notes.trim(),
        photoFilename: nextPhoto,
        clearPhoto: nextPhoto == null,
        updatedAt: now,
      );
      _products[idx] = updated;

      if (updated.quantity != existing.quantity) {
        _transactions.add(
          StockTransaction(
            id: _nextTxId++,
            productId: product.id!,
            delta: updated.quantity - existing.quantity,
            resultingQuantity: updated.quantity,
            type: StockMovementType.adjustment,
            note: 'Edited product quantity',
            createdAt: now,
          ),
        );
      }

      if (nextPhoto == null ||
          (existing.photoFilename != null &&
              existing.photoFilename != nextPhoto)) {
        _embeddings.remove(product.id);
      }

      if (existing.photoFilename != null &&
          existing.photoFilename != nextPhoto) {
        return existing.photoFilename;
      }
      return null;
    });

    if (oldPhotoToDelete != null) {
      await deletePhotoFile(oldPhotoToDelete);
    }
  }

  Future<void> deleteProduct(int productId) async {
    await _ensureLoaded();
    final oldPhotoToDelete = await _mutateAndPersist<String?>(() {
      final idx = _products.indexWhere((p) => p.id == productId);
      final existing = idx >= 0 ? _products.removeAt(idx) : null;
      _embeddings.remove(productId);
      _transactions.removeWhere((t) => t.productId == productId);
      for (var i = 0; i < _scans.length; i++) {
        if (_scans[i].productId == productId) {
          final s = _scans[i];
          _scans[i] = ScanHistoryEntry(
            id: s.id,
            productId: null,
            productName: null,
            scanMode: s.scanMode,
            rawValue: s.rawValue,
            matched: s.matched,
            createdAt: s.createdAt,
          );
        }
      }
      return existing?.photoFilename;
    });

    if (oldPhotoToDelete != null) {
      await deletePhotoFile(oldPhotoToDelete);
    }
  }

  Future<Product?> getProductById(int id) async {
    await _ensureLoaded();
    for (final p in _products) {
      if (p.id == id) return _hydrateProduct(p);
    }
    return null;
  }

  Future<Product?> getProductByBarcode(String barcode) async {
    await _ensureLoaded();
    final target = barcode.trim();
    for (final p in _products) {
      if (p.barcode == target) return _hydrateProduct(p);
    }
    return null;
  }

  Future<List<Product>> getProducts({
    String query = '',
    int? categoryId,
    String? supplier,
    String stockFilter = 'all',
  }) async {
    await _ensureLoaded();
    final q = query.trim().toLowerCase();
    final now = DateTime.now();
    final expiringCutoff = DateTime(now.year, now.month, now.day + 14)
        .toIso8601String()
        .split('T')
        .first;

    final filtered = _products.where((p) {
      if (q.isNotEmpty) {
        final matchesName = p.name.toLowerCase().contains(q);
        final matchesSku = p.sku.toLowerCase().contains(q);
        final matchesBarcode = (p.barcode ?? '').toLowerCase().contains(q);
        if (!matchesName && !matchesSku && !matchesBarcode) return false;
      }
      if (categoryId != null && p.categoryId != categoryId) return false;
      if (supplier != null && supplier.isNotEmpty && p.supplier != supplier) {
        return false;
      }
      switch (stockFilter) {
        case 'low':
          return p.quantity > 0 && p.quantity <= p.minStock;
        case 'out':
          return p.quantity <= 0;
        case 'expiring':
          if (p.expirationDate == null) return false;
          final expStr = p.expirationDate!.toIso8601String().split('T').first;
          return expStr.compareTo(expiringCutoff) <= 0;
        default:
          return true;
      }
    }).map(_hydrateProduct).toList();

    filtered.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return filtered;
  }

  // ---------------------------------------------------------------------------
  // Stock Adjustments & Transaction History
  // ---------------------------------------------------------------------------

  Future<Product> adjustStock({
    required int productId,
    required int delta,
    required StockMovementType type,
    String note = '',
  }) async {
    await _ensureLoaded();
    final idx = _products.indexWhere((p) => p.id == productId);
    if (idx < 0) {
      throw StateError('Product $productId not found');
    }

    return _mutateAndPersist(() {
      final current = _products[idx];
      final nextQty = (current.quantity + delta).clamp(0, 1000000000);
      final actualDelta = nextQty - current.quantity;
      final now = DateTime.now();

      final updated = current.copyWith(quantity: nextQty, updatedAt: now);
      _products[idx] = updated;

      if (actualDelta != 0) {
        _transactions.add(
          StockTransaction(
            id: _nextTxId++,
            productId: productId,
            delta: actualDelta,
            resultingQuantity: nextQty,
            type: type,
            note: note.trim(),
            createdAt: now,
          ),
        );
      }
      return _hydrateProduct(updated);
    });
  }

  Future<List<StockTransaction>> getTransactions({
    int? productId,
    int limit = 25,
  }) async {
    await _ensureLoaded();
    if (limit <= 0) return const [];
    final list = _transactions
        .where((t) => productId == null || t.productId == productId)
        .map((t) => StockTransaction(
              id: t.id,
              productId: t.productId,
              productName: _productNameById(t.productId),
              delta: t.delta,
              resultingQuantity: t.resultingQuantity,
              type: t.type,
              note: t.note,
              createdAt: t.createdAt,
            ))
        .toList();
    list.sort((a, b) {
      final cmp = b.createdAt.compareTo(a.createdAt);
      if (cmp != 0) return cmp;
      return (b.id ?? 0).compareTo(a.id ?? 0);
    });
    return list.take(limit).toList();
  }

  // ---------------------------------------------------------------------------
  // Visual Embeddings & Scan History
  // ---------------------------------------------------------------------------

  Future<void> upsertEmbedding({
    required int productId,
    required String modelId,
    required Float32List vector,
  }) async {
    await _ensureLoaded();
    await _mutateAndPersist(() {
      _embeddings[productId] = ProductEmbedding(
        productId: productId,
        modelId: modelId,
        dimensions: vector.length,
        vector: Float32List.fromList(vector),
        updatedAt: DateTime.now(),
      );
    });
  }

  Future<List<ProductEmbedding>> getEmbeddingsForModel(String modelId) async {
    await _ensureLoaded();
    return _embeddings.values.where((e) => e.modelId == modelId).toList();
  }

  Future<void> logScan({
    int? productId,
    required String scanMode,
    required String rawValue,
    required bool matched,
  }) async {
    await _ensureLoaded();
    await _mutateAndPersist(() {
      _scans.add(
        ScanHistoryEntry(
          id: _nextScanId++,
          productId: productId,
          scanMode: scanMode,
          rawValue: rawValue,
          matched: matched,
          createdAt: DateTime.now(),
        ),
      );
    });
  }

  Future<List<ScanHistoryEntry>> getRecentScans({int limit = 15}) async {
    await _ensureLoaded();
    if (limit <= 0) return const [];
    final list = _scans
        .map((s) => ScanHistoryEntry(
              id: s.id,
              productId: s.productId,
              productName: _productNameById(s.productId),
              scanMode: s.scanMode,
              rawValue: s.rawValue,
              matched: s.matched,
              createdAt: s.createdAt,
            ))
        .toList();
    list.sort((a, b) {
      final cmp = b.createdAt.compareTo(a.createdAt);
      if (cmp != 0) return cmp;
      return (b.id ?? 0).compareTo(a.id ?? 0);
    });
    return list.take(limit).toList();
  }

  // ---------------------------------------------------------------------------
  // Dashboard Aggregates
  // ---------------------------------------------------------------------------

  Future<DashboardSummary> getDashboardSummary() async {
    await _ensureLoaded();
    var totalUnits = 0;
    var totalCostValue = 0.0;
    var totalRetailValue = 0.0;
    var lowStockCount = 0;
    var outOfStockCount = 0;

    for (final p in _products) {
      totalUnits += p.quantity;
      totalCostValue += p.quantity * p.costPrice;
      totalRetailValue += p.quantity * p.retailPrice;
      if (p.quantity <= 0) {
        outOfStockCount++;
      } else if (p.quantity <= p.minStock) {
        lowStockCount++;
      }
    }

    return DashboardSummary(
      totalProducts: _products.length,
      totalUnits: totalUnits,
      totalCostValue: totalCostValue,
      totalRetailValue: totalRetailValue,
      lowStockCount: lowStockCount,
      outOfStockCount: outOfStockCount,
    );
  }
}

class _ParsedWebSnapshot {
  final int nextCategoryId;
  final int nextProductId;
  final int nextTxId;
  final int nextScanId;
  final List<Category> categories;
  final List<Product> products;
  final Map<int, ProductEmbedding> embeddings;
  final List<StockTransaction> transactions;
  final List<ScanHistoryEntry> scans;

  const _ParsedWebSnapshot({
    required this.nextCategoryId,
    required this.nextProductId,
    required this.nextTxId,
    required this.nextScanId,
    required this.categories,
    required this.products,
    required this.embeddings,
    required this.transactions,
    required this.scans,
  });
}
