import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../data/app_database.dart';
import '../models/models.dart';
import '../services/app_settings_service.dart';
import '../services/scan_cart_service.dart';
import '../services/visual_matcher_service.dart';
import '../utils/friendly_error.dart';
import '../widgets/live_visual_scanner.dart';
import '../widgets/top_undo_toast.dart';
import 'product_detail_screen.dart';
import 'product_form_screen.dart';

enum _ScanMode { barcode, visual }

class ScannerScreen extends StatefulWidget {
  /// When [returnBarcodeOnly] is true, the scanner pops with the scanned code string
  /// instead of navigating to ProductDetailScreen (used by ProductFormScreen).
  final bool returnBarcodeOnly;
  /// When true, scanning a matched product automatically adds its price to
  /// [ScanCartService] (connected to the built-in Calculator).
  final bool initialAddToCalculator;

  const ScannerScreen({
    super.key,
    this.returnBarcodeOnly = false,
    this.initialAddToCalculator = false,
  });

  @override
  State<ScannerScreen> createState() => _ScannerScreenState();
}

class _ScannerScreenState extends State<ScannerScreen>
    with WidgetsBindingObserver {
  late MobileScannerController _scannerController;
  int _scannerKey = 0;

  MobileScannerController _createController() => MobileScannerController(
        autoStart: false,
        detectionSpeed: DetectionSpeed.normal,
        detectionTimeoutMs: 250,
        cameraResolution: const Size(1280, 720),
        formats: const [
          BarcodeFormat.upcA,
          BarcodeFormat.upcE,
          BarcodeFormat.ean13,
          BarcodeFormat.ean8,
          BarcodeFormat.code128,
          BarcodeFormat.code39,
          BarcodeFormat.qrCode,
          BarcodeFormat.dataMatrix,
          BarcodeFormat.pdf417,
        ],
      );

  _ScanMode _mode = _ScanMode.barcode;
  late bool _addToCalculatorMode = widget.initialAddToCalculator;
  bool _quickCountMode = false;
  bool _zoomedIn = false;
  bool _handlingScan = false;
  bool _cameraPausedForRoute = false;
  bool _matchingVisual = false;
  List<VisualMatch> _visualMatches = const [];
  Map<int, Uint8List?> _matchThumbnails = const {};
  String? _statusMessage;
  VoidCallback? _dismissScanToast;
  String? _lastCalcBarcode;
  DateTime? _lastCalcBarcodeAt;

  @override
  void initState() {
    super.initState();
    _scannerController = _createController();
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
    _dismissScanToast?.call();
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_scannerController.dispose());
    super.dispose();
  }

  Future<void> _retryCamera() async {
    if (!mounted || _mode != _ScanMode.barcode) return;
    final oldController = _scannerController;
    final newController = _createController();
    setState(() {
      _scannerController = newController;
      _scannerKey++;
      _zoomedIn = false;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        await oldController.dispose();
      } catch (_) {}
      if (!mounted ||
          _mode != _ScanMode.barcode ||
          !identical(_scannerController, newController)) {
        return;
      }
      try {
        await newController.start();
      } catch (_) {}
    });
  }

  Future<void> _switchToVisualMode() async {
    if (_mode == _ScanMode.visual) return;
    setState(() => _mode = _ScanMode.visual);
    try {
      await _scannerController.stop();
    } catch (_) {}
  }

  Future<void> _onBarcodeDetected(BarcodeCapture capture) async {
    if (_handlingScan || _mode != _ScanMode.barcode) return;
    final raw = capture.barcodes.map((b) => b.rawValue).firstWhere(
        (v) => v != null && v.trim().isNotEmpty,
        orElse: () => null);
    if (raw == null) return;

    final code = raw.trim();
    if (_addToCalculatorMode && !widget.returnBarcodeOnly) {
      final now = DateTime.now();
      final elapsed = _lastCalcBarcodeAt != null
          ? now.difference(_lastCalcBarcodeAt!)
          : const Duration(days: 1);
      // Skip duplicate haptic/DB/log churn while holding the same barcode in view.
      if (_lastCalcBarcode == code &&
          elapsed < const Duration(milliseconds: 3500)) {
        return;
      }
    }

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
        if (_addToCalculatorMode) {
          _lastCalcBarcode = code;
          _lastCalcBarcodeAt = DateTime.now();

          final added = ScanCartService.instance.addProduct(product);
          await SystemSound.play(SystemSoundType.click);
          if (mounted) {
            final settings = AppSettingsService.instance;
            _dismissScanToast?.call();
            _dismissScanToast = showTopUndoToast(
              context: context,
              icon: Icons.add_shopping_cart_rounded,
              duration: const Duration(milliseconds: 2200),
              message:
                  'Added ${added.name} (${settings.formatCurrency(added.unitPrice)})',
              onUndo: () {
                ScanCartService.instance.decrementItem(added.key);
              },
            );
          }
          // Short cooldown for switching to a different barcode immediately.
          await Future<void>.delayed(const Duration(milliseconds: 450));
          return;
        }
        if (_quickCountMode) {
          final openDetails = await _showQuickCountSheet(product);
          if (openDetails == true && mounted) {
            await _openProductDetailWithCameraPause(product.id!);
          }
          return;
        }
        await _openProductDetailWithCameraPause(product.id!);
        return;
      }

      // Not found -> vibrate warning and prompt "Add as New Product"
      await HapticFeedback.heavyImpact();
      await _showNotFoundSheet(barcode: code);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(friendlyError(e, 'Scan failed.'))),
        );
      }
    } finally {
      if (mounted) setState(() => _handlingScan = false);
    }
  }

  Future<void> _openProductDetailWithCameraPause(int productId) async {
    _cameraPausedForRoute = true;
    await _scannerController.stop();
    try {
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => ProductDetailScreen(productId: productId),
        ),
      );
    } finally {
      _cameraPausedForRoute = false;
      if (mounted && _mode == _ScanMode.barcode) {
        await _scannerController.start();
      }
    }
  }

  Future<bool?> _showQuickCountSheet(Product initialProduct) async {
    Uint8List? thumbBytes;
    if (initialProduct.photoFilename != null) {
      try {
        thumbBytes = await AppDatabase.instance
            .readProductPhotoBytes(initialProduct.photoFilename);
      } catch (_) {}
    }
    if (!mounted) return false;

    return showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      builder: (_) => _QuickCountSheet(
        initialProduct: initialProduct,
        thumbnailBytes: thumbBytes,
      ),
    );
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
        setState(() => _statusMessage =
            friendlyError(e, 'Could not access the camera or photo library.'));
      }
      return;
    }
    if (picked == null || !mounted) return;

    final Uint8List photoBytes;
    try {
      photoBytes = await picked.readAsBytes();
    } catch (e) {
      if (mounted) {
        setState(() =>
            _statusMessage = friendlyError(e, 'Could not read the photo.'));
      }
      return;
    }
    if (!mounted) return;

    setState(() {
      _matchingVisual = true;
      _visualMatches = const [];
      _matchThumbnails = const {};
      _statusMessage = 'Matching photo against your catalog...';
    });

    var shouldShowNotFound = false;
    try {
      final matches =
          await VisualMatcherService.instance.findMatchesBytes(photoBytes);
      final top = matches.isNotEmpty ? matches.first : null;
      await AppDatabase.instance.logScan(
        productId: top?.product.id,
        scanMode: 'visual',
        rawValue: top != null
            ? '${(top.similarity * 100).toStringAsFixed(0)}% match'
            : 'No visual match',
        matched: top != null,
      );

      final thumbs = <int, Uint8List?>{};
      for (final match in matches) {
        final id = match.product.id;
        if (id != null && match.product.photoFilename != null) {
          thumbs[id] = await AppDatabase.instance
              .readProductPhotoBytes(match.product.photoFilename);
        }
      }

      if (!mounted) return;

      if (matches.isNotEmpty) {
        await HapticFeedback.mediumImpact();
        setState(() {
          _visualMatches = matches;
          _matchThumbnails = thumbs;
          _statusMessage =
              'Found ${matches.length} possible match${matches.length == 1 ? '' : 'es'}';
        });
      } else {
        await HapticFeedback.heavyImpact();
        setState(() {
          _statusMessage = 'No matching product found in your inventory.';
        });
        shouldShowNotFound = true;
      }
    } catch (e) {
      if (mounted) {
        setState(() => _statusMessage =
            friendlyError(e, 'Visual scan failed. Please try another photo.'));
      }
    } finally {
      if (mounted) setState(() => _matchingVisual = false);
    }

    if (shouldShowNotFound && mounted) {
      await _showNotFoundSheet(photoBytes: photoBytes);
    }
  }

  Future<void> _showNotFoundSheet({
    String? barcode,
    Uint8List? photoBytes,
  }) async {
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
                  ? 'Barcode "$barcode" is not in your inventory yet.'
                  : 'No saved product matched this photo.',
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
              initialPhotoBytes: photoBytes,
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
        title: Text(widget.returnBarcodeOnly ? 'Scan Barcode' : 'Scanner'),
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
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
              child: Wrap(
                alignment: WrapAlignment.center,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 12,
                runSpacing: 8,
                children: [
                  SegmentedButton<_ScanMode>(
                    segments: const [
                      ButtonSegment(
                        value: _ScanMode.barcode,
                        icon: Icon(Icons.qr_code_scanner),
                        label: Text('Barcode / QR'),
                      ),
                      ButtonSegment(
                        value: _ScanMode.visual,
                        icon: Icon(Icons.camera_alt_outlined),
                        label: Text('Visual Scan'),
                      ),
                    ],
                    selected: {_mode},
                    onSelectionChanged: (next) async {
                      final mode = next.first;
                      if (mode == _mode) return;
                      setState(() => _mode = mode);
                      try {
                        if (mode == _ScanMode.barcode) {
                          await _scannerController.start();
                        } else {
                          await _scannerController.stop();
                        }
                      } catch (_) {
                        // Error state is surfaced via MobileScanner.errorBuilder.
                      }
                    },
                  ),
                  if (_mode == _ScanMode.barcode) ...[
                    FilterChip(
                      avatar: const Icon(Icons.calculate_outlined, size: 18),
                      label: const Text('Add to Calc'),
                      selected: _addToCalculatorMode,
                      onSelected: (v) => setState(() {
                        _addToCalculatorMode = v;
                        if (v) _quickCountMode = false;
                      }),
                    ),
                    FilterChip(
                      avatar: const Icon(Icons.exposure_plus_1, size: 18),
                      label: const Text('Quick Count'),
                      selected: _quickCountMode,
                      onSelected: (v) => setState(() {
                        _quickCountMode = v;
                        if (v) _addToCalculatorMode = false;
                      }),
                    ),
                  ],
                ],
              ),
            ),
          if (!widget.returnBarcodeOnly && _addToCalculatorMode)
            ListenableBuilder(
              listenable: Listenable.merge([
                ScanCartService.instance,
                AppSettingsService.instance,
              ]),
              builder: (context, _) {
                final cart = ScanCartService.instance;
                final totalText =
                    AppSettingsService.instance.formatCurrency(cart.total);
                return Material(
                  color: cs.primaryContainer,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.shopping_bag_outlined,
                          size: 18,
                          color: cs.onPrimaryContainer,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '${cart.totalItemCount} item${cart.totalItemCount == 1 ? '' : 's'} • $totalText',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              color: cs.onPrimaryContainer,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ),
                        if (cart.items.isNotEmpty)
                          TextButton(
                            onPressed: cart.clearAll,
                            child: const Text('Clear All'),
                          ),
                        if (widget.initialAddToCalculator)
                          FilledButton(
                            style: FilledButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                            ),
                            onPressed: () => Navigator.of(context).pop(),
                            child: const Text('Done'),
                          ),
                      ],
                    ),
                  ),
                );
              },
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
    return LayoutBuilder(
      builder: (context, constraints) {
        final boxW = (constraints.maxWidth * 0.78).clamp(200.0, 290.0);
        final boxH = (constraints.maxHeight * 0.34).clamp(140.0, 190.0);
        final scanWindow = Rect.fromCenter(
          center: Offset(constraints.maxWidth / 2, constraints.maxHeight / 2),
          width: boxW,
          height: boxH,
        );
        return MobileScanner(
          key: ValueKey(_scannerKey),
          controller: _scannerController,
          scanWindow: scanWindow,
          onDetect: _onBarcodeDetected,
          errorBuilder: (context, error, _) => _buildCameraErrorView(cs, error),
          overlayBuilder: (context, _) => Stack(
            fit: StackFit.expand,
            children: [
              Center(
                child: Container(
                  width: boxW,
                  height: boxH,
                  decoration: BoxDecoration(
                    border: Border.all(color: cs.primary, width: 3),
                    borderRadius: BorderRadius.circular(16),
                  ),
                ),
              ),
              Positioned(
                left: 24,
                right: 24,
                bottom: 24,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Flexible(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.72),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: const Text(
                          'Align barcode inside the box.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: Colors.white),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton.tonal(
                      style: FilledButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                      ),
                      onPressed: () async {
                        final next = !_zoomedIn;
                        try {
                          await _scannerController.setZoomScale(next ? 0.5 : 0.0);
                          if (mounted) setState(() => _zoomedIn = next);
                        } catch (_) {
                          // Device camera may not support zoom.
                        }
                      },
                      child: Text(_zoomedIn ? '2×' : '1×'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildCameraErrorView(ColorScheme cs, MobileScannerException error) {
    final (title, description, icon) = switch (error.errorCode) {
      MobileScannerErrorCode.permissionDenied => (
          'Camera Permission Needed',
          'Allow camera access in your device or browser settings to scan barcodes, then try again.',
          Icons.no_photography_outlined,
        ),
      MobileScannerErrorCode.unsupported => (
          'Live Camera Not Available',
          'This device or browser does not support live barcode scanning. You can still match items by photo.',
          Icons.videocam_off_outlined,
        ),
      _ => (
          'Camera Unavailable',
          error.errorDetails?.message ??
              'Make sure no other app is using the camera, then try again.',
          Icons.error_outline_rounded,
        ),
    };

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 56, color: cs.error),
              const SizedBox(height: 16),
              Text(
                title,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 8),
              Text(
                description,
                textAlign: TextAlign.center,
                style: Theme.of(context)
                    .textTheme
                    .bodyMedium
                    ?.copyWith(color: cs.onSurfaceVariant),
              ),
              const SizedBox(height: 24),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                alignment: WrapAlignment.center,
                children: [
                  FilledButton.icon(
                    onPressed: _retryCamera,
                    icon: const Icon(Icons.refresh),
                    label: const Text('Retry Camera'),
                  ),
                  if (!widget.returnBarcodeOnly)
                    OutlinedButton.icon(
                      onPressed: _switchToVisualMode,
                      icon: const Icon(Icons.camera_alt_outlined),
                      label: const Text('Switch to Visual Scan'),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildVisualView(ColorScheme cs) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!_matchingVisual && !_cameraPausedForRoute)
                LiveVisualScanner(
                  active: _mode == _ScanMode.visual &&
                      !_matchingVisual &&
                      !_cameraPausedForRoute,
                  onMatchesFound: (frameBytes, matches) async {
                  final thumbs = <int, Uint8List?>{};
                  for (final m in matches) {
                    final id = m.product.id;
                    if (id == null) continue;
                    thumbs[id] = await AppDatabase.instance
                        .readProductPhotoBytes(m.product.photoFilename);
                  }
                  if (!mounted || _mode != _ScanMode.visual) return;
                  await HapticFeedback.mediumImpact();
                  setState(() {
                    _visualMatches = matches;
                    _matchThumbnails = thumbs;
                    _statusMessage =
                        'Found ${matches.length} offline match${matches.length == 1 ? '' : 'es'}';
                  });
                },
              ),
              const SizedBox(height: 12),
              Text(
                'Point your camera at a product with a saved photo, or capture one manually below.',
                textAlign: TextAlign.center,
                style: Theme.of(context)
                    .textTheme
                    .bodySmall
                    ?.copyWith(color: cs.onSurfaceVariant),
              ),
              const SizedBox(height: 12),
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
                const SizedBox(height: 20),
                Text('Possible Matches',
                    style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 8),
                for (final match in _visualMatches) _buildMatchCard(cs, match),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMatchCard(ColorScheme cs, VisualMatch match) {
    final thumbBytes =
        match.product.id != null ? _matchThumbnails[match.product.id!] : null;
    final tt = Theme.of(context).textTheme;
    return ListenableBuilder(
      listenable: AppSettingsService.instance,
      builder: (context, _) {
        final priceText = AppSettingsService.instance
            .formatCurrency(match.product.retailPrice);
        return Card(
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () async {
              final id = match.product.id;
              if (id == null) return;
              setState(() => _cameraPausedForRoute = true);
              try {
                await Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => ProductDetailScreen(productId: id),
                  ),
                );
              } finally {
                if (mounted) {
                  setState(() => _cameraPausedForRoute = false);
                } else {
                  _cameraPausedForRoute = false;
                }
              }
              if (!mounted) return;
              await _refreshMatchedProduct(id);
            },
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: thumbBytes != null
                        ? Image.memory(
                            thumbBytes,
                            width: 68,
                            height: 68,
                            fit: BoxFit.cover,
                            cacheWidth: 204,
                            cacheHeight: 204,
                            gaplessPlayback: true,
                            errorBuilder: (_, __, ___) => _thumbPlaceholder(cs),
                          )
                        : _thumbPlaceholder(cs),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          match.product.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: tt.titleSmall
                              ?.copyWith(fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          priceText,
                          style: tt.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: cs.primary,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'SKU: ${match.product.sku} • Stock: ${match.product.quantity}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: tt.bodySmall
                              ?.copyWith(color: cs.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Chip(
                    label: Text(
                      match.similarity >= 0.90
                          ? 'Strong ${(match.similarity * 100).toStringAsFixed(0)}%'
                          : match.similarity >= 0.82
                              ? 'Good ${(match.similarity * 100).toStringAsFixed(0)}%'
                              : '${(match.similarity * 100).toStringAsFixed(0)}%',
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Future<void> _refreshMatchedProduct(int productId) async {
    try {
      final latest = await AppDatabase.instance.getProductById(productId);
      Uint8List? latestThumb;
      if (latest?.photoFilename != null) {
        try {
          latestThumb = await AppDatabase.instance
              .readProductPhotoBytes(latest!.photoFilename);
        } catch (_) {}
      }
      if (!mounted) return;
      setState(() {
        if (latest == null) {
          _visualMatches = _visualMatches
              .where((m) => m.product.id != productId)
              .toList();
          final nextThumbs = Map<int, Uint8List?>.from(_matchThumbnails)
            ..remove(productId);
          _matchThumbnails = nextThumbs;
        } else {
          _visualMatches = _visualMatches
              .map(
                (m) => m.product.id == productId
                    ? VisualMatch(product: latest, similarity: m.similarity)
                    : m,
              )
              .toList();
          _matchThumbnails = Map<int, Uint8List?>.from(_matchThumbnails)
            ..[productId] = latestThumb;
        }
      });
    } catch (_) {}
  }

  Widget _thumbPlaceholder(ColorScheme cs) {
    return Container(
      width: 68,
      height: 68,
      color: cs.surfaceContainerHighest,
      alignment: Alignment.center,
      child: Icon(
        Icons.inventory_2_outlined,
        size: 28,
        color: cs.onSurfaceVariant,
      ),
    );
  }
}

class _QuickCountSheet extends StatefulWidget {
  final Product initialProduct;
  final Uint8List? thumbnailBytes;

  const _QuickCountSheet({
    required this.initialProduct,
    required this.thumbnailBytes,
  });

  @override
  State<_QuickCountSheet> createState() => _QuickCountSheetState();
}

class _QuickCountSheetState extends State<_QuickCountSheet> {
  late Product _product;
  bool _adjusting = false;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _product = widget.initialProduct;
  }

  Future<void> _adjust(int delta) async {
    if (_adjusting || _product.id == null) return;
    if (delta < 0 && _product.quantity <= 0) return;

    setState(() {
      _adjusting = true;
      _errorText = null;
    });
    try {
      await HapticFeedback.lightImpact();
      final updated = await AppDatabase.instance.adjustStock(
        productId: _product.id!,
        delta: delta,
        type: delta > 0 ? StockMovementType.restock : StockMovementType.sale,
        note: 'Quick scan count',
      );
      if (!mounted) return;
      setState(() => _product = updated);
    } catch (e) {
      if (!mounted) return;
      setState(() => _errorText = friendlyError(e, 'Could not update stock.'));
    } finally {
      if (mounted) setState(() => _adjusting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return ListenableBuilder(
      listenable: AppSettingsService.instance,
      builder: (context, _) {
        final priceText =
            AppSettingsService.instance.formatCurrency(_product.retailPrice);
        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: SizedBox(
                  height: 160,
                  width: double.infinity,
                  child: widget.thumbnailBytes != null
                      ? Image.memory(
                          widget.thumbnailBytes!,
                          fit: BoxFit.cover,
                          cacheWidth: 720,
                          gaplessPlayback: true,
                          errorBuilder: (_, __, ___) => _placeholder(cs),
                        )
                      : _placeholder(cs),
                ),
              ),
              const SizedBox(height: 14),
              Text(
                _product.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: tt.titleMedium?.copyWith(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 4),
              Text(
                priceText,
                style: tt.headlineSmall?.copyWith(
                  fontSize: 24,
                  fontWeight: FontWeight.w700,
                  color: cs.primary,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(height: 2),
              Text(
                'SKU: ${_product.sku}',
                style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
              ),
              const SizedBox(height: 16),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    IconButton.filledTonal(
                      tooltip: 'Decrease stock',
                      onPressed: (_adjusting || _product.quantity <= 0)
                          ? null
                          : () => _adjust(-1),
                      icon: const Icon(Icons.remove),
                    ),
                    Column(
                      children: [
                        Text(
                          '${_product.quantity}',
                          style: tt.headlineSmall?.copyWith(
                            fontWeight: FontWeight.bold,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        Text(
                          'In stock',
                          style:
                              tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                        ),
                      ],
                    ),
                    IconButton.filledTonal(
                      tooltip: 'Increase stock',
                      onPressed: _adjusting ? null : () => _adjust(1),
                      icon: const Icon(Icons.add),
                    ),
                  ],
                ),
              ),
              if (_errorText != null) ...[
                const SizedBox(height: 10),
                Text(
                  _errorText!,
                  textAlign: TextAlign.center,
                  style: tt.bodySmall?.copyWith(color: cs.error),
                ),
              ],
              const SizedBox(height: 18),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => Navigator.of(context).pop(true),
                      icon: const Icon(Icons.open_in_new),
                      label: const Text('Details'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: () => Navigator.of(context).pop(false),
                      icon: const Icon(Icons.qr_code_scanner),
                      label: const Text('Next Scan'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _placeholder(ColorScheme cs) {
    return Container(
      height: 160,
      width: double.infinity,
      color: cs.surfaceContainerHighest,
      alignment: Alignment.center,
      child: Icon(
        Icons.inventory_2_outlined,
        size: 48,
        color: cs.onSurfaceVariant,
      ),
    );
  }
}
