import '../models/models.dart';

export 'backup_web.dart'
    if (dart.library.io) 'backup_io.dart';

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
