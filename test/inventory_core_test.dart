import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:storetracker/data/app_database.dart';
import 'package:storetracker/models/models.dart';
import 'package:storetracker/services/app_settings_service.dart';
import 'package:storetracker/services/backup_export_service.dart';
import 'package:storetracker/services/visual_matcher_service.dart';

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
}
