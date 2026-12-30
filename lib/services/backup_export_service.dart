import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import '../data/app_database.dart';
import '../models/models.dart';

const String utf8Bom = '\uFEFF';

/// Escapes a single CSV field per RFC 4180 and neutralizes spreadsheet formula prefixes.
String escapeCsvCell(Object? value) {
  var text = (value ?? '').toString();
  if (text.isNotEmpty) {
    final first = text[0];
    if (first == '=' ||
        first == '+' ||
        first == '-' ||
        first == '@' ||
        first == '\t' ||
        first == '\r') {
      final isPlainNumber =
          first == '-' && RegExp(r'^-\d+(\.\d+)?$').hasMatch(text);
      if (!isPlainNumber) {
        text = "'$text";
      }
    }
  }
  if (text.contains(',') ||
      text.contains('"') ||
      text.contains('\n') ||
      text.contains('\r')) {
    return '"${text.replaceAll('"', '""')}"';
  }
  return text;
}

/// Formats a list of products into an RFC-4180 CSV string.
String buildProductsCsv(List<Product> products) {
  const headers = [
    'ID',
    'Name',
    'SKU',
    'Barcode',
    'Category',
    'Supplier',
    'Quantity',
    'Min Stock',
    'Cost Price',
    'Retail Price',
    'Inventory Value',
    'Aisle',
    'Shelf',
    'Bin',
    'Expiration Date',
    'Notes',
    'Updated At',
  ];
  final buffer = StringBuffer()..writeln(headers.map(escapeCsvCell).join(','));
  for (final item in products) {
    final row = [
      item.id ?? '',
      item.name,
      item.sku,
      item.barcode ?? '',
      item.categoryName ?? '',
      item.supplier,
      item.quantity,
      item.minStock,
      item.costPrice.toStringAsFixed(2),
      item.retailPrice.toStringAsFixed(2),
      item.inventoryValue.toStringAsFixed(2),
      item.aisle,
      item.shelf,
      item.bin,
      item.expirationDate?.toIso8601String().split('T').first ?? '',
      item.notes,
      item.updatedAt.toIso8601String(),
    ];
    buffer.writeln(row.map(escapeCsvCell).join(','));
  }
  return buffer.toString();
}

class BackupExportService {
  BackupExportService._();
  static final BackupExportService instance = BackupExportService._();

  static final _stampFmt = DateFormat('yyyyMMdd_HHmmss_SSS');
  static const _requiredTables = {
    'categories',
    'products',
    'product_embeddings',
    'stock_transactions',
    'scan_history',
  };

  /// Writes all products to a timestamped local CSV file (with UTF-8 BOM) and returns it.
  Future<File> exportInventoryCsv() async {
    final products = await AppDatabase.instance.getProducts();
    final csvContent = buildProductsCsv(products);
    final dir = await getApplicationDocumentsDirectory();
    final exportsDir = Directory(p.join(dir.path, 'exports'));
    if (!await exportsDir.exists()) {
      await exportsDir.create(recursive: true);
    }
    final filename = 'inventory_${_stampFmt.format(DateTime.now())}.csv';
    final file = File(p.join(exportsDir.path, filename));
    await file.writeAsString('$utf8Bom$csvContent', flush: true);
    return file;
  }

