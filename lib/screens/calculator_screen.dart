import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../services/app_settings_service.dart';
import '../services/scan_cart_service.dart';
import 'scanner_screen.dart';

/// Pure-Dart stateful calculator engine (also unit-tested).
class CalculatorEngine {
  String _display = '0';
  String _expression = '';
  double? _accumulator;
  String? _pendingOp;
  bool _resetOnNextDigit = false;
  bool _hasError = false;

  String get display => _display;
  String get expression => _expression;
  bool get hasError => _hasError;

  void inputDigit(String digit) {
    if (_hasError || _resetOnNextDigit) {
      _display = digit == '.' ? '0.' : digit;
      _resetOnNextDigit = false;
      _hasError = false;
      return;
    }
    if (digit == '.') {
      if (!_display.contains('.')) _display += '.';
      return;
    }
    if (_display == '0') {
      _display = digit;
    } else if (_display == '-0') {
      _display = '-$digit';
    } else if (_display.length < 15) {
      _display += digit;
    }
  }

  void backspace() {
    if (_hasError) {
      clear();
      return;
    }
    if (_resetOnNextDigit) return;
    if (_display.length <= 1 || (_display.length == 2 && _display.startsWith('-'))) {
      _display = '0';
    } else {
      _display = _display.substring(0, _display.length - 1);
    }
  }

  void toggleSign() {
    if (_hasError || _display == '0') return;
    _display = _display.startsWith('-') ? _display.substring(1) : '-$_display';
  }

  void percent() {
    if (_hasError) return;
    final current = double.tryParse(_display) ?? 0;
    final next = (_accumulator != null && (_pendingOp == '+' || _pendingOp == '−'))
        ? _accumulator! * (current / 100.0)
        : current / 100.0;
    _display = _formatNumber(next);
    _resetOnNextDigit = true;
  }

  void inputOperator(String op) {
    if (_hasError) return;
    final current = double.tryParse(_display) ?? 0;
    if (_accumulator != null && _pendingOp != null && !_resetOnNextDigit) {
      final result = _compute(_accumulator!, current, _pendingOp!);
      if (result == null) {
        _setError();
        return;
      }
      _accumulator = result;
      _display = _formatNumber(result);
    } else {
      _accumulator = current;
    }
    _pendingOp = op;
    _expression = '${_formatNumber(_accumulator!)} $op';
    _resetOnNextDigit = true;
  }

  void equals() {
    if (_hasError || _accumulator == null || _pendingOp == null) return;
    final right = double.tryParse(_display) ?? 0;
    final left = _accumulator!;
    final op = _pendingOp!;
    final result = _compute(left, right, op);
    if (result == null) {
      _setError();
      return;
    }
    _expression = '${_formatNumber(left)} $op ${_formatNumber(right)} =';
    _display = _formatNumber(result);
    _accumulator = null;
    _pendingOp = null;
    _resetOnNextDigit = true;
  }

  void clear() {
    _display = '0';
    _expression = '';
    _accumulator = null;
    _pendingOp = null;
    _resetOnNextDigit = false;
    _hasError = false;
  }

  double? _compute(double a, double b, String op) {
    final res = switch (op) {
      '+' => a + b,
      '−' => a - b,
      '×' => a * b,
      '÷' => b == 0 ? double.nan : a / b,
      _ => b,
    };
    return res.isFinite ? res : null;
  }

  void _setError() {
    _display = "Can't divide by 0";
    _expression = '';
    _accumulator = null;
    _pendingOp = null;
    _resetOnNextDigit = true;
    _hasError = true;
  }

  static String _formatNumber(double value) {
    if (!value.isFinite) return '0';
    if (value == value.roundToDouble() && value.abs() < 1e15) {
      return value.toInt().toString();
    }
    final fixed = value.toStringAsFixed(8);
    return fixed.replaceFirst(RegExp(r'\.?0+$'), '');
  }
}

class CalculatorScreen extends StatefulWidget {
  final bool showAppBar;

  const CalculatorScreen({super.key, this.showAppBar = true});

  @override
  State<CalculatorScreen> createState() => _CalculatorScreenState();
}

