import 'package:material_ui/material_ui.dart';

import '../services/app_settings_service.dart';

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
  const CalculatorScreen({super.key});

  @override
  State<CalculatorScreen> createState() => _CalculatorScreenState();
}

class _CalculatorScreenState extends State<CalculatorScreen> {
  final _engine = CalculatorEngine();

  void _press(VoidCallback action) {
    setState(action);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final symbol = AppSettingsService.instance.currencySymbol.trim();
    return Scaffold(
      appBar: AppBar(title: const Text('Calculator')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(
              children: [
                Expanded(
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 16,
                    ),
                    alignment: Alignment.bottomRight,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.end,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        if (_engine.expression.isNotEmpty)
                          Text(
                            _engine.expression,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context)
                                .textTheme
                                .titleMedium
                                ?.copyWith(
                                  color: cs.onSurfaceVariant,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                          ),
                        const SizedBox(height: 8),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerRight,
                          child: Text(
                            _engine.hasError
                                ? _engine.display
                                : '$symbol ${_engine.display}',
                            style: Theme.of(context)
                                .textTheme
                                .displayMedium
                                ?.copyWith(
                                  fontWeight: FontWeight.bold,
                                  color: _engine.hasError
                                      ? cs.error
                                      : cs.onSurface,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    children: [
                      _row([
                        _btn('C', () => _press(_engine.clear),
                            bg: cs.errorContainer, fg: cs.onErrorContainer),
                        _btn('⌫', () => _press(_engine.backspace),
                            bg: cs.surfaceContainerHighest),
                        _btn('%', () => _press(_engine.percent),
                            bg: cs.surfaceContainerHighest),
                        _btn('÷', () => _press(() => _engine.inputOperator('÷')),
                            bg: cs.primaryContainer, fg: cs.onPrimaryContainer),
                      ]),
                      _row([
                        _btn('7', () => _press(() => _engine.inputDigit('7'))),
                        _btn('8', () => _press(() => _engine.inputDigit('8'))),
                        _btn('9', () => _press(() => _engine.inputDigit('9'))),
                        _btn('×', () => _press(() => _engine.inputOperator('×')),
                            bg: cs.primaryContainer, fg: cs.onPrimaryContainer),
                      ]),
                      _row([
                        _btn('4', () => _press(() => _engine.inputDigit('4'))),
                        _btn('5', () => _press(() => _engine.inputDigit('5'))),
                        _btn('6', () => _press(() => _engine.inputDigit('6'))),
                        _btn('−', () => _press(() => _engine.inputOperator('−')),
                            bg: cs.primaryContainer, fg: cs.onPrimaryContainer),
                      ]),
                      _row([
                        _btn('1', () => _press(() => _engine.inputDigit('1'))),
                        _btn('2', () => _press(() => _engine.inputDigit('2'))),
                        _btn('3', () => _press(() => _engine.inputDigit('3'))),
                        _btn('+', () => _press(() => _engine.inputOperator('+')),
                            bg: cs.primaryContainer, fg: cs.onPrimaryContainer),
                      ]),
                      _row([
                        _btn('±', () => _press(_engine.toggleSign)),
                        _btn('0', () => _press(() => _engine.inputDigit('0'))),
                        _btn('.', () => _press(() => _engine.inputDigit('.'))),
                        _btn('=', () => _press(_engine.equals),
                            bg: cs.primary, fg: cs.onPrimary),
                      ]),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _row(List<Widget> children) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Row(
          children: [
            for (var i = 0; i < children.length; i++) ...[
              if (i > 0) const SizedBox(width: 10),
              Expanded(child: children[i]),
            ],
          ],
        ),
      );

  Widget _btn(String label, VoidCallback onTap, {Color? bg, Color? fg}) {
    final cs = Theme.of(context).colorScheme;
    return SizedBox(
      height: 60,
      child: FilledButton(
        style: FilledButton.styleFrom(
          backgroundColor: bg ?? cs.surfaceContainerLow,
          foregroundColor: fg ?? cs.onSurface,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          textStyle: const TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w600,
          ),
        ),
        onPressed: onTap,
        child: Text(label),
      ),
    );
  }
}
