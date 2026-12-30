import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

import '../data/app_database.dart';
import '../models/models.dart';
import 'tflite_embedder_stub.dart'
    if (dart.library.io) 'tflite_embedder_io.dart';

/// Pure-Dart math utilities for L2-normalized embeddings (also unit-tested).
Float32List l2Normalize(List<double> raw) {
  var sumSq = 0.0;
  for (final v in raw) {
    sumSq += v * v;
  }
  final norm = math.sqrt(sumSq);
  final out = Float32List(raw.length);
  if (!norm.isFinite || norm <= 1e-12) return out;
  for (var i = 0; i < raw.length; i++) {
    out[i] = raw[i] / norm;
  }
  return out;
}

double cosineSimilarity(Float32List a, Float32List b) {
  if (a.length != b.length || a.isEmpty) return 0.0;
  var dot = 0.0;
  var normA = 0.0;
  var normB = 0.0;
  for (var i = 0; i < a.length; i++) {
    dot += a[i] * b[i];
    normA += a[i] * a[i];
    normB += b[i] * b[i];
  }
  final denom = math.sqrt(normA) * math.sqrt(normB);
  if (!denom.isFinite || denom <= 1e-12) return 0.0;
  final ratio = dot / denom;
  return ratio.isFinite ? ratio.clamp(-1.0, 1.0) : 0.0;
}

class VisualMatcherService {
  VisualMatcherService._();
  static final VisualMatcherService instance = VisualMatcherService._();

  static const String _tfliteAsset = 'assets/models/mobilenet_v3_embedder.tflite';
  static const String _tfliteModelId = 'mobilenet_v3_small';
  static const String _fallbackModelId = 'local_color_grid_v2';

  final PlatformTfliteEmbedder _embedder = PlatformTfliteEmbedder();
  Future<void>? _initFuture;
  Future<int>? _reindexFuture;

  String get activeModelId =>
      _embedder.isLoaded ? _tfliteModelId : _fallbackModelId;

  double get matchThreshold => _embedder.isLoaded ? 0.72 : 0.76;

  bool get isUsingTflite => _embedder.isLoaded;

  Future<void> initialize() => _initFuture ??= _embedder.load(_tfliteAsset);

  /// Top-level isolate worker for off-main-thread image decode + local descriptor.
  static Float32List _computeLocalDescriptorFromBytes(Uint8List imageBytes) {
    final img.Image? decoded;
    try {
      decoded = img.decodeImage(imageBytes);
    } catch (_) {
      throw const FormatException('Could not decode product image');
    }
    if (decoded == null) {
      throw const FormatException('Could not decode product image');
    }
    return extractLocalDescriptor(img.bakeOrientation(decoded));
  }

  /// Extracts an L2-normalized embedding vector from raw encoded image bytes.
  Future<Float32List> extractEmbeddingBytes(Uint8List imageBytes) async {
    await initialize();
    if (imageBytes.isEmpty) {
      throw const FormatException('Could not decode product image');
    }
    if (!_embedder.isLoaded) {
      // Offload decode + descriptor computation from the UI thread for smooth frames on older phones.
      return compute(_computeLocalDescriptorFromBytes, imageBytes);
    }
    final img.Image? decoded;
    try {
      decoded = img.decodeImage(imageBytes);
    } catch (_) {
      throw const FormatException('Could not decode product image');
    }
    if (decoded == null) {
      throw const FormatException('Could not decode product image');
    }
    final upright = img.bakeOrientation(decoded);

    final tfliteVec = _embedder.embed(upright, l2Normalize);
    if (tfliteVec != null) {
      return tfliteVec;
    }
    return extractLocalDescriptor(upright);
  }

