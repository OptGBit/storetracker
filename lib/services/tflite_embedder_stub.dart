import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// Web / non-IO stub for TFLite embedding extraction.
/// On platforms without `dart:io` (such as Flutter Web), [VisualMatcherService]
/// automatically uses its pure-Dart local perceptual descriptor.
class PlatformTfliteEmbedder {
  bool get isLoaded => false;

  Future<void> load(String assetPath) async {}

  Float32List? embed(
    img.Image upright,
    Float32List Function(List<double>) normalize,
  ) =>
      null;
}
