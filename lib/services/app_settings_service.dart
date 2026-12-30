import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

class AppCurrency {
  final String code;
  final String symbol;
  final String name;
  final int decimalDigits;

  const AppCurrency({
    required this.code,
    required this.symbol,
    required this.name,
    this.decimalDigits = 2,
  });
}

const int _defaultPinIterations = 10000;

/// Iterated salted HMAC-SHA256 PIN derivation helper (also unit-tested).
String hashPin(String pin, String salt, {int iterations = _defaultPinIterations}) {
  final hmac = Hmac(sha256, utf8.encode(salt));
  var digest = hmac.convert(utf8.encode('$salt:$pin')).bytes;
  for (var i = 1; i < iterations; i++) {
    digest = hmac.convert(digest).bytes;
  }
  return base64UrlEncode(digest);
}

bool _constantTimeEquals(String a, String b) {
  final aUnits = a.codeUnits;
  final bUnits = b.codeUnits;
  var diff = aUnits.length ^ bUnits.length;
  final len = aUnits.length < bUnits.length ? aUnits.length : bUnits.length;
  for (var i = 0; i < len; i++) {
    diff |= aUnits[i] ^ bUnits[i];
  }
  return diff == 0;
}

String generateSalt([int length = 16]) {
  final rng = Random.secure();
  final bytes = List<int>.generate(length, (_) => rng.nextInt(256));
  return base64UrlEncode(bytes);
}

class AppSettingsService extends ChangeNotifier {
  AppSettingsService._();
  static final AppSettingsService instance = AppSettingsService._();

  static const _themeKey = 'theme_mode';
  static const _currencyKey = 'currency_code';
  static const _pinRecordKey = 'pin_record';
  static const _legacyPinHashKey = 'pin_hash';
  static const _legacyPinSaltKey = 'pin_salt';

  static const List<AppCurrency> supportedCurrencies = [
    AppCurrency(code: 'USD', symbol: '\$', name: 'US Dollar'),
    AppCurrency(code: 'PHP', symbol: '₱', name: 'Philippine Peso'),
    AppCurrency(code: 'EUR', symbol: '€', name: 'Euro'),
    AppCurrency(code: 'GBP', symbol: '£', name: 'British Pound'),
    AppCurrency(code: 'JPY', symbol: '¥', name: 'Japanese Yen', decimalDigits: 0),
    AppCurrency(code: 'CAD', symbol: 'CA\$', name: 'Canadian Dollar'),
    AppCurrency(code: 'AUD', symbol: 'A\$', name: 'Australian Dollar'),
    AppCurrency(code: 'SGD', symbol: 'S\$', name: 'Singapore Dollar'),
    AppCurrency(code: 'INR', symbol: '₹', name: 'Indian Rupee'),
    AppCurrency(code: 'KRW', symbol: '₩', name: 'South Korean Won', decimalDigits: 0),
    AppCurrency(code: 'CNY', symbol: '¥', name: 'Chinese Yuan'),
    AppCurrency(code: 'MYR', symbol: 'RM', name: 'Malaysian Ringgit'),
    AppCurrency(code: 'IDR', symbol: 'Rp', name: 'Indonesian Rupiah', decimalDigits: 0),
    AppCurrency(code: 'THB', symbol: '฿', name: 'Thai Baht'),
    AppCurrency(code: 'VND', symbol: '₫', name: 'Vietnamese Dong', decimalDigits: 0),
    AppCurrency(code: 'AED', symbol: 'AED ', name: 'UAE Dirham'),
  ];

  ThemeMode _themeMode = ThemeMode.system;
  String _currencyCode = 'USD';
  String? _pinHash;
  String? _pinSalt;

  ThemeMode get themeMode => _themeMode;
  String get currencyCode => _currencyCode;
  AppCurrency get currency => supportedCurrencies.firstWhere(
        (c) => c.code == _currencyCode,
        orElse: () => supportedCurrencies.first,
      );
  String get currencySymbol => currency.symbol;
  bool get isPinEnabled => _pinHash != null && _pinSalt != null;

  String formatCurrency(double amount) {
    final safe = amount.isFinite ? amount : 0.0;
    final c = currency;
    return NumberFormat.currency(
      symbol: c.symbol,
      decimalDigits: c.decimalDigits,
    ).format(safe);
  }

  String formatCompactCurrency(double amount) {
    final safe = amount.isFinite ? amount : 0.0;
    final c = currency;
    return NumberFormat.compactCurrency(
      symbol: c.symbol,
      decimalDigits: c.decimalDigits == 0 ? 0 : 1,
    ).format(safe);
  }

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    final savedTheme = prefs.getString(_themeKey);
    _themeMode = switch (savedTheme) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    };
    final savedCurrency = prefs.getString(_currencyKey)?.trim().toUpperCase();
    _currencyCode = (savedCurrency != null &&
            supportedCurrencies.any((c) => c.code == savedCurrency))
        ? savedCurrency
        : 'USD';

    final record = prefs.getString(_pinRecordKey);
    if (record != null) {
      final sep = record.indexOf(':');
      if (sep > 0 && sep < record.length - 1) {
        _pinSalt = record.substring(0, sep);
        _pinHash = record.substring(sep + 1);
      } else {
        _pinSalt = null;
        _pinHash = null;
      }
    } else {
      _pinSalt = null;
      _pinHash = null;
    }
    notifyListeners();
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    _themeMode = mode;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_themeKey, mode.name);
  }

  Future<void> setCurrencyCode(String code) async {
    final normalized = code.trim().toUpperCase();
    if (!supportedCurrencies.any((c) => c.code == normalized)) {
      throw ArgumentError.value(code, 'code', 'Unsupported currency code');
    }
    final prefs = await SharedPreferences.getInstance();
    final ok = await prefs.setString(_currencyKey, normalized);
    if (!ok) {
      throw StateError('Failed to save currency preference.');
    }
    _currencyCode = normalized;
    notifyListeners();
  }

  Future<void> setPin(String pin) async {
    final salt = generateSalt();
    final digest = hashPin(pin, salt);
    final prefs = await SharedPreferences.getInstance();
    // Persist salt and digest atomically in a single key before mutating memory.
    await prefs.setString(_pinRecordKey, '$salt:$digest');
    await prefs.remove(_legacyPinSaltKey);
    await prefs.remove(_legacyPinHashKey);
    _pinSalt = salt;
    _pinHash = digest;
    notifyListeners();
  }

  Future<void> clearPin() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_pinRecordKey);
    await prefs.remove(_legacyPinSaltKey);
    await prefs.remove(_legacyPinHashKey);
    _pinSalt = null;
    _pinHash = null;
    notifyListeners();
  }

  bool verifyPin(String candidate) {
    if (_pinHash == null || _pinSalt == null) return true;
    return _constantTimeEquals(hashPin(candidate, _pinSalt!), _pinHash!);
  }
}