  /// Deterministic 100% offline 128-dim descriptor (v2):
  /// - Center-crops the middle 75% to suppress background clutter
  /// - 64-bin normalized chroma/RGB histogram (4x4x4)
  /// - 4x4 spatial grid of exposure-normalized (R, G, B, Luma) means (64 dims)
  static Float32List extractLocalDescriptor(img.Image source) {
    final cropW = (source.width * 0.75).round().clamp(1, source.width);
    final cropH = (source.height * 0.75).round().clamp(1, source.height);
    final cropX = ((source.width - cropW) / 2).round();
    final cropY = ((source.height - cropH) / 2).round();
    final cropped = img.copyCrop(
      source,
      x: cropX,
      y: cropY,
      width: cropW,
      height: cropH,
    );
    final resized = img.copyResize(cropped, width: 64, height: 64);
    final features = List<double>.filled(128, 0.0);

    // 1. 4x4x4 RGB histogram (indices 0..63) + global luma mean for lighting invariance
    const totalPixels = 64 * 64;
    var globalLumaSum = 0.0;
    for (var y = 0; y < 64; y++) {
      for (var x = 0; x < 64; x++) {
        final p = resized.getPixel(x, y);
        final rBin = (p.r.toInt() >> 6).clamp(0, 3);
        final gBin = (p.g.toInt() >> 6).clamp(0, 3);
        final bBin = (p.b.toInt() >> 6).clamp(0, 3);
        features[(rBin << 4) | (gBin << 2) | bBin] += 1.0 / totalPixels;
        globalLumaSum += (0.299 * p.r + 0.587 * p.g + 0.114 * p.b) / 255.0;
      }
    }
    final lumaScale = (globalLumaSum / totalPixels).clamp(0.15, 1.0);

    // 2. 4x4 spatial grid mean (exposure-normalized R, G, B, Luma) (indices 64..127)
    const cellSize = 16;
    const cellPixels = cellSize * cellSize;
    var offset = 64;
    for (var gy = 0; gy < 4; gy++) {
      for (var gx = 0; gx < 4; gx++) {
        var rSum = 0.0;
        var gSum = 0.0;
        var bSum = 0.0;
        for (var dy = 0; dy < cellSize; dy++) {
          for (var dx = 0; dx < cellSize; dx++) {
            final p = resized.getPixel(gx * cellSize + dx, gy * cellSize + dy);
            rSum += p.r / 255.0;
            gSum += p.g / 255.0;
            bSum += p.b / 255.0;
          }
        }
        final rMean = (rSum / cellPixels) / (lumaScale * 2.0);
        final gMean = (gSum / cellPixels) / (lumaScale * 2.0);
        final bMean = (bSum / cellPixels) / (lumaScale * 2.0);
        final luma = 0.299 * rMean + 0.587 * gMean + 0.114 * bMean;
        features[offset++] = rMean.clamp(0.0, 1.0);
        features[offset++] = gMean.clamp(0.0, 1.0);
        features[offset++] = bMean.clamp(0.0, 1.0);
        features[offset++] = luma.clamp(0.0, 1.0);
      }
    }

    return l2Normalize(features);
  }

  /// Generates and saves the embedding for a product's photo bytes.
  Future<void> indexProductPhotoBytes(
    int productId,
    Uint8List imageBytes,
  ) async {
    final vector = await extractEmbeddingBytes(imageBytes);
    await AppDatabase.instance.upsertEmbedding(
      productId: productId,
      modelId: activeModelId,
      vector: vector,
    );
  }

  /// Re-indexes any products with photos whose embedding is missing or was
  /// generated by a different model (e.g. after adding/removing the TFLite model).
  Future<int> reindexMissingOrStaleEmbeddings() {
    return _reindexFuture ??= _doReindex().whenComplete(() {
      _reindexFuture = null;
    });
  }

  Future<int> _doReindex() async {
    await initialize();
    final existing =
        await AppDatabase.instance.getEmbeddingsForModel(activeModelId);
    final indexedIds = existing.map((e) => e.productId).toSet();
    final products = await AppDatabase.instance.getProducts();

    var reindexed = 0;
    for (final product in products) {
      final id = product.id;
      final filename = product.photoFilename;
      if (id == null ||
          filename == null ||
          filename.isEmpty ||
          indexedIds.contains(id)) {
        continue;
      }
      try {
        final photoBytes =
            await AppDatabase.instance.readProductPhotoBytes(filename);
        if (photoBytes == null) continue;
        await indexProductPhotoBytes(id, photoBytes);
        reindexed++;
      } catch (_) {
        // Skip unreadable/corrupt photos without aborting the rest of the catalog.
      }
    }
    return reindexed;
  }

  /// Finds the top matching products in storage for newly captured photo bytes.
  Future<List<VisualMatch>> findMatchesBytes(
    Uint8List queryImageBytes, {
    int topK = 5,
  }) async {
    final queryVector = await extractEmbeddingBytes(queryImageBytes);
    await reindexMissingOrStaleEmbeddings();
    final stored =
        await AppDatabase.instance.getEmbeddingsForModel(activeModelId);
    if (stored.isEmpty) return [];

    final scored = <({int productId, double score})>[];
    for (final emb in stored) {
      final sim = cosineSimilarity(queryVector, emb.vector);
      if (sim >= matchThreshold) {
        scored.add((productId: emb.productId, score: sim));
      }
    }
    scored.sort((a, b) => b.score.compareTo(a.score));

    final results = <VisualMatch>[];
    for (final candidate in scored.take(topK)) {
      final product =
          await AppDatabase.instance.getProductById(candidate.productId);
      if (product != null) {
        results.add(VisualMatch(product: product, similarity: candidate.score));
      }
    }
    return results;
  }
}
