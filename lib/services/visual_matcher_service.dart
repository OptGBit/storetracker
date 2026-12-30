import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:tflite_flutter/tflite_flutter.dart';

import '../data/app_database.dart';
import '../models/models.dart';

/// Pure-Dart math utilities for L2-normalized embeddings (also unit-tested).
Float32List l2Normalize(List<double> raw) {
  var sumSq = 0.0;
  for (final v in raw) {
    sumSq += v * v;
  }
  final norm = math.sqrt(sumSq);
  final out = Float32List(raw.length);
  if (norm <= 1e-12) return out;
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
  return denom <= 1e-12 ? 0.0 : (dot / denom).clamp(-1.0, 1.0);
}

class VisualMatcherService {
  VisualMatcherService._();
  static final VisualMatcherService instance = VisualMatcherService._();

  static const String _tfliteAsset = 'assets/models/mobilenet_v3_embedder.tflite';
  static const String _tfliteModelId = 'mobilenet_v3_small';
  static const String _fallbackModelId = 'local_color_grid_v1';

  Interpreter? _interpreter;
  Future<void>? _initFuture;
  Future<int>? _reindexFuture;
  int _inputHeight = 224;
  int _inputWidth = 224;
  TensorType _inputType = TensorType.float32;
  List<int> _outputShape = const [1, 128];
  TensorType _outputType = TensorType.float32;

  String get activeModelId =>
      _interpreter != null ? _tfliteModelId : _fallbackModelId;

  double get matchThreshold => _interpreter != null ? 0.72 : 0.80;

  bool get isUsingTflite => _interpreter != null;

  Future<void> initialize() => _initFuture ??= _doInitialize();

  Future<void> _doInitialize() async {
    try {
      final interpreter = await Interpreter.fromAsset(_tfliteAsset);
      final inTensor = interpreter.getInputTensor(0);
      final outTensor = interpreter.getOutputTensor(0);
      final inputShape = inTensor.shape;
      final outputShape = outTensor.shape;

      final validInput = inputShape.length == 4 &&
          inputShape[0] == 1 &&
          inputShape[1] > 0 &&
          inputShape[2] > 0 &&
          inputShape[3] == 3 &&
          (inTensor.type == TensorType.float32 ||
              inTensor.type == TensorType.uint8 ||
              inTensor.type == TensorType.int8);
      final validOutput = outputShape.isNotEmpty &&
          outputShape.every((d) => d > 0) &&
          (outTensor.type == TensorType.float32 ||
              outTensor.type == TensorType.uint8 ||
              outTensor.type == TensorType.int8);

      if (!validInput || !validOutput) {
        interpreter.close();
        throw const FormatException('Unsupported TFLite model tensor signature');
      }

      _interpreter = interpreter;
      _inputHeight = inputShape[1];
      _inputWidth = inputShape[2];
      _inputType = inTensor.type;
      _outputShape = List<int>.unmodifiable(outputShape);
      _outputType = outTensor.type;
    } catch (_) {
      // shortcut: falls back to a deterministic local color+spatial descriptor when
      // assets/models/mobilenet_v3_embedder.tflite is not bundled; upgrade by adding the .tflite file.
      _interpreter = null;
      _outputShape = const [1, 128];
      _outputType = TensorType.float32;
    }
  }

  /// Extracts an L2-normalized embedding vector from a local image file.
  Future<Float32List> extractEmbedding(File imageFile) async {
    await initialize();
    final bytes = await imageFile.readAsBytes();
    final decoded = img.decodeImage(bytes);
    if (decoded == null) {
      throw const FormatException('Could not decode product image');
    }
    final upright = img.bakeOrientation(decoded);

    if (_interpreter != null) {
      return _runTfliteEmbedder(upright);
    }
    return extractLocalDescriptor(upright);
  }