  /// Bundles the SQLite database + all local product photos into a single ZIP file.
  Future<File> createFullBackupZip() async {
    // Checkpoint WAL and close DB cleanly so storetracker.db contains all committed writes.
    final db = await AppDatabase.instance.database;
    try {
      await db.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
    } catch (_) {
      // Ignore if DB is not in WAL mode.
    }
    await AppDatabase.instance.closeForRestore();

    try {
      final dbPath = await AppDatabase.instance.getDatabaseFilePath();
      final imagesDir = await AppDatabase.instance.getImagesDirectory();
      final docsDir = await getApplicationDocumentsDirectory();

      final backupsDir = Directory(p.join(docsDir.path, 'backups'));
      if (!await backupsDir.exists()) {
        await backupsDir.create(recursive: true);
      }

      final zipPath = p.join(
        backupsDir.path,
        'storetracker_backup_${_stampFmt.format(DateTime.now())}.zip',
      );
      final encoder = ZipFileEncoder()..create(zipPath);

      final dbFile = File(dbPath);
      if (await dbFile.exists()) {
        await encoder.addFile(dbFile, AppDatabase.dbFileName);
      }

      if (await imagesDir.exists()) {
        await for (final entity in imagesDir.list(followLinks: false)) {
          if (entity is File) {
            await encoder.addFile(
              entity,
              'product_images/${p.basename(entity.path)}',
            );
          }
        }
      }

      encoder.close();
      return File(zipPath);
    } finally {
      // Re-open database for normal app operation.
      await AppDatabase.instance.database;
    }
  }

