import 'dart:async';
import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:material_ui/material_ui.dart';

import '../models/models.dart';
import '../services/visual_matcher_service.dart';

/// Live viewfinder that periodically captures low-res frames and runs
/// offline visual matching so users can just point their camera at an item.
class LiveVisualScanner extends StatefulWidget {
  final bool active;
  final void Function(Uint8List frameBytes, List<VisualMatch> matches)
      onMatchesFound;

  const LiveVisualScanner({
    super.key,
    required this.active,
    required this.onMatchesFound,
  });

  @override
  State<LiveVisualScanner> createState() => _LiveVisualScannerState();
}

class _LiveVisualScannerState extends State<LiveVisualScanner>
    with WidgetsBindingObserver {
  CameraController? _controller;
  Timer? _scanTimer;
  bool _initializing = true;
  bool _capturing = false;
  bool _pausedByUser = false;
  String? _errorMessage;
  int? _lastCandidateId;
  int _stableHits = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_initCamera());
  }

  @override
  void didUpdateWidget(covariant LiveVisualScanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !oldWidget.active) {
      _startTimer();
    } else if (!widget.active && oldWidget.active) {
      _stopTimer();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.inactive) {
      _stopTimer();
    } else if (state == AppLifecycleState.resumed &&
        widget.active &&
        !_pausedByUser) {
      _startTimer();
    }
  }

  Future<void> _initCamera() async {
    try {
      final cameras = await availableCameras();
      if (cameras.isEmpty) {
        if (!mounted) return;
        setState(() {
          _initializing = false;
          _errorMessage = 'No camera detected on this device.';
        });
        return;
      }
      final preferred = cameras.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.back,
        orElse: () => cameras.first,
      );
      final controller = CameraController(
        preferred,
        ResolutionPreset.medium,
        enableAudio: false,
      );
      await controller.initialize();
      if (!mounted) {
        await controller.dispose();
        return;
      }
      setState(() {
        _controller = controller;
        _initializing = false;
        _errorMessage = null;
      });
      if (widget.active && !_pausedByUser) {
        _startTimer();
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _initializing = false;
        _errorMessage =
            'Live camera preview unavailable. Use Take Photo or From Gallery below.';
      });
    }
  }

  void _startTimer() {
    _stopTimer();
    if (_controller == null || !_controller!.value.isInitialized) return;
    _scanTimer = Timer.periodic(
      const Duration(milliseconds: 1800),
      (_) => unawaited(_scanFrame()),
    );
  }

  void _stopTimer() {
    _scanTimer?.cancel();
    _scanTimer = null;
  }

  Future<void> _scanFrame() async {
    final controller = _controller;
    if (!mounted ||
        !widget.active ||
        _pausedByUser ||
        _capturing ||
        controller == null ||
        !controller.value.isInitialized ||
        controller.value.isTakingPicture) {
      return;
    }

    _capturing = true;
    try {
      final shot = await controller.takePicture();
      final bytes = await shot.readAsBytes();
      if (!mounted || !widget.active || _pausedByUser) return;

      final matches =
          await VisualMatcherService.instance.findMatchesBytes(bytes);
      if (!mounted || !widget.active || _pausedByUser) return;
      if (matches.isEmpty || matches.first.similarity < 0.80) {
        _lastCandidateId = null;
        _stableHits = 0;
        return;
      }
      // Require 2 consecutive matching frames to eliminate false positives while moving.
      final topId = matches.first.product.id;
      if (topId != null && topId == _lastCandidateId) {
        _stableHits++;
      } else {
        _lastCandidateId = topId;
        _stableHits = 1;
      }
      if (_stableHits >= 2) {
        _stableHits = 0;
        widget.onMatchesFound(bytes, matches);
      }
    } catch (_) {
      // Skip transient frame errors silently so live scanning keeps running.
    } finally {
      _capturing = false;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stopTimer();
    final ctrl = _controller;
    _controller = null;
    if (ctrl != null) {
      unawaited(ctrl.dispose().catchError((_) {}));
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    if (_initializing) {
      return Container(
        height: 240,
        decoration: BoxDecoration(
          color: cs.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(16),
        ),
        child: const Center(child: CircularProgressIndicator()),
      );
    }
    if (_errorMessage != null ||
        _controller == null ||
        !_controller!.value.isInitialized) {
      return Container(
        height: 200,
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: cs.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: cs.outlineVariant),
        ),
        child: Center(
          child: Text(
            _errorMessage ?? 'Live camera preview unavailable.',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyMedium,
          ),
        ),
      );
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: SizedBox(
        height: 240,
        width: double.infinity,
        child: Stack(
          fit: StackFit.expand,
          children: [
            CameraPreview(_controller!),
            Center(
              child: Container(
                width: 170,
                height: 170,
                decoration: BoxDecoration(
                  border: Border.all(color: cs.primary, width: 2.5),
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
            ),
            Positioned(
              left: 10,
              right: 10,
              bottom: 10,
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.68),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      _pausedByUser
                          ? 'Live scan paused'
                          : 'Point camera at item…',
                      style: const TextStyle(color: Colors.white, fontSize: 12),
                    ),
                  ),
                  const Spacer(),
                  FilledButton.tonalIcon(
                    style: FilledButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                    ),
                    onPressed: () {
                      setState(() {
                        _pausedByUser = !_pausedByUser;
                        if (_pausedByUser) {
                          _stopTimer();
                        } else if (widget.active) {
                          _startTimer();
                        }
                      });
                    },
                    icon: Icon(
                      _pausedByUser ? Icons.play_arrow : Icons.pause,
                      size: 16,
                    ),
                    label: Text(_pausedByUser ? 'Resume' : 'Pause'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
