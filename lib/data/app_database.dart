import 'package:path/path.dart' as p;

export 'app_database_web.dart'
    if (dart.library.io) 'app_database_io.dart';

/// Returns a safe single-segment filename, or null if empty or containing traversal.
String? sanitizePhotoFilename(String? filename) {
  if (filename == null) return null;
  final trimmed = filename.trim();
  if (trimmed.isEmpty) return null;
  if (trimmed.contains('/') ||
      trimmed.contains('\\') ||
      trimmed == '.' ||
      trimmed == '..') {
    return null;
  }
  final base = p.basename(trimmed);
  if (base.isEmpty || base == '.' || base == '..' || base != trimmed) {
    return null;
  }
  return base;
}