  /// Restores SQLite database + product images from a local backup ZIP file.
  /// Stages and validates contents before swapping, with rollback on failure.
  Future<void> restoreFromBackupZip(File zipFile) async {
    final bytes = await zipFile.readAsBytes();
    final archive = ZipDecoder().decodeBytes(bytes);

    ArchiveFile? dbEntry;
    final imageEntries = <ArchiveFile>[];

    for (final entry in archive) {
      if (!entry.isFile) continue;
      final slashNormalized = entry.name.replaceAll('\\', '/');
      final normalized = p.posix.normalize(slashNormalized);
      // Guard against zip-slip path traversal (both POSIX and Windows separators).
      if (normalized.startsWith('..') ||
          p.posix.isAbsolute(normalized) ||
          RegExp(r'^[a-zA-Z]:').hasMatch(slashNormalized)) {
        throw const FormatException('Invalid backup archive path');
      }
      if (normalized == AppDatabase.dbFileName) {
        dbEntry = entry;
      } else if (normalized.startsWith('product_images/')) {
        imageEntries.add(entry);
      }
    }

    if (dbEntry == null) {
      throw const FormatException(
        'Backup ZIP is missing ${AppDatabase.dbFileName}',
      );
    }

    final dbBytes = dbEntry.content as List<int>;
    // Verify SQLite magic header ("SQLite format 3\0") before staging.
    const sqliteMagic = 'SQLite format 3\x00';
    if (dbBytes.length < 16 ||
        String.fromCharCodes(dbBytes.sublist(0, 16)) != sqliteMagic) {
      throw const FormatException('Backup database file is not a valid SQLite DB');
    }

    final dbPath = await AppDatabase.instance.getDatabaseFilePath();
    final imagesDir = await AppDatabase.instance.getImagesDirectory();

    final stagedDb = File('$dbPath.staging');
    final backupDb = File('$dbPath.bak');
    final stagedImagesDir = Directory('${imagesDir.path}.staging');
    final backupImagesDir = Directory('${imagesDir.path}.bak');

    var movedLiveDb = false;
    var swappedDb = false;
    var movedLiveImages = false;
    var swappedImages = false;

    try {
      // 1. Stage DB and validate integrity + schema before touching live data.
      if (await stagedDb.exists()) await stagedDb.delete();
      await _deleteSqliteSidecars(stagedDb.path);
      await stagedDb.writeAsBytes(dbBytes, flush: true);
      await _validateStagedDatabase(stagedDb.path);
      await _deleteSqliteSidecars(stagedDb.path);

      // 2. Stage product images into a temporary directory.
      if (await stagedImagesDir.exists()) {
        await stagedImagesDir.delete(recursive: true);
      }
      await stagedImagesDir.create(recursive: true);
      for (final imgEntry in imageEntries) {
        final rawBase = p.posix.basename(imgEntry.name.replaceAll('\\', '/'));
        final safeName = sanitizePhotoFilename(rawBase);
        if (safeName == null) continue;
        final outFile = File(p.join(stagedImagesDir.path, safeName));
        await outFile.writeAsBytes(imgEntry.content as List<int>, flush: true);
      }

      // 3. Close live DB and remove stale WAL/SHM/journal sidecars.
      await AppDatabase.instance.closeForRestore();
      await _deleteSqliteSidecars(dbPath);

      // 4. Move existing DB aside as .bak (also prevents Windows rename collision).
      if (await backupDb.exists()) await backupDb.delete();
      final liveDb = File(dbPath);
      if (await liveDb.exists()) {
        await liveDb.rename(backupDb.path);
        movedLiveDb = true;
      }
      await stagedDb.rename(dbPath);
      swappedDb = true;

      // 5. Swap product_images directory via .bak.
      if (await backupImagesDir.exists()) {
        await backupImagesDir.delete(recursive: true);
      }
      if (await imagesDir.exists()) {
        await imagesDir.rename(backupImagesDir.path);
        movedLiveImages = true;
      }
      await stagedImagesDir.rename(imagesDir.path);
      swappedImages = true;

      // 6. Re-open database to verify health immediately.
      await AppDatabase.instance.database;

      // 7. Best-effort cleanup of backup copies after successful restore.
      if (await backupDb.exists()) {
        try {
          await backupDb.delete();
        } catch (_) {}
      }
      if (await backupImagesDir.exists()) {
        try {
          await backupImagesDir.delete(recursive: true);
        } catch (_) {}
      }
    } catch (_) {
      // Roll back to previous DB and images if swap partially completed.
      await AppDatabase.instance.closeForRestore();
      if (swappedDb || movedLiveDb) {
        await _deleteSqliteSidecars(dbPath);
        final liveDb = File(dbPath);
        if (await liveDb.exists()) {
          try {
            await liveDb.delete();
          } catch (_) {}
        }
        if (movedLiveDb && await backupDb.exists()) {
          await backupDb.rename(dbPath);
        }
      }
      if (swappedImages || movedLiveImages) {
        if (await imagesDir.exists()) {
          try {
            await imagesDir.delete(recursive: true);
          } catch (_) {}
        }
        if (movedLiveImages && await backupImagesDir.exists()) {
          await backupImagesDir.rename(imagesDir.path);
        }
      }
      // Best-effort re-open of restored/rolled-back DB.
      try {
        await AppDatabase.instance.database;
      } catch (_) {}
      rethrow;
    } finally {
      if (await stagedDb.exists()) {
        try {
          await stagedDb.delete();
        } catch (_) {}
      }
      await _deleteSqliteSidecars(stagedDb.path);
      if (await stagedImagesDir.exists()) {
        try {
          await stagedImagesDir.delete(recursive: true);
        } catch (_) {}
      }
    }
  }

  Future<void> _deleteSqliteSidecars(String dbPath) async {
    for (final suffix in const ['-wal', '-shm', '-journal']) {
      final sidecar = File('$dbPath$suffix');
      if (await sidecar.exists()) {
        await sidecar.delete();
      }
    }
  }

  Future<void> _validateStagedDatabase(String stagedDbPath) async {
    Database? checkDb;
    try {
      checkDb = await openReadOnlyDatabase(stagedDbPath);
      final integrity = await checkDb.rawQuery('PRAGMA quick_check');
      final result =
          integrity.isNotEmpty ? integrity.first.values.first?.toString() : null;
      if (result?.toLowerCase() != 'ok') {
        throw const FormatException('Backup database failed integrity check');
      }
      final rows = await checkDb.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table'",
      );
      final existingTables = rows.map((r) => r['name'] as String).toSet();
      if (!existingTables.containsAll(_requiredTables)) {
        throw const FormatException(
          'Backup database is missing required StoreTracker tables',
        );
      }
    } finally {
      await checkDb?.close();
    }
  }
}
