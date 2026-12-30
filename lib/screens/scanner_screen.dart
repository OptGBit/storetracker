import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../data/app_database.dart';
import '../models/models.dart';
import '../services/visual_matcher_service.dart';
import 'product_detail_screen.dart';
import 'product_form_screen.dart';

enum _ScanMode { barcode, visual }

class ScannerScreen extends StatefulWidget {
  /// When [returnBarcodeOnly] is true, the scanner pops with the scanned code string
  /// instead of navigating to ProductDetailScreen (used by ProductFormScreen).
  final bool returnBarcodeOnly;

  const ScannerScreen({super.key, this.returnBarcodeOnly = false});

  @override
  State<ScannerScreen> createState() => _ScannerScreenState();
}

class _ScannerScreenState extends State<ScannerScreen>
    with WidgetsBindingObserver {
  final MobileScannerController _scannerController = MobileScannerController(
    autoStart: false,
    detectionSpeed: DetectionSpeed.normal,
    formats: const [
      BarcodeFormat.upcA,
      BarcodeFormat.upcE,
      BarcodeFormat.ean13,
      BarcodeFormat.ean8,
      BarcodeFormat.code128,
      BarcodeFormat.code39,
      BarcodeFormat.qrCode,
    ],
  );

  _ScanMode _mode = _ScanMode.barcode;
  bool _handlingScan = false;
  bool _cameraPausedForRoute = false;
  bool _matchingVisual = false;
  File? _lastVisualPhoto;
  List<VisualMatch> _visualMatches = const [];
  String? _statusMessage;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_scannerController.start());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_scannerController.value.isInitialized) return;
    switch (state) {
      case AppLifecycleState.resumed:
        if (_mode == _ScanMode.barcode && !_cameraPausedForRoute) {
          unawaited(_scannerController.start());
        }
      case AppLifecycleState.inactive:
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
      case AppLifecycleState.detached:
        unawaited(_scannerController.stop());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_scannerController.dispose());
    super.dispose();
  }

  Future<void> _onBarcodeDetected(BarcodeCapture capture) async {
    if (_handlingScan || _mode != _ScanMode.barcode) return;
    final raw = capture.barcodes.map((b) => b.rawValue).firstWhere(
        (v) => v != null && v.trim().isNotEmpty,
        orElse: () => null);
    if (raw == null) return;

    final code = raw.trim();
    setState(() => _handlingScan = true);
    try {
      await HapticFeedback.mediumImpact();

      if (widget.returnBarcodeOnly) {
        if (mounted) Navigator.of(context).pop(code);
        return;
      }

      final product = await AppDatabase.instance.getProductByBarcode(code);
      await AppDatabase.instance.logScan(
        productId: product?.id,
        scanMode: 'barcode',
        rawValue: code,
        matched: product != null,
      );

      if (!mounted) return;

      if (product != null) {
        _cameraPausedForRoute = true;
        await _scannerController.stop();
        try {
          if (!mounted) return;
          await Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => ProductDetailScreen(productId: product.id!),
            ),
          );
        } finally {
          _cameraPausedForRoute = false;
          if (mounted && _mode == _ScanMode.barcode) {
            await _scannerController.start();
          }
        }
        return;
      }

      // Not found -> vibrate warning and prompt "Add as New Product"
      await HapticFeedback.heavyImpact();
      await _showNotFoundSheet(barcode: code);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Scan failed: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _handlingScan = false);
    }
  }

  Future<void> _captureAndMatchVisual(ImageSource source) async {
    final XFile? picked;
    try {
      final picker = ImagePicker();
      picked = await picker.pickImage(
        source: source,
        maxWidth: 1024,
        imageQuality: 85,
      );
    } catch (e) {
      if (mounted) {
        setState(() => _statusMessage = 'Could not access photo: $e');
      }
      return;
    }
    if (picked == null || !mounted) return;

    final photoFile = File(picked.path);
    setState(() {
      _matchingVisual = true;
      _lastVisualPhoto = photoFile;
      _visualMatches = const [];
      _statusMessage = 'Running on-device visual recognition...';
    });

    var shouldShowNotFound = false;
    try {
      final matches =
          await VisualMatcherService.instance.findMatches(photoFile);
      final top = matches.isNotEmpty ? matches.first : null;
      await AppDatabase.instance.logScan(
        productId: top?.product.id,
        scanMode: 'visual',
        rawValue: top != null
            ? '${(top.similarity * 100).toStringAsFixed(0)}% match'
            : 'No visual match',
        matched: top != null,
      );

      if (!mounted) return;

      if (matches.isNotEmpty) {
        await HapticFeedback.mediumImpact();
        setState(() {
          _visualMatches = matches;
          _statusMessage =
              'Found ${matches.length} offline visual match${matches.length == 1 ? '' : 'es'}';
        });
      } else {
        await HapticFeedback.heavyImpact();
        setState(() {
          _statusMessage = 'No matching product found in local catalog.';
        });
        shouldShowNotFound = true;
      }
    } catch (e) {
      if (mounted) {
        setState(() => _statusMessage = 'Visual scan failed: $e');
      }
    } finally {
      if (mounted) setState(() => _matchingVisual = false);
    }

    if (shouldShowNotFound && mounted) {
      await _showNotFoundSheet(photoFile: photoFile);
    }
  }

  Future<void> _showNotFoundSheet({String? barcode, File? photoFile}) async {
    final action = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  Icons.search_off_rounded,
                  color: Theme.of(ctx).colorScheme.error,
                  size: 28,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Product Not Found',
                    style: Theme.of(ctx).textTheme.titleLarge,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              barcode != null
                  ? 'Barcode "$barcode" is not in your local inventory yet.'
                  : 'No saved product matched this photo offline.',
            ),
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: () => Navigator.of(ctx).pop(true),
              icon: const Icon(Icons.add_box_outlined),
              label: const Text('Add as New Product'),
            ),
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Scan Again'),
            ),
          ],
        ),
      ),
    );

    if (action == true && mounted) {
      final shouldManageCamera = _mode == _ScanMode.barcode;
      if (shouldManageCamera) {
        _cameraPausedForRoute = true;
        await _scannerController.stop();
      }
      try {
        if (!mounted) return;
        final createdId = await Navigator.of(context).push<int>(
          MaterialPageRoute(
            builder: (_) => ProductFormScreen(
              initialBarcode: barcode,
              initialPhotoFile: photoFile,
            ),
          ),
        );
        if (createdId != null && mounted) {
          await Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => ProductDetailScreen(productId: createdId),
            ),
          );
        }
      } finally {
        if (shouldManageCamera) {
          _cameraPausedForRoute = false;
          if (mounted && _mode == _ScanMode.barcode) {
            await _scannerController.start();
          }
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title:
            Text(widget.returnBarcodeOnly ? 'Scan Barcode' : 'Offline Scanner'),
        actions: [
          if (_mode == _ScanMode.barcode)
            ValueListenableBuilder<MobileScannerState>(
              valueListenable: _scannerController,
              builder: (context, state, _) {
                final available = state.isInitialized &&
                    state.isRunning &&
                    state.torchState != TorchState.unavailable;
                final isOn = state.torchState == TorchState.on;
                return IconButton(
                  tooltip: 'Toggle flashlight',
                  icon: Icon(isOn ? Icons.flash_on : Icons.flash_off),
                  onPressed: available
                      ? () async {
                          try {
                            await _scannerController.toggleTorch();
                          } catch (_) {
                            // Ignore transient errors if camera stops mid-toggle.
                          }
                        }
                      : null,
                );
              },
            ),
        ],
      ),
      body: Column(
        children: [
          if (!widget.returnBarcodeOnly)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: SegmentedButton<_ScanMode>(
                segments: const [
                  ButtonSegment(
                    value: _ScanMode.barcode,
                    icon: Icon(Icons.qr_code_scanner),
                    label: Text('Barcode / QR'),
                  ),
                  ButtonSegment(
                    value: _ScanMode.visual,
                    icon: Icon(Icons.camera_alt_outlined),
                    label: Text('Visual AI'),
                  ),
                ],
                selected: {_mode},
                onSelectionChanged: (next) async {
                  final mode = next.first;
                  if (mode == _mode) return;
                  setState(() => _mode = mode);
                  if (mode == _ScanMode.barcode) {
                    await _scannerController.start();
                  } else {
                    await _scannerController.stop();
                  }
                },
              ),
            ),
          Expanded(
            child: _mode == _ScanMode.barcode
                ? _buildBarcodeView(cs)
                : _buildVisualView(cs),
          ),
        ],
      ),
    );
  }

  Widget _buildBarcodeView(ColorScheme cs) {
    return Stack(
      fit: StackFit.expand,
      children: [
        MobileScanner(
          controller: _scannerController,
          onDetect: _onBarcodeDetected,
        ),
        // Viewfinder reticle
        Center(
          child: Container(
            width: 260,
            height: 170,
            decoration: BoxDecoration(
              border: Border.all(color: cs.primary, width: 3),
              borderRadius: BorderRadius.circular(16),
            ),
          ),
        ),
        Positioned(
          left: 24,
          right: 24,
          bottom: 32,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.7),
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Text(
              'Point camera at UPC, EAN-13, Code 128, or QR code.\n100% on-device recognition.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildVisualView(ColorScheme cs) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            height: 220,
            decoration: BoxDecoration(
              color: cs.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: cs.outlineVariant),
            ),
            clipBehavior: Clip.antiAlias,
            child: _lastVisualPhoto != null
                ? Image.file(
                    _lastVisualPhoto!,
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => Center(
                      child: Icon(
                        Icons.broken_image_outlined,
                        size: 48,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  )
                : Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.image_search_rounded,
                          size: 56, color: cs.primary),
                      const SizedBox(height: 12),
                      Text(
                        'Scan a product without a barcode',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        VisualMatcherService.instance.isUsingTflite
                            ? 'Engine: On-Device TFLite MobileNetV3'
                            : 'Engine: On-Device Local Visual Matcher',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: _matchingVisual
                      ? null
                      : () => _captureAndMatchVisual(ImageSource.camera),
                  icon: const Icon(Icons.photo_camera),
                  label: const Text('Take Photo'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _matchingVisual
                      ? null
                      : () => _captureAndMatchVisual(ImageSource.gallery),
                  icon: const Icon(Icons.photo_library_outlined),
                  label: const Text('From Gallery'),
                ),
              ),
            ],
          ),
          if (_matchingVisual) ...[
            const SizedBox(height: 20),
            const Center(child: CircularProgressIndicator()),
          ],
          if (_statusMessage != null) ...[
            const SizedBox(height: 16),
            Text(
              _statusMessage!,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ],
          if (_visualMatches.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text('Top Local Matches',
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            for (final match in _visualMatches)
              Card(
                child: ListTile(
                  title: Text(match.product.name),
                  subtitle: Text(
                    'SKU: ${match.product.sku} • Stock: ${match.product.quantity}',
                  ),
                  trailing: Chip(
                    label:
                        Text('${(match.similarity * 100).toStringAsFixed(0)}%'),
                  ),
                  onTap: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) =>
                            ProductDetailScreen(productId: match.product.id!),
                      ),
                    );
                  },
                ),
              ),
          ],
        ],
      ),
    );
  }
}
