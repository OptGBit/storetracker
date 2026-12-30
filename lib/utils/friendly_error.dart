/// Maps raw exceptions into concise, plain-language user messages without
/// leaking internal Dart/SQLite exception prefixes or stack details.
String friendlyError(
  Object error, [
  String fallback = 'Something went wrong. Please try again.',
]) {
  if (error is FormatException) {
    final msg = error.message.trim();
    if (msg.isNotEmpty && msg.length <= 140) return msg;
    return fallback;
  }

  final raw = error.toString();
  final lower = raw.toLowerCase();

  if (lower.contains('quotaexceeded') ||
      lower.contains('quota') ||
      lower.contains('storage is full') ||
      lower.contains('no space left')) {
    return 'Storage is full. Free up space or use a smaller photo and try again.';
  }
  if (lower.contains('unique constraint failed: products.sku')) {
    return 'A product with this SKU already exists.';
  }
  if (lower.contains('unique constraint failed: products.barcode')) {
    return 'A product with this barcode already exists.';
  }
  if (lower.contains('unique constraint failed: categories.name')) {
    return 'A category with this name already exists.';
  }
  if (lower.contains('already_active')) {
    return 'Another file or camera dialog is already open.';
  }
  if (lower.contains('permission') || lower.contains('denied')) {
    return 'Permission denied. Check app permissions in your device settings.';
  }
  if (lower.contains('not found')) {
    return 'The requested item could not be found.';
  }
  if (lower.contains('databaseexception') ||
      lower.contains('sqlite') ||
      lower.contains('database is locked')) {
    return 'Could not access local inventory storage. Please try again.';
  }

  return fallback;
}
