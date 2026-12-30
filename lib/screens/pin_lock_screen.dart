import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../services/app_settings_service.dart';

class PinLockScreen extends StatefulWidget {
  final VoidCallback onUnlocked;

  const PinLockScreen({super.key, required this.onUnlocked});

  @override
  State<PinLockScreen> createState() => _PinLockScreenState();
}

class _PinLockScreenState extends State<PinLockScreen> {
  String _entered = '';
  String? _error;
  int _failedAttempts = 0;
  int _cooldownSeconds = 0;
  Timer? _cooldownTimer;

  bool get _isCoolingDown => _cooldownSeconds > 0;

  @override
  void dispose() {
    _cooldownTimer?.cancel();
    super.dispose();
  }

  void _startCooldown(int seconds) {
    _cooldownTimer?.cancel();
    setState(() {
      _cooldownSeconds = seconds;
      _error = 'Too many attempts. Try again in ${_cooldownSeconds}s';
    });
    _cooldownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      setState(() {
        _cooldownSeconds--;
        if (_cooldownSeconds <= 0) {
          timer.cancel();
          _error = null;
        } else {
          _error = 'Too many attempts. Try again in ${_cooldownSeconds}s';
        }
      });
    });
  }

  void _onDigit(String d) {
    if (_isCoolingDown || _entered.length >= 6) return;
    HapticFeedback.selectionClick();
    setState(() {
      _entered += d;
      _error = null;
    });
    if (_entered.length >= 4 &&
        AppSettingsService.instance.verifyPin(_entered)) {
      _failedAttempts = 0;
      HapticFeedback.mediumImpact();
      widget.onUnlocked();
    } else if (_entered.length == 6) {
      _onSubmit();
    }
  }

  void _onBackspace() {
    if (_isCoolingDown || _entered.isEmpty) return;
    setState(() {
      _entered = _entered.substring(0, _entered.length - 1);
      _error = null;
    });
  }

  void _onSubmit() {
    if (_isCoolingDown) return;
    if (AppSettingsService.instance.verifyPin(_entered)) {
      _failedAttempts = 0;
      HapticFeedback.mediumImpact();
      widget.onUnlocked();
    } else {
      HapticFeedback.heavyImpact();
      _failedAttempts++;
      setState(() {
        _entered = '';
        _error = 'Incorrect PIN';
      });
      if (_failedAttempts >= 5) {
        final shift = (_failedAttempts - 5).clamp(0, 4).toInt();
        final seconds = (5 * (1 << shift)).clamp(5, 60).toInt();
        _startCooldown(seconds);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return PopScope(
      canPop: false,
      child: Scaffold(
        body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.lock_outline_rounded, size: 52, color: cs.primary),
                const SizedBox(height: 16),
                Text(
                  'Enter Local PIN',
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                const SizedBox(height: 24),
                Semantics(
                  label: '${_entered.length} of 6 digits entered',
                  child: ExcludeSemantics(
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: List.generate(6, (i) {
                        final filled = i < _entered.length;
                        return Container(
                          margin: const EdgeInsets.symmetric(horizontal: 6),
                          width: 14,
                          height: 14,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: filled
                                ? cs.primary
                                : cs.surfaceContainerHighest,
                            border: Border.all(color: cs.outlineVariant),
                          ),
                        );
                      }),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  height: 20,
                  child: Semantics(
                    liveRegion: true,
                    child: _error != null
                        ? Text(_error!, style: TextStyle(color: cs.error))
                        : const SizedBox.shrink(),
                  ),
                ),
                const SizedBox(height: 24),
                for (final row in const [
                  ['1', '2', '3'],
                  ['4', '5', '6'],
                  ['7', '8', '9'],
                ])
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: row
                          .map(
                            (d) => SizedBox(
                              width: 72,
                              height: 56,
                              child: FilledButton.tonal(
                                onPressed:
                                    _isCoolingDown ? null : () => _onDigit(d),
                                child: Text(d,
                                    style: const TextStyle(
                                        fontSize: 22,
                                        fontWeight: FontWeight.w600)),
                              ),
                            ),
                          )
                          .toList(),
                    ),
                  ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    SizedBox(
                      width: 72,
                      height: 56,
                      child: IconButton(
                        tooltip: 'Backspace',
                        onPressed: _isCoolingDown ? null : _onBackspace,
                        icon: const Icon(Icons.backspace_outlined),
                      ),
                    ),
                    SizedBox(
                      width: 72,
                      height: 56,
                      child: FilledButton.tonal(
                        onPressed: _isCoolingDown ? null : () => _onDigit('0'),
                        child: const Text('0',
                            style: TextStyle(
                                fontSize: 22, fontWeight: FontWeight.w600)),
                      ),
                    ),
                    SizedBox(
                      width: 72,
                      height: 56,
                      child: IconButton.filled(
                        tooltip: 'Submit PIN',
                        onPressed: !_isCoolingDown && _entered.length >= 4
                            ? _onSubmit
                            : null,
                        icon: const Icon(Icons.check),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
      ),
    );
  }
}