  Float32List _runTfliteEmbedder(img.Image source) {
    final resized = img.copyResize(
      source,
      width: _inputWidth,
      height: _inputHeight,
      interpolation: img.Interpolation.linear,
    );

    // Input tensor: [1, H, W, 3] matched to the model's declared tensor type.
    final Object input = switch (_inputType) {
      TensorType.uint8 => List.generate(
          1,
          (_) => List.generate(
            _inputHeight,
            (y) => List.generate(_inputWidth, (x) {
              final p = resized.getPixel(x, y);
              return [
                p.r.toInt().clamp(0, 255),
                p.g.toInt().clamp(0, 255),
                p.b.toInt().clamp(0, 255),
              ];
            }),
          ),
        ),
      TensorType.int8 => List.generate(
          1,
          (_) => List.generate(
            _inputHeight,
            (y) => List.generate(_inputWidth, (x) {
              final p = resized.getPixel(x, y);
              return [
                p.r.toInt().clamp(0, 255) - 128,
                p.g.toInt().clamp(0, 255) - 128,
                p.b.toInt().clamp(0, 255) - 128,
              ];
            }),
          ),
        ),
      _ => List.generate(
          1,
          (_) => List.generate(
            _inputHeight,
            (y) => List.generate(_inputWidth, (x) {
              final p = resized.getPixel(x, y);
              return [
                (p.r / 127.5) - 1.0,
                (p.g / 127.5) - 1.0,
                (p.b / 127.5) - 1.0,
              ];
            }),
          ),
        ),
    };

    final totalOut = _outputShape.fold<int>(1, (a, b) => a * b);
    if (_outputType == TensorType.float32) {
      final List output = _outputShape.length == 1
          ? List<double>.filled(totalOut, 0.0)
          : List<double>.filled(totalOut, 0.0).reshape<double>(_outputShape);
      _interpreter!.run(input, output);
      return l2Normalize(output.flatten<double>());
    }

    final List output = _outputShape.length == 1
        ? List<int>.filled(totalOut, 0)
        : List<int>.filled(totalOut, 0).reshape<int>(_outputShape);
    _interpreter!.run(input, output);
    return l2Normalize(
      output.flatten<int>().map((v) => v.toDouble()).toList(),
    );
  }

  /// Deterministic 100% offline 128-dim descriptor:
  /// 64-bin RGB color histogram (4x4x4) + 4x4 spatial cell mean RGB & luma (64 dims).
  static Float32List extractLocalDescriptor(img.Image source) {
    final resized = img.copyResize(source, width: 64, height: 64);
    final features = List<double>.filled(128, 0.0);

    // 1. 4x4x4 RGB histogram (indices 0..63)
    const totalPixels = 64 * 64;
    for (var y = 0; y < 64; y++) {
      for (var x = 0; x < 64; x++) {
        final p = resized.getPixel(x, y);
        final rBin = (p.r.toInt() >> 6).clamp(0, 3);
        final gBin = (p.g.toInt() >> 6).clamp(0, 3);
        final bBin = (p.b.toInt() >> 6).clamp(0, 3);
        features[(rBin << 4) | (gBin << 2) | bBin] += 1.0 / totalPixels;
      }
    }

    // 2. 4x4 spatial grid mean (R, G, B, Luma) (indices 64..127)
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
        final rMean = rSum / cellPixels;
        final gMean = gSum / cellPixels;
        final bMean = bSum / cellPixels;
        final luma = 0.299 * rMean + 0.587 * gMean + 0.114 * bMean;
        features[offset++] = rMean;
        features[offset++] = gMean;
        features[offset++] = bMean;
        features[offset++] = luma;
      }
    }

    return l2Normalize(features);
  }

  /// Generates and saves the embedding for a product's local photo.
  Future<void> indexProductPhoto(int productId, File photoFile) async {
    final vector = await extractEmbedding(photoFile);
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
      final photoFile = await AppDatabase.instance.resolvePhotoFile(filename);
      if (photoFile == null) continue;
      try {
        await indexProductPhoto(id, photoFile);
        reindexed++;
      } catch (_) {
        // Skip undecodable/corrupt photos without aborting the rest of the catalog.
      }
    }
    return reindexed;
  }

  /// Finds the top matching products in SQLite for a newly captured photo.
  Future<List<VisualMatch>> findMatches(
    File queryPhoto, {
    int topK = 5,
  }) async {
    final queryVector = await extractEmbedding(queryPhoto);
    await reindexMissingOrStaleEmbeddings();
    final stored = await AppDatabase.instance.getEmbeddingsForModel(activeModelId);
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
      final product = await AppDatabase.instance.getProductById(candidate.productId);
      if (product != null) {
        results.add(VisualMatch(product: product, similarity: candidate.score));
      }
    }
    return results;
  }
}
