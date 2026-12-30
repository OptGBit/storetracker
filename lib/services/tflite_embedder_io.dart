import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:tflite_flutter/tflite_flutter.dart';

/// Native (`dart:io`) TFLite embedding extractor.
class PlatformTfliteEmbedder {
  Interpreter? _interpreter;
  int _inputHeight = 224;
  int _inputWidth = 224;
  TensorType _inputType = TensorType.float32;
  List<int> _outputShape = const [1, 128];
  TensorType _outputType = TensorType.float32;

  bool get isLoaded => _interpreter != null;

  Future<void> load(String assetPath) async {
    try {
      final interpreter = await Interpreter.fromAsset(assetPath);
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
      // Falls back to deterministic local descriptor when model is absent/invalid.
      _interpreter = null;
      _outputShape = const [1, 128];
      _outputType = TensorType.float32;
    }
  }

  Float32List? embed(
    img.Image upright,
    Float32List Function(List<double>) normalize,
  ) {
    final interpreter = _interpreter;
    if (interpreter == null) return null;

    final resized = img.copyResize(
      upright,
      width: _inputWidth,
      height: _inputHeight,
      interpolation: img.Interpolation.linear,
    );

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
      interpreter.run(input, output);
      return normalize(output.flatten<double>());
    }

    final List output = _outputShape.length == 1
        ? List<int>.filled(totalOut, 0)
        : List<int>.filled(totalOut, 0).reshape<int>(_outputShape);
    interpreter.run(input, output);
    return normalize(
      output.flatten<int>().map((v) => v.toDouble()).toList(),
    );
  }
}
