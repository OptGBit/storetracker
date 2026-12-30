import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import '../models/models.dart';
import 'app_database.dart' show sanitizePhotoFilename;

class AppDatabase {
  AppDatabase._();
  static final AppDatabase instance = AppDatabase._();

  static const String dbFileName = 'storetracker.db';
  static const int _dbVersion = 1;

  Database? _db;
  Future<Database>? _opening;
  int _photoSeq = 0;

  Future<Database> get database async {
    if (_db != null && _db!.isOpen) return _db!;
    if (_opening != null) return _opening!;
    _opening = _openDatabase();
    try {
      _db = await _opening!;
      return _db!;
    } finally {
      _opening = null;
    }
  }

  Future<Database> _openDatabase() async {
    final dbPath = await getDatabaseFilePath();
    return openDatabase(
      dbPath,
      version: _dbVersion,
      onConfigure: (db) async {
        await db.execute('PRAGMA foreign_keys = ON');
      },
      onCreate: _onCreate,
    );
  }

  Future<String> getDatabaseFilePath() async {
    final dir = await getApplicationDocumentsDirectory();
    return p.join(dir.path, dbFileName);
  }

  Future<Directory> getImagesDirectory() async {
    final dir = await getApplicationDocumentsDirectory();
    final imagesDir = Directory(p.join(dir.path, 'product_images'));
    if (!await imagesDir.exists()) {
      await imagesDir.create(recursive: true);
    }
    return imagesDir;
  }

  Future<File?> resolvePhotoFile(String? filename) async {
    final safeName = sanitizePhotoFilename(filename);
    if (safeName == null) return null;
    final imagesDir = await getImagesDirectory();
    final file = File(p.join(imagesDir.path, safeName));
    return await file.exists() ? file : null;
  }

  /// Saves raw photo bytes into local app storage and returns its relative filename.
  Future<String> saveProductPhotoBytes(
    Uint8List bytes, {
    String ext = '.jpg',
  }) async {
    final imagesDir = await getImagesDirectory();
    final cleanExt = ext.trim().isEmpty
        ? '.jpg'
        : (ext.startsWith('.') ? ext.toLowerCase() : '.${ext.toLowerCase()}');
    final filename =
        'prod_${DateTime.now().microsecondsSinceEpoch}_${_photoSeq++}$cleanExt';
    final dest = File(p.join(imagesDir.path, filename));
    await dest.writeAsBytes(bytes, flush: true);
    return filename;
  }

  /// Reads raw bytes for a locally saved product photo, or null if missing.
  Future<Uint8List?> readProductPhotoBytes(String? filename) async {
    final file = await resolvePhotoFile(filename);
    if (file == null) return null;
    try {
      return await file.readAsBytes();
    } catch (_) {
      return null;
    }
  }

  /// Best-effort deletion of a saved product photo file.
  Future<void> deletePhotoFile(String? filename) async {
    final file = await resolvePhotoFile(filename);
    if (file == null) return;
    try {
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {
      // Best-effort cleanup.
    }
  }

  /// Copies a temporary camera/picker image into local app storage and returns its relative filename.
  Future<String> saveProductPhoto(File sourceFile) async {
    final ext = p.extension(sourceFile.path).isEmpty
        ? '.jpg'
        : p.extension(sourceFile.path).toLowerCase();
    final bytes = await sourceFile.readAsBytes();
    return saveProductPhotoBytes(bytes, ext: ext);
  }

  Future<void> closeForRestore() async {
    if (_opening != null) {
      try {
        _db = await _opening;
      } catch (_) {
        // Ignore open error while closing for restore.
      } finally {
        _opening = null;
      }
    }
    if (_db != null && _db!.isOpen) {
      await _db!.close();
    }
    _db = null;
  }

  Future<void> _onCreate(Database db, int version) async {
    await db.execute('''
      CREATE TABLE categories (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL UNIQUE
      )
    ''');

    await db.execute('''
      CREATE TABLE products (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        sku TEXT NOT NULL UNIQUE,
        barcode TEXT UNIQUE,
        category_id INTEGER REFERENCES categories(id) ON DELETE SET NULL,
        supplier TEXT NOT NULL DEFAULT '',
        quantity INTEGER NOT NULL DEFAULT 0,
        min_stock INTEGER NOT NULL DEFAULT 5,
        cost_price REAL NOT NULL DEFAULT 0.0,
        retail_price REAL NOT NULL DEFAULT 0.0,
        aisle TEXT NOT NULL DEFAULT '',
        shelf TEXT NOT NULL DEFAULT '',
        bin TEXT NOT NULL DEFAULT '',
        expiration_date TEXT,
        notes TEXT NOT NULL DEFAULT '',
        photo_filename TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE product_embeddings (
        product_id INTEGER PRIMARY KEY REFERENCES products(id) ON DELETE CASCADE,
        model_id TEXT NOT NULL,
        dimensions INTEGER NOT NULL,
        vector BLOB NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE stock_transactions (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        product_id INTEGER NOT NULL REFERENCES products(id) ON DELETE CASCADE,
        delta INTEGER NOT NULL,
        resulting_quantity INTEGER NOT NULL,
        type TEXT NOT NULL,
        note TEXT NOT NULL DEFAULT '',
        created_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE scan_history (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        product_id INTEGER REFERENCES products(id) ON DELETE SET NULL,
        scan_mode TEXT NOT NULL,
        raw_value TEXT NOT NULL,
        matched INTEGER NOT NULL DEFAULT 0,
        created_at TEXT NOT NULL
      )
    ''');

    await db.execute('CREATE INDEX idx_products_barcode ON products(barcode)');
    await db.execute('CREATE INDEX idx_products_sku ON products(sku)');
    await db.execute('CREATE INDEX idx_products_name ON products(name)');
    await db.execute('CREATE INDEX idx_products_category ON products(category_id)');
    await db.execute(
      'CREATE INDEX idx_stock_tx_product ON stock_transactions(product_id, created_at DESC)',
    );
    await db.execute(
      'CREATE INDEX idx_scan_history_created ON scan_history(created_at DESC)',
    );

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
      await db.insert('categories', {'name': name},
          conflictAlgorithm: ConflictAlgorithm.ignore);
    }
  }