class _CalculatorScreenState extends State<CalculatorScreen> {
  final _engine = CalculatorEngine();
  bool _manualMode = false;
  OverlayEntry? _undoOverlay;
  Timer? _undoTimer;

  @override
  void dispose() {
    _dismissUndoToast();
    super.dispose();
  }

  void _dismissUndoToast() {
    _undoTimer?.cancel();
    _undoTimer = null;
    _undoOverlay?.remove();
    _undoOverlay = null;
  }

  void _showTopUndoToast(ScannedCartItem removed) {
    _dismissUndoToast();
    final overlay = Overlay.maybeOf(context);
    if (overlay == null) return;

    final entry = OverlayEntry(
      builder: (ctx) {
        final cs = Theme.of(ctx).colorScheme;
        return Positioned(
          top: MediaQuery.of(ctx).padding.top + 12,
          left: 16,
          right: 16,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 360),
              child: Material(
                color: cs.surfaceContainerHigh,
                elevation: 4,
                shadowColor: Colors.black.withValues(alpha: 0.25),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                  side: BorderSide(color: cs.outlineVariant),
                ),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 6, 8, 6),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.delete_outline,
                        size: 18,
                        color: cs.onSurfaceVariant,
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          'Removed ${removed.name}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(ctx).textTheme.bodyMedium?.copyWith(
                                color: cs.onSurface,
                              ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      TextButton(
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                        ),
                        onPressed: () {
                          ScanCartService.instance.restoreItem(removed);
                          _dismissUndoToast();
                        },
                        child: const Text('Undo'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );

    _undoOverlay = entry;
    overlay.insert(entry);
    _undoTimer = Timer(const Duration(seconds: 3), _dismissUndoToast);
  }

  void _press(VoidCallback action, {bool seedFromCart = false}) {
    setState(() {
      if (!_manualMode && ScanCartService.instance.items.isNotEmpty) {
        _engine.clear();
        if (seedFromCart) {
          _engine.inputDigit(
            CalculatorEngine._formatNumber(ScanCartService.instance.total),
          );
        }
        _manualMode = true;
      }
      action();
    });
  }

  void _clearAll() {
    ScanCartService.instance.clearAll();
    setState(() {
      _engine.clear();
      _manualMode = false;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Cleared scanned items and reset total to 0.00'),
        duration: Duration(seconds: 2),
      ),
    );
  }

  Future<void> _openScannerForCalc() async {
    setState(() => _manualMode = false);
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => const ScannerScreen(initialAddToCalculator: true),
      ),
    );
    if (!mounted) return;
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final cart = ScanCartService.instance;
    final settings = AppSettingsService.instance;
    final body = ListenableBuilder(
      listenable: Listenable.merge([cart, settings]),
      builder: (context, _) {
        final symbol = settings.currencySymbol.trim();
        final hasItems = cart.items.isNotEmpty;
        final displayText = (!hasItems || _manualMode)
            ? (_engine.hasError ? _engine.display : '$symbol ${_engine.display}')
            : settings.formatCurrency(cart.total);

        return SafeArea(
          top: widget.showAppBar,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Column(
                children: [
                  // Action bar: Scan Item + Clear All
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                    child: Row(
                      children: [
                        Expanded(
                          child: FilledButton.icon(
                            onPressed: _openScannerForCalc,
                            icon: const Icon(Icons.qr_code_scanner),
                            label: const Text('Scan to Add'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        OutlinedButton.icon(
                          onPressed: (hasItems || _engine.display != '0')
                              ? _clearAll
                              : null,
                          icon: const Icon(Icons.delete_sweep_outlined),
                          label: const Text('Clear All'),
                        ),
                      ],
                    ),
                  ),

                  // Scanned items scrollable list
                  Expanded(
                    flex: hasItems ? 3 : 1,
                    child: hasItems
                        ? Card(
                            margin: const EdgeInsets.fromLTRB(12, 6, 12, 4),
                            clipBehavior: Clip.antiAlias,
                            child: Column(
                              children: [
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 6,
                                  ),
                                  child: Row(
                                    children: [
                                      Text(
                                        'Scanned Items (${cart.totalItemCount})',
                                        style: Theme.of(context)
                                            .textTheme
                                            .labelLarge,
                                      ),
                                      const Spacer(),
                                      if (_manualMode)
                                        TextButton(
                                          style: TextButton.styleFrom(
                                            visualDensity:
                                                VisualDensity.compact,
                                          ),
                                          onPressed: () => setState(
                                            () => _manualMode = false,
                                          ),
                                          child: const Text('Show Total'),
                                        ),
                                    ],
                                  ),
                                ),
                                const Divider(height: 1),
                                Expanded(
                                  child: ListView.separated(
                                    itemCount: cart.items.length,
                                    separatorBuilder: (_, __) =>
                                        const Divider(height: 1),
                                    itemBuilder: (context, i) {
                                      final item = cart.items[i];
                                      void removeWithUndo() {
                                        final removed =
                                            cart.removeItem(item.key);
                                        if (removed == null || !mounted) return;
                                        _showTopUndoToast(removed);
                                      }

                                      return Dismissible(
                                        key: ValueKey(item.key),
                                        direction: DismissDirection.endToStart,
                                        background: Container(
                                          color: cs.errorContainer,
                                          alignment: Alignment.centerRight,
                                          padding: const EdgeInsets.only(
                                            right: 16,
                                          ),
                                          child: Icon(
                                            Icons.delete_outline,
                                            color: cs.onErrorContainer,
                                          ),
                                        ),
                                        onDismissed: (_) => removeWithUndo(),
                                        child: ListTile(
                                          dense: true,
                                          contentPadding:
                                              const EdgeInsets.fromLTRB(
                                            12,
                                            2,
                                            4,
                                            2,
                                          ),
                                          title: Text(
                                            item.name,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                          subtitle: Text(
                                            '${settings.formatCurrency(item.unitPrice)} × ${item.quantity} = ${settings.formatCurrency(item.lineTotal)}',
                                            style: const TextStyle(
                                              fontFeatures: [
                                                FontFeature.tabularFigures(),
                                              ],
                                            ),
                                          ),
                                          trailing: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              IconButton(
                                                tooltip: 'Decrease quantity',
                                                iconSize: 20,
                                                visualDensity:
                                                    VisualDensity.compact,
                                                icon: const Icon(
                                                  Icons.remove_circle_outline,
                                                ),
                                                onPressed: () => cart
                                                    .decrementItem(item.key),
                                              ),
                                              Text(
                                                '${item.quantity}',
                                                style: const TextStyle(
                                                  fontWeight: FontWeight.bold,
                                                  fontFeatures: [
                                                    FontFeature
                                                        .tabularFigures(),
                                                  ],
                                                ),
                                              ),
                                              IconButton(
                                                tooltip: 'Increase quantity',
                                                iconSize: 20,
                                                visualDensity:
                                                    VisualDensity.compact,
                                                icon: const Icon(
                                                  Icons.add_circle_outline,
                                                ),
                                                onPressed: () => cart
                                                    .incrementItem(item.key),
                                              ),
                                              IconButton(
                                                tooltip: 'Remove item',
                                                iconSize: 20,
                                                visualDensity:
                                                    VisualDensity.compact,
                                                icon: Icon(
                                                  Icons.delete_outline,
                                                  color: cs.error,
                                                ),
                                                onPressed: removeWithUndo,
                                              ),
                                            ],
                                          ),
                                        ),
                                      );
                                    },
                                  ),
                                ),
                              ],
                            ),
                          )
                        : Center(
                            child: Text(
                              'Tap "Scan to Add" to auto-sum products here',
                              style: Theme.of(context)
                                  .textTheme
                                  .bodySmall
                                  ?.copyWith(color: cs.onSurfaceVariant),
                            ),
                          ),
                  ),

                  // Display readout
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 8,
                    ),
                    alignment: Alignment.bottomRight,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.end,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        if (_manualMode && _engine.expression.isNotEmpty)
                          Text(
                            _engine.expression,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context)
                                .textTheme
                                .titleSmall
                                ?.copyWith(
                                  color: cs.onSurfaceVariant,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                          )
                        else if (hasItems && !_manualMode)
                          Text(
                            'Total (${cart.totalItemCount} item${cart.totalItemCount == 1 ? '' : 's'})',
                            style: Theme.of(context)
                                .textTheme
                                .labelMedium
                                ?.copyWith(color: cs.onSurfaceVariant),
                          ),
                        const SizedBox(height: 2),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerRight,
                          child: Text(
                            displayText,
                            style: Theme.of(context)
                                .textTheme
                                .displaySmall
                                ?.copyWith(
                                  fontWeight: FontWeight.bold,
                                  color: _engine.hasError && _manualMode
                                      ? cs.error
                                      : cs.primary,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const Divider(height: 1),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                    child: Column(
                      children: [
                        _row([
                          _btn('C', () => _press(_engine.clear),
                              bg: cs.errorContainer, fg: cs.onErrorContainer),
                          _btn('⌫', () => _press(_engine.backspace, seedFromCart: true),
                              bg: cs.surfaceContainerHighest),
                          _btn('%', () => _press(_engine.percent, seedFromCart: true),
                              bg: cs.surfaceContainerHighest),
                          _btn(
                              '÷',
                              () => _press(() => _engine.inputOperator('÷'),
                                  seedFromCart: true),
                              bg: cs.primaryContainer,
                              fg: cs.onPrimaryContainer),
                        ]),
                        _row([
                          _btn('7', () => _press(() => _engine.inputDigit('7'))),
                          _btn('8', () => _press(() => _engine.inputDigit('8'))),
                          _btn('9', () => _press(() => _engine.inputDigit('9'))),
                          _btn(
                              '×',
                              () => _press(() => _engine.inputOperator('×'),
                                  seedFromCart: true),
                              bg: cs.primaryContainer,
                              fg: cs.onPrimaryContainer),
                        ]),
                        _row([
                          _btn('4', () => _press(() => _engine.inputDigit('4'))),
                          _btn('5', () => _press(() => _engine.inputDigit('5'))),
                          _btn('6', () => _press(() => _engine.inputDigit('6'))),
                          _btn(
                              '−',
                              () => _press(() => _engine.inputOperator('−'),
                                  seedFromCart: true),
                              bg: cs.primaryContainer,
                              fg: cs.onPrimaryContainer),
                        ]),
                        _row([
                          _btn('1', () => _press(() => _engine.inputDigit('1'))),
                          _btn('2', () => _press(() => _engine.inputDigit('2'))),
                          _btn('3', () => _press(() => _engine.inputDigit('3'))),
                          _btn(
                              '+',
                              () => _press(() => _engine.inputOperator('+'),
                                  seedFromCart: true),
                              bg: cs.primaryContainer,
                              fg: cs.onPrimaryContainer),
                        ]),
                        _row([
                          _btn('±', () => _press(_engine.toggleSign, seedFromCart: true)),
                          _btn('0', () => _press(() => _engine.inputDigit('0'))),
                          _btn('.', () => _press(() => _engine.inputDigit('.'))),
                          _btn('=', () => _press(_engine.equals, seedFromCart: true),
                              bg: cs.primary, fg: cs.onPrimary),
                        ]),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
    if (!widget.showAppBar) return body;
    return Scaffold(
      appBar: AppBar(title: const Text('Calculator')),
      body: body,
    );
  }

  Widget _row(List<Widget> children) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(
          children: [
            for (var i = 0; i < children.length; i++) ...[
              if (i > 0) const SizedBox(width: 8),
              Expanded(child: children[i]),
            ],
          ],
        ),
      );

  Widget _btn(String label, VoidCallback onTap, {Color? bg, Color? fg}) {
    final cs = Theme.of(context).colorScheme;
    return SizedBox(
      height: 50,
      child: FilledButton(
        style: FilledButton.styleFrom(
          backgroundColor: bg ?? cs.surfaceContainerLow,
          foregroundColor: fg ?? cs.onSurface,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          textStyle: const TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w600,
          ),
        ),
        onPressed: onTap,
        child: Text(label),
      ),
    );
  }
}
