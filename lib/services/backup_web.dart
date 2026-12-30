import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui';

import 'package:archive/archive.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';

import '../data/app_database.dart' show sanitizePhotoFilename;
import '../data/app_database_web.dart';
import 'backup_export_service.dart' show buildProductsCsv, utf8Bom;

class BackupExportService {
  BackupExportService._();
  static final BackupExportService instance = BackupExportService._();

  static final _stampFmt = DateFormat('yyyyMMdd_HHmmss_SSS');

  /// Exports all products as a UTF-8 BOM CSV download on Web and returns the filename.
  Future<String> exportInventoryCsv({Rect? sharePositionOrigin}) async {
    final products = await AppDatabase.instance.getProducts();
    final csvContent = '$utf8Bom${buildProductsCsv(products)}';
    final bytes = Uint8List.fromList(utf8.encode(csvContent));
    final filename = 'inventory_${_stampFmt.format(DateTime.now())}.csv';

    await Share.shareXFiles(
      [XFile.fromData(bytes, name: filename, mimeType: 'text/csv')],
      subject: 'StoreTracker Inventory Export',
      sharePositionOrigin: sharePositionOrigin,
    );
    return filename;
  }

  /// Zips the Web JSON store + product_images/* and triggers a browser download.
  Future<String> createFullBackupZip({Rect? sharePositionOrigin}) async {
    final snapshot = await AppDatabase.instance.exportWebSnapshot();
    final photos = await AppDatabase.instance.exportWebPhotos();

    final archive = Archive();
    final jsonBytes = utf8.encode(jsonEncode(snapshot));
    archive.addFile(
      ArchiveFile(AppDatabase.dbFileName, jsonBytes.length, jsonBytes),
    );

    for (final entry in photos.entries) {
      final safeName = sanitizePhotoFilename(entry.key);
      if (safeName == null) continue;
      archive.addFile(
        ArchiveFile(
          'product_images/$safeName',
          entry.value.length,
          entry.value,
        ),
      );
    }

    final encoded = ZipEncoder().encode(archive);
    if (encoded == null) {
      throw StateError('Failed to encode backup ZIP');
    }
    final zipBytes = Uint8List.fromList(encoded);
    final filename =
        'storetracker_backup_${_stampFmt.format(DateTime.now())}.zip';

    await Share.shareXFiles(
      [XFile.fromData(zipBytes, name: filename, mimeType: 'application/zip')],
      subject: 'StoreTracker Full Offline Backup',
      sharePositionOrigin: sharePositionOrigin,
    );
    return filename;
  }

  /// Restores the Web JSON store + product_images/* from a backup ZIP.
  Future<void> restoreFromBackupZipBytes(Uint8List zipBytes) async {
    if (zipBytes.isEmpty) {
      throw const FormatException('Selected backup file is empty');
    }
    final Archive archive;
    try {
      archive = ZipDecoder().decodeBytes(zipBytes);
    } catch (_) {
      throw const FormatException('Selected file is not a valid ZIP archive');
    }

    ArchiveFile? jsonEntry;
    var hasSqliteDb = false;
    final imageEntries = <ArchiveFile>[];

    for (final entry in archive) {
      if (!entry.isFile) continue;
      final slashNormalized = entry.name.replaceAll('\\', '/');
      final normalized = p.posix.normalize(slashNormalized);
      if (normalized.startsWith('..') ||
          p.posix.isAbsolute(normalized) ||
          RegExp(r'^[a-zA-Z]:').hasMatch(slashNormalized)) {
        throw const FormatException('Invalid backup archive path');
      }
      if (normalized == AppDatabase.dbFileName) {
        jsonEntry = entry;
      } else if (normalized == 'storetracker.db') {
        hasSqliteDb = true;
      } else if (normalized.startsWith('product_images/')) {
        imageEntries.add(entry);
      }
    }

    if (jsonEntry == null) {
      if (hasSqliteDb) {
        throw const FormatException(
          'This backup was created on mobile (SQLite) and cannot be restored in the Web version.',
        );
      }
      throw const FormatException(
        'Backup ZIP is missing ${AppDatabase.dbFileName}',
      );
    }

    final Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(jsonEntry.content as List<int>));
    } catch (_) {
      throw const FormatException('Backup JSON file is corrupted');
    }
    if (decoded is! Map<String, dynamic> ||
        decoded['products'] is! List ||
        decoded['categories'] is! List) {
      throw const FormatException(
        'Backup JSON is missing required StoreTracker data',
      );
    }

    final photos = <String, Uint8List>{};
    for (final imgEntry in imageEntries) {
      final rawBase = p.posix.basename(imgEntry.name.replaceAll('\\', '/'));
      final safeName = sanitizePhotoFilename(rawBase);
      if (safeName == null) continue;
      photos[safeName] = Uint8List.fromList(imgEntry.content as List<int>);
    }

    await AppDatabase.instance.restoreWebSnapshot(decoded, photos);
  }
}
