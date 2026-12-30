import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:storetracker/data/app_database.dart';
import 'package:storetracker/data/app_database_web.dart' as web_db;
import 'package:storetracker/models/models.dart';
import 'package:storetracker/screens/calculator_screen.dart';
import 'package:storetracker/services/app_settings_service.dart';
import 'package:storetracker/services/scan_cart_service.dart';
import 'package:storetracker/services/backup_export_service.dart';
import 'package:storetracker/services/backup_web.dart' as web_backup;
import 'package:storetracker/services/local_sync_merge.dart';
import 'package:storetracker/services/visual_matcher_service.dart';
import 'package:storetracker/utils/friendly_error.dart';

void main() {
  group('VisualMatcherService math', () {
    test('l2Normalize produces unit vector and cosineSimilarity works', () {
      final a = l2Normalize([3.0, 4.0]);
      final b = l2Normalize([6.0, 8.0]);
      final ortho = l2Normalize([-4.0, 3.0]);

      expect(a[0], closeTo(0.6, 1e-6));
      expect(a[1], closeTo(0.8, 1e-6));
      expect(cosineSimilarity(a, b), closeTo(1.0, 1e-6));
      expect(cosineSimilarity(a, ortho), closeTo(0.0, 1e-6));
    });

    test('local descriptor scores identical images higher than distinct ones', () {
      final redBox = img.Image(width: 64, height: 64);
      img.fill(redBox, color: img.ColorRgb8(220, 30, 30));

      final blueBox = img.Image(width: 64, height: 64);
      img.fill(blueBox, color: img.ColorRgb8(20, 40, 230));

      final vRed1 = VisualMatcherService.extractLocalDescriptor(redBox);
      final vRed2 = VisualMatcherService.extractLocalDescriptor(redBox);
      final vBlue = VisualMatcherService.extractLocalDescriptor(blueBox);

      expect(cosineSimilarity(vRed1, vRed2), closeTo(1.0, 1e-5));
      expect(cosineSimilarity(vRed1, vBlue), lessThan(0.5));
    });
  });

  group('CSV export', () {
    test('escapes commas, quotes, newlines, and formula prefixes per RFC 4180', () {
      expect(escapeCsvCell('Plain'), 'Plain');
      expect(escapeCsvCell('A, B'), '"A, B"');
      expect(escapeCsvCell('6" Bolt'), '"6"" Bolt"');
      expect(escapeCsvCell('Line1\nLine2'), '"Line1\nLine2"');
      expect(escapeCsvCell('=SUM(A1:A2)'), "'=SUM(A1:A2)");
      expect(escapeCsvCell('+1-555-0100'), "'+1-555-0100");
      expect(escapeCsvCell('@cmd'), "'@cmd");
      expect(escapeCsvCell('-12.50'), '-12.50');
      expect(utf8Bom, '\uFEFF');
    });

    test('builds CSV with header and product rows', () {
      final now = DateTime(2026, 12, 30, 12, 0);
      final csv = buildProductsCsv([
        Product(
          id: 1,
          name: 'Coffee, Roast "Dark"',
          sku: 'CF-01',
          barcode: '012345678905',
          quantity: 12,
          minStock: 5,
          costPrice: 4.5,
          retailPrice: 9.99,
          createdAt: now,
          updatedAt: now,
        ),
      ]);
      final lines = csv.trim().split('\n');
      expect(lines.length, 2);
      expect(lines.first, startsWith('ID,Name,SKU,Barcode'));
      expect(lines.last, contains('"Coffee, Roast ""Dark"""'));
      expect(lines.last, contains('54.00')); // 12 * 4.50 inventory value
    });
  });

  group('PIN hashing', () {
    test('iterated HMAC-SHA256 hash matches same pin+salt and rejects others', () {
      const salt = 'test-salt-123';
      final h1 = hashPin('1234', salt);
      expect(h1, hashPin('1234', salt));
      expect(h1, isNot(hashPin('1235', salt)));
      expect(h1, isNot(hashPin('1234', 'other-salt')));
      expect(h1, isNot(hashPin('1234', salt, iterations: 1)));
      expect(generateSalt(), isNot(generateSalt()));
    });
  });

  group('Photo filename sanitization', () {
    test('allows simple filenames and rejects path traversal', () {
      expect(sanitizePhotoFilename('prod_123.jpg'), 'prod_123.jpg');
      expect(sanitizePhotoFilename('../storetracker.db'), isNull);
      expect(sanitizePhotoFilename(r'..\storetracker.db'), isNull);
      expect(sanitizePhotoFilename('sub/prod.jpg'), isNull);
      expect(sanitizePhotoFilename('..'), isNull);
      expect(sanitizePhotoFilename(''), isNull);
      expect(sanitizePhotoFilename(null), isNull);
    });
  });

  group('Product domain logic', () {
    test('computes stock status and DST-safe expiration flags accurately', () {
      final today = DateTime(2026, 12, 30);
      final base = Product(
        name: 'Milk',
        sku: 'MLK-1',
        quantity: 0,
        minStock: 5,
        expirationDate: DateTime(2026, 12, 29),
        createdAt: today,
        updatedAt: today,
      );
      expect(base.stockStatus, StockStatus.outOfStock);
      expect(base.isExpired(today), isTrue);

      final low = base.copyWith(
        quantity: 5,
        expirationDate: DateTime(2027, 1, 5),
      );
      expect(low.stockStatus, StockStatus.lowStock);
      expect(low.isExpired(today), isFalse);
      expect(low.isExpiringSoon(withinDays: 14, now: today), isTrue);

      // Exact 14-day boundary across typical DST fall-back week (Nov 1).
      final dstStart = DateTime(2026, 10, 25);
      final dstBoundary = base.copyWith(expirationDate: DateTime(2026, 11, 8));
      final dstAfter = base.copyWith(expirationDate: DateTime(2026, 11, 9));
      expect(dstBoundary.isExpiringSoon(withinDays: 14, now: dstStart), isTrue);
      expect(dstAfter.isExpiringSoon(withinDays: 14, now: dstStart), isFalse);

      final ok = base.copyWith(quantity: 10);
      expect(ok.stockStatus, StockStatus.inStock);
    });
  });

  group('Web AppDatabase parity & backup/restore', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      web_db.AppDatabase.instance.resetForTest();
    });

    test('CRUD, UNIQUE constraints, stock audit log, photo & embedding cleanup, and cascade delete', () async {
      final db = web_db.AppDatabase.instance;
      final cats = await db.getCategories();
      expect(cats.length, 8);
      expect(cats.map((c) => c.name), containsAll(['Canned Goods', 'Hygiene', 'School Supplies']));
      expect(() => db.getOrCreateCategory('   '), throwsArgumentError);

      final customCat = await db.getOrCreateCategory('Snacks');
      await db.renameCategory(customCat.id!, 'Chips & Snacks');
      expect(
        (await db.getCategories()).any((c) => c.name == 'Chips & Snacks'),
        isTrue,
      );
      await db.deleteCategory(customCat.id!);
      expect(
        (await db.getCategories()).any((c) => c.id == customCat.id),
        isFalse,
      );

      final now = DateTime(2026, 12, 30, 10, 0);
      final photo1 = await db.saveProductPhotoBytes(Uint8List.fromList([1, 2, 3]));
      final photo2 = await db.saveProductPhotoBytes(Uint8List.fromList([4, 5, 6]));
      expect(photo1, isNot(photo2));

      final id = await db.insertProduct(Product(
        name: 'Arabica Beans',
        sku: 'COF-001',
        barcode: '123456789012',
        categoryId: cats.first.id,
        quantity: 10,
        minStock: 5,
        costPrice: 5.0,
        retailPrice: 12.0,
        photoFilename: photo1,
        createdAt: now,
        updatedAt: now,
      ));

      // Duplicate SKU and barcode must throw UNIQUE errors.
      await expectLater(
        () => db.insertProduct(Product(
          name: 'Dup SKU',
          sku: 'COF-001',
          createdAt: now,
          updatedAt: now,
        )),
        throwsA(isA<StateError>()),
      );
      await expectLater(
        () => db.insertProduct(Product(
          name: 'Dup Barcode',
          sku: 'COF-002',
          barcode: '123456789012',
          createdAt: now,
          updatedAt: now,
        )),
        throwsA(isA<StateError>()),
      );

      await db.upsertEmbedding(
        productId: id,
        modelId: 'local_color_grid_v1',
        vector: Float32List.fromList([1.0, 0.0]),
      );
      expect((await db.getEmbeddingsForModel('local_color_grid_v1')).length, 1);

      // Update quantity + clear photo -> logs adjustment, deletes old photo & embedding.
      final loaded = (await db.getProductById(id))!;
      await db.updateProduct(loaded.copyWith(quantity: 4, clearPhoto: true));
      final txs = await db.getTransactions(productId: id);
      expect(txs.length, 2);
      expect(txs.first.type, StockMovementType.adjustment);
      expect(txs.first.delta, -6);
      expect(await db.readProductPhotoBytes(photo1), isNull);
      expect(await db.getEmbeddingsForModel('local_color_grid_v1'), isEmpty);

      // Adjust stock clamps to 0.
      final adjusted = await db.adjustStock(
        productId: id,
        delta: -99,
        type: StockMovementType.sale,
      );
      expect(adjusted.quantity, 0);

      // Delete cascades transactions and embeddings.
      await db.deleteProduct(id);
      expect(await db.getProductById(id), isNull);
      expect(await db.getTransactions(productId: id), isEmpty);
    });

    test('updateProduct photo removal succeeds cleanly even when photo file is already missing', () async {
      final db = web_db.AppDatabase.instance;
      final now = DateTime(2026, 12, 30, 10, 0);
      final photoName =
          await db.saveProductPhotoBytes(Uint8List.fromList([10, 20, 30]));
      final id = await db.insertProduct(Product(
        name: 'Missing Photo Item',
        sku: 'MP-01',
        quantity: 2,
        photoFilename: photoName,
        createdAt: now,
        updatedAt: now,
      ));
      await db.upsertEmbedding(
        productId: id,
        modelId: 'local_color_grid_v1',
        vector: Float32List.fromList([0.6, 0.8]),
      );

      // Simulate already-missing photo file before updateProduct clears photoFilename.
      await db.deletePhotoFile(photoName);
      expect(await db.readProductPhotoBytes(photoName), isNull);

      final loaded = (await db.getProductById(id))!;
      await db.updateProduct(loaded.copyWith(clearPhoto: true));

      final updated = (await db.getProductById(id))!;
      expect(updated.photoFilename, isNull);
      expect(await db.getEmbeddingsForModel('local_color_grid_v1'), isEmpty);
    });

    test('Web backup ZIP restore validates archive and rolls back on corrupt snapshot', () async {
      final db = web_db.AppDatabase.instance;
      final backup = web_backup.BackupExportService.instance;
      final now = DateTime(2026, 12, 30, 10, 0);

      final photoName = await db.saveProductPhotoBytes(Uint8List.fromList([9, 8, 7]));
      await db.insertProduct(Product(
        name: 'Keep Me',
        sku: 'KEEP-1',
        quantity: 3,
        photoFilename: photoName,
        createdAt: now,
        updatedAt: now,
      ));

      // Reject corrupt ZIP bytes.
      await expectLater(
        () => backup.restoreFromBackupZipBytes(Uint8List.fromList([1, 2, 3])),
        throwsFormatException,
      );

      // Reject zip-slip path traversal.
      final slipArchive = Archive()
        ..addFile(ArchiveFile('../evil.txt', 4, utf8.encode('evil')))
        ..addFile(ArchiveFile('storetracker_web.json', 2, utf8.encode('{}')));
      final slipBytes = Uint8List.fromList(ZipEncoder().encode(slipArchive)!);
      await expectLater(
        () => backup.restoreFromBackupZipBytes(slipBytes),
        throwsFormatException,
      );

      // Reject mobile SQLite ZIP cleanly.
      final mobileArchive = Archive()
        ..addFile(ArchiveFile('storetracker.db', 16, utf8.encode('SQLite format 3\x00')));
      final mobileBytes = Uint8List.fromList(ZipEncoder().encode(mobileArchive)!);
      await expectLater(
        () => backup.restoreFromBackupZipBytes(mobileBytes),
        throwsFormatException,
      );

      // Reject non-UTF8 JSON inside backup ZIP cleanly.
      final nonUtf8Archive = Archive()
        ..addFile(ArchiveFile('storetracker_web.json', 3, [0xFF, 0xFE, 0xFD]));
      final nonUtf8Bytes =
          Uint8List.fromList(ZipEncoder().encode(nonUtf8Archive)!);
      await expectLater(
        () => backup.restoreFromBackupZipBytes(nonUtf8Bytes),
        throwsFormatException,
      );

      // Reject corrupt product entry inside JSON and verify existing data is preserved.
      final badJsonArchive = Archive()
        ..addFile(ArchiveFile(
          'storetracker_web.json',
          utf8.encode('{"categories":[],"products":[{"id":1}]}').length,
          utf8.encode('{"categories":[],"products":[{"id":1}]}'),
        ));
      final badJsonBytes =
          Uint8List.fromList(ZipEncoder().encode(badJsonArchive)!);
      await expectLater(
        () => backup.restoreFromBackupZipBytes(badJsonBytes),
        throwsA(anything),
      );
      final stillThere = await db.getProducts();
      expect(stillThere.length, 1);
      expect(stillThere.first.sku, 'KEEP-1');
      expect(await db.readProductPhotoBytes(photoName), isNotNull);

      // Valid Web backup ZIP restores cleanly.
      final snapshot = await db.exportWebSnapshot();
      final photos = await db.exportWebPhotos();
      final validArchive = Archive();
      final jsonBytes = utf8.encode(jsonEncode(snapshot));
      validArchive.addFile(
        ArchiveFile('storetracker_web.json', jsonBytes.length, jsonBytes),
      );
      for (final e in photos.entries) {
        validArchive.addFile(
          ArchiveFile('product_images/${e.key}', e.value.length, e.value),
        );
      }
      final validZip = Uint8List.fromList(ZipEncoder().encode(validArchive)!);

      await db.deleteProduct(stillThere.first.id!);
      expect(await db.getProducts(), isEmpty);

      await backup.restoreFromBackupZipBytes(validZip);
      final restored = await db.getProducts();
      expect(restored.length, 1);
      expect(restored.first.sku, 'KEEP-1');
      expect(await db.readProductPhotoBytes(photoName), isNotNull);
    });
  });

  group('friendlyError helper', () {
    test('formats known exception types cleanly without raw stack/prefixes', () {
      expect(
        friendlyError(const FormatException('Invalid backup ZIP')),
        'Invalid backup ZIP',
      );
      expect(
        friendlyError(StateError('Browser storage is full')).toLowerCase(),
        contains('storage is full'),
      );
      expect(
        friendlyError(StateError('UNIQUE constraint failed: products.sku'))
            .toLowerCase(),
        contains('sku'),
      );
      expect(
        friendlyError(StateError('UNIQUE constraint failed: products.barcode'))
            .toLowerCase(),
        contains('barcode'),
      );
      expect(
        friendlyError(StateError('UNIQUE constraint failed: categories.name'))
            .toLowerCase(),
        contains('category'),
      );
      expect(
        friendlyError(Exception('opaque internal'), 'Custom fallback.'),
        'Custom fallback.',
      );
    });
  });

  group('Multi-currency settings & formatting', () {
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await AppSettingsService.instance.load();
    });

    test('formats 2-decimal (USD, PHP, EUR) and 0-decimal (JPY, VND) currencies', () async {
      final settings = AppSettingsService.instance;
      expect(settings.currencyCode, 'USD');
      expect(settings.currencySymbol, '\$');
      expect(settings.formatCurrency(1234.5), '\$1,234.50');
      expect(settings.formatCompactCurrency(1500), '\$1.5K');

      await settings.setCurrencyCode('PHP');
      expect(settings.currencyCode, 'PHP');
      expect(settings.currencySymbol, '₱');
      expect(settings.formatCurrency(99.95), '₱99.95');
      expect(settings.formatCompactCurrency(2500), '₱2.5K');

      await settings.setCurrencyCode('EUR');
      expect(settings.currencySymbol, '€');
      expect(settings.formatCurrency(42), '€42.00');
      expect(settings.formatCompactCurrency(1200), '€1.2K');

      await settings.setCurrencyCode('JPY');
      expect(settings.currency.decimalDigits, 0);
      expect(settings.formatCurrency(1500), '¥1,500');
      expect(settings.formatCompactCurrency(15000), '¥15K');

      await settings.setCurrencyCode('VND');
      expect(settings.currency.decimalDigits, 0);
      expect(settings.formatCurrency(25000), '₫25,000');
      expect(settings.formatCompactCurrency(25000), '₫25K');

      // Handles negative numbers (e.g. negative unitProfit) and non-finite guards.
      await settings.setCurrencyCode('USD');
      expect(settings.formatCurrency(-12.5), '-\$12.50');
      expect(settings.formatCompactCurrency(-1500), '-\$1.5K');
      expect(settings.formatCurrency(double.nan), '\$0.00');
      expect(settings.formatCompactCurrency(double.infinity), '\$0.0');

      // Persists across reload and rejects invalid codes.
      await settings.setCurrencyCode('VND');
      await settings.load();
      expect(settings.currencyCode, 'VND');
      await expectLater(
        () => settings.setCurrencyCode('INVALID'),
        throwsArgumentError,
      );
    });
  });

  group('Local Wi-Fi sync merge', () {
    test('adds new products, updates only when remote is newer, and keeps local newer edits', () {
      final t1 = DateTime.utc(2026, 12, 30, 10, 0);
      final t2 = DateTime.utc(2026, 12, 30, 11, 0);
      final t0 = DateTime.utc(2026, 12, 30, 9, 0);

      final localProducts = [
        Product(
          id: 1,
          name: 'Rice 5kg',
          sku: 'RICE-5',
          categoryId: 1,
          categoryName: 'Food & Beverage',
          quantity: 10,
          retailPrice: 10.0,
          photoFilename: 'local_photo.jpg',
          createdAt: t1,
          updatedAt: t1,
        ),
        Product(
          id: 2,
          name: 'Lamp',
          sku: 'LAMP-1',
          quantity: 5,
          retailPrice: 25.0,
          createdAt: t2,
          updatedAt: t2,
        ),
      ];

      final payload = buildSyncPayload(
        categories: const [Category(id: 99, name: 'Beverages')],
        products: [
          // Newer price edit from Device 1 -> should update local id 1 and keep local photo.
          Product(
            id: 50,
            name: 'Rice 5kg',
            sku: 'RICE-5',
            categoryId: 99,
            categoryName: 'Food & Beverage',
            quantity: 8,
            retailPrice: 12.5,
            createdAt: t1,
            updatedAt: t2,
          ),
          // Older edit from Device 1 -> should be skipped.
          Product(
            id: 51,
            name: 'Lamp Old',
            sku: 'LAMP-1',
            quantity: 1,
            retailPrice: 19.0,
            createdAt: t0,
            updatedAt: t0,
          ),
          // Brand new item on Device 1 -> should be inserted.
          Product(
            id: 52,
            name: 'Green Tea',
            sku: 'TEA-1',
            categoryId: 99,
            categoryName: 'Beverages',
            quantity: 20,
            retailPrice: 3.5,
            createdAt: t2,
            updatedAt: t2,
          ),
        ],
        exportedAt: t2,
      );

      final plan = planSyncMerge(
        payload: Map<String, dynamic>.from(payload),
        localProducts: localProducts,
      );

      expect(plan.categoryNames, contains('Beverages'));
      expect(plan.toInsert.length, 1);
      expect(plan.toInsert.first['sku'], 'TEA-1');
      expect(plan.toUpdate.length, 1);
      expect(plan.toUpdate.first.localId, 1);
      expect(plan.toUpdate.first.incoming['retail_price'], 12.5);
      expect(plan.toUpdate.first.existingPhoto, 'local_photo.jpg');
      expect(plan.skipped, 1);

      // Verify optional photo payload serialization.
      final withPhotos = buildSyncPayload(
        categories: const [],
        products: localProducts,
        photos: {
          'RICE-5': {'ext': '.jpg', 'b64': base64Encode([1, 2, 3])},
        },
        exportedAt: t2,
      );
      expect(withPhotos['photos'], isA<Map>());
      expect((withPhotos['photos'] as Map)['RICE-5'], isNotNull);
    });
  });

  group('CalculatorEngine', () {
    test('handles arithmetic, percent, decimals, and divide-by-zero safely', () {
      final calc = CalculatorEngine();
      calc.inputDigit('1');
      calc.inputDigit('2');
      calc.inputDigit('.');
      calc.inputDigit('5');
      calc.inputOperator('×');
      calc.inputDigit('4');
      calc.equals();
      expect(calc.display, '50');

      calc.inputOperator('+');
      calc.inputDigit('1');
      calc.inputDigit('0');
      calc.percent(); // 10% of 50 = 5
      calc.equals();
      expect(calc.display, '55');

      calc.inputOperator('÷');
      calc.inputDigit('0');
      calc.equals();
      expect(calc.hasError, isTrue);

      calc.clear();
      expect(calc.hasError, isFalse);
      expect(calc.display, '0');
    });
  });

  group('ScanCartService', () {
    setUp(() => ScanCartService.instance.clearAll());

    test('auto-adds products, increments duplicates, and clears total to 0', () {
      final now = DateTime(2026, 12, 30, 10, 0);
      final milk = Product(
        id: 1,
        name: 'Fresh Milk',
        sku: 'MLK-1',
        retailPrice: 3.5,
        createdAt: now,
        updatedAt: now,
      );
      final bread = Product(
        id: 2,
        name: 'Bread',
        sku: 'BRD-1',
        retailPrice: 2.0,
        createdAt: now,
        updatedAt: now,
      );

      final cart = ScanCartService.instance;
      cart.addProduct(milk);
      cart.addProduct(bread);
      final milkAgain = cart.addProduct(milk);

      expect(cart.items.length, 2);
      expect(milkAgain.quantity, 2);
      expect(cart.totalItemCount, 3);
      expect(cart.total, closeTo(9.0, 1e-6));

      cart.decrementItem(milkAgain.key);
      expect(cart.totalItemCount, 2);
      expect(cart.total, closeTo(5.5, 1e-6));

      final removed = cart.removeItem(milkAgain.key);
      expect(removed, isNotNull);
      expect(cart.items.length, 1);
      expect(cart.total, closeTo(2.0, 1e-6));

      cart.restoreItem(removed!);
      expect(cart.items.length, 2);
      expect(cart.total, closeTo(5.5, 1e-6));

      cart.clearAll();
      expect(cart.items, isEmpty);
      expect(cart.totalItemCount, 0);
      expect(cart.total, 0.0);
    });
  });
}