  // ---------------------------------------------------------------------------
  // Categories
  // ---------------------------------------------------------------------------

  Future<List<Category>> getCategories() async {
    final db = await database;
    final rows = await db.query('categories', orderBy: 'name COLLATE NOCASE ASC');
    return rows.map(Category.fromMap).toList();
  }

  Future<Category> getOrCreateCategory(String name) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError.value(name, 'name', 'Category name cannot be empty');
    }
    final db = await database;
    final existing = await db.query(
      'categories',
      where: 'LOWER(name) = LOWER(?)',
      whereArgs: [trimmed],
      limit: 1,
    );
    if (existing.isNotEmpty) return Category.fromMap(existing.first);
    final id = await db.insert('categories', {'name': trimmed});
    return Category(id: id, name: trimmed);
  }

  Future<void> renameCategory(int id, String newName) async {
    final trimmed = newName.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError.value(newName, 'newName', 'Category name cannot be empty');
    }
    final db = await database;
    final duplicate = await db.query(
      'categories',
      where: 'LOWER(name) = LOWER(?) AND id != ?',
      whereArgs: [trimmed, id],
      limit: 1,
    );
    if (duplicate.isNotEmpty) {
      throw StateError('UNIQUE constraint failed: categories.name');
    }
    await db.update(
      'categories',
      {'name': trimmed},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> deleteCategory(int id) async {
    final db = await database;
    await db.delete('categories', where: 'id = ?', whereArgs: [id]);
  }

  Future<List<String>> getSuppliers() async {
    final db = await database;
    final rows = await db.rawQuery('''
      SELECT DISTINCT supplier FROM products
      WHERE supplier IS NOT NULL AND TRIM(supplier) != ''
      ORDER BY supplier COLLATE NOCASE ASC
    ''');
    return rows.map((r) => r['supplier'] as String).toList();
  }

  // ---------------------------------------------------------------------------
  // Products CRUD & Search
  // ---------------------------------------------------------------------------

  static const String _productSelect = '''
    SELECT p.*, c.name AS category_name
    FROM products p
    LEFT JOIN categories c ON c.id = p.category_id
  ''';

  Future<int> insertProduct(Product product) async {
    final db = await database;
    return db.transaction((txn) async {
      final id = await txn.insert('products', product.toMap());
      if (product.quantity > 0) {
        await txn.insert(
          'stock_transactions',
          StockTransaction(
            productId: id,
            delta: product.quantity,
            resultingQuantity: product.quantity,
            type: StockMovementType.restock,
            note: 'Initial stock',
            createdAt: product.createdAt,
          ).toMap(),
        );
      }
      return id;
    });
  }

  Future<void> updateProduct(Product product) async {
    if (product.id == null) {
      throw ArgumentError('Cannot update a product without an id');
    }
    final db = await database;
    final now = DateTime.now();
    final updated = product.copyWith(updatedAt: now);

    final oldPhotoToDelete = await db.transaction<String?>((txn) async {
      final rows = await txn.query(
        'products',
        columns: ['quantity', 'photo_filename'],
        where: 'id = ?',
        whereArgs: [product.id],
        limit: 1,
      );
      final existingQty =
          rows.isNotEmpty ? (rows.first['quantity'] as int? ?? 0) : null;
      final existingPhoto =
          rows.isNotEmpty ? rows.first['photo_filename'] as String? : null;

      await txn.update(
        'products',
        updated.toMap(),
        where: 'id = ?',
        whereArgs: [product.id],
      );

      if (existingQty != null && updated.quantity != existingQty) {
        await txn.insert(
          'stock_transactions',
          StockTransaction(
            productId: product.id!,
            delta: updated.quantity - existingQty,
            resultingQuantity: updated.quantity,
            type: StockMovementType.adjustment,
            note: 'Edited product quantity',
            createdAt: now,
          ).toMap(),
        );
      }

      final nextPhoto = updated.photoFilename?.trim().isEmpty == true
          ? null
          : updated.photoFilename;
      if (nextPhoto == null ||
          (existingPhoto != null && existingPhoto != nextPhoto)) {
        await txn.delete(
          'product_embeddings',
          where: 'product_id = ?',
          whereArgs: [product.id],
        );
      }

      if (existingPhoto != null && existingPhoto != nextPhoto) {
        return existingPhoto;
      }
      return null;
    });

    if (oldPhotoToDelete != null) {
      await deletePhotoFile(oldPhotoToDelete);
    }
  }

  Future<void> deleteProduct(int productId) async {
    final db = await database;
    final existing = await getProductById(productId);
    await db.delete('products', where: 'id = ?', whereArgs: [productId]);
    if (existing?.photoFilename != null) {
      await deletePhotoFile(existing!.photoFilename);
    }
  }

  Future<Product?> getProductById(int id) async {
    final db = await database;
    final rows = await db.rawQuery('$_productSelect WHERE p.id = ? LIMIT 1', [id]);
    return rows.isEmpty ? null : Product.fromMap(rows.first);
  }

  Future<Product?> getProductByBarcode(String barcode) async {
    final db = await database;
    final rows = await db.rawQuery(
      '$_productSelect WHERE p.barcode = ? LIMIT 1',
      [barcode.trim()],
    );
    return rows.isEmpty ? null : Product.fromMap(rows.first);
  }

  Future<List<Product>> getProducts({
    String query = '',
    int? categoryId,
    String? supplier,
    String stockFilter = 'all',
  }) async {
    final db = await database;
    final whereClauses = <String>[];
    final args = <Object?>[];

    final q = query.trim();
    if (q.isNotEmpty) {
      final escaped = q
          .replaceAll(r'\', r'\\')
          .replaceAll('%', r'\%')
          .replaceAll('_', r'\_');
      whereClauses.add(
        "(p.name LIKE ? ESCAPE '\\' OR p.sku LIKE ? ESCAPE '\\' OR p.barcode LIKE ? ESCAPE '\\')",
      );
      final pattern = '%$escaped%';
      args.addAll([pattern, pattern, pattern]);
    }
    if (categoryId != null) {
      whereClauses.add('p.category_id = ?');
      args.add(categoryId);
    }
    if (supplier != null && supplier.isNotEmpty) {
      whereClauses.add('p.supplier = ?');
      args.add(supplier);
    }
    switch (stockFilter) {
      case 'low':
        whereClauses.add('p.quantity > 0 AND p.quantity <= p.min_stock');
      case 'out':
        whereClauses.add('p.quantity <= 0');
      case 'expiring':
        final now = DateTime.now();
        final cutoff = DateTime(now.year, now.month, now.day + 14)
            .toIso8601String()
            .split('T')
            .first;
        whereClauses.add('p.expiration_date IS NOT NULL AND p.expiration_date <= ?');
        args.add(cutoff);
    }

    final whereSql =
        whereClauses.isEmpty ? '' : 'WHERE ${whereClauses.join(' AND ')}';
    final rows = await db.rawQuery(
      '$_productSelect $whereSql ORDER BY p.updated_at DESC',
      args,
    );
    return rows.map(Product.fromMap).toList();
  }

  // ---------------------------------------------------------------------------
  // Atomic Stock Adjustments & Transaction History
  // ---------------------------------------------------------------------------

  Future<Product> adjustStock({
    required int productId,
    required int delta,
    required StockMovementType type,
    String note = '',
  }) async {
    final db = await database;
    return db.transaction((txn) async {
      final rows = await txn.rawQuery(
        '$_productSelect WHERE p.id = ? LIMIT 1',
        [productId],
      );
      if (rows.isEmpty) {
        throw StateError('Product $productId not found');
      }
      final current = Product.fromMap(rows.first);
      final nextQty = (current.quantity + delta).clamp(0, 1000000000);
      final actualDelta = nextQty - current.quantity;
      final now = DateTime.now();

      await txn.update(
        'products',
        {
          'quantity': nextQty,
          'updated_at': now.toIso8601String(),
        },
        where: 'id = ?',
        whereArgs: [productId],
      );

      if (actualDelta != 0) {
        await txn.insert(
          'stock_transactions',
          StockTransaction(
            productId: productId,
            delta: actualDelta,
            resultingQuantity: nextQty,
            type: type,
            note: note,
            createdAt: now,
          ).toMap(),
        );
      }

      return current.copyWith(quantity: nextQty, updatedAt: now);
    });
  }

  Future<List<StockTransaction>> getTransactions({
    int? productId,
    int limit = 25,
  }) async {
    final db = await database;
    final whereSql = productId != null ? 'WHERE t.product_id = ?' : '';
    final args = <Object?>[if (productId != null) productId, limit];
    final rows = await db.rawQuery('''
      SELECT t.*, p.name AS product_name
      FROM stock_transactions t
      JOIN products p ON p.id = t.product_id
      $whereSql
      ORDER BY t.created_at DESC
      LIMIT ?
    ''', args);
    return rows.map(StockTransaction.fromMap).toList();
  }

  // ---------------------------------------------------------------------------
  // Visual Embeddings & Scan History
  // ---------------------------------------------------------------------------

  Future<void> upsertEmbedding({
    required int productId,
    required String modelId,
    required Float32List vector,
  }) async {
    final db = await database;
    final bytes = vector.buffer.asUint8List(
      vector.offsetInBytes,
      vector.lengthInBytes,
    );
    await db.insert(
      'product_embeddings',
      {
        'product_id': productId,
        'model_id': modelId,
        'dimensions': vector.length,
        'vector': bytes,
        'updated_at': DateTime.now().toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List<ProductEmbedding>> getEmbeddingsForModel(String modelId) async {
    final db = await database;
    final rows = await db.query(
      'product_embeddings',
      where: 'model_id = ?',
      whereArgs: [modelId],
    );
    return rows.map((row) {
      final rawBytes = row['vector'] as Uint8List;
      final aligned = Uint8List.fromList(rawBytes);
      return ProductEmbedding(
        productId: row['product_id'] as int,
        modelId: row['model_id'] as String,
        dimensions: row['dimensions'] as int,
        vector: aligned.buffer.asFloat32List(),
        updatedAt: DateTime.parse(row['updated_at'] as String),
      );
    }).toList();
  }

  Future<void> logScan({
    int? productId,
    required String scanMode,
    required String rawValue,
    required bool matched,
  }) async {
    final db = await database;
    await db.insert('scan_history', {
      'product_id': productId,
      'scan_mode': scanMode,
      'raw_value': rawValue,
      'matched': matched ? 1 : 0,
      'created_at': DateTime.now().toIso8601String(),
    });
  }

  Future<List<ScanHistoryEntry>> getRecentScans({int limit = 15}) async {
    final db = await database;
    final rows = await db.rawQuery('''
      SELECT s.*, p.name AS product_name
      FROM scan_history s
      LEFT JOIN products p ON p.id = s.product_id
      ORDER BY s.created_at DESC
      LIMIT ?
    ''', [limit]);
    return rows.map(ScanHistoryEntry.fromMap).toList();
  }

  // ---------------------------------------------------------------------------
  // Dashboard Aggregates
  // ---------------------------------------------------------------------------

  Future<DashboardSummary> getDashboardSummary() async {
    final db = await database;
    final rows = await db.rawQuery('''
      SELECT
        COUNT(*) AS total_products,
        COALESCE(SUM(quantity), 0) AS total_units,
        COALESCE(SUM(quantity * cost_price), 0.0) AS total_cost_value,
        COALESCE(SUM(quantity * retail_price), 0.0) AS total_retail_value,
        COALESCE(SUM(CASE WHEN quantity > 0 AND quantity <= min_stock THEN 1 ELSE 0 END), 0) AS low_stock_count,
        COALESCE(SUM(CASE WHEN quantity <= 0 THEN 1 ELSE 0 END), 0) AS out_of_stock_count
      FROM products
    ''');
    final row = rows.first;
    return DashboardSummary(
      totalProducts: (row['total_products'] as int?) ?? 0,
      totalUnits: (row['total_units'] as int?) ?? 0,
      totalCostValue: ((row['total_cost_value'] as num?) ?? 0).toDouble(),
      totalRetailValue: ((row['total_retail_value'] as num?) ?? 0).toDouble(),
      lowStockCount: (row['low_stock_count'] as int?) ?? 0,
      outOfStockCount: (row['out_of_stock_count'] as int?) ?? 0,
    );
  }
}
