# Place your bundled on-device TFLite image embedding model here:
#   mobilenet_v3_embedder.tflite
# Expected input: [1, 224, 224, 3] float32 normalized to [-1, 1]
# Expected output: [1, N] float32 feature embedding vector
#
# When this file is absent, VisualMatcherService automatically falls back
# to its built-in 100% offline 128-dim color + spatial-grid descriptor.
