import 'dart:math' as math;

import '../models/money.dart';

/// Convenience formatting helpers backed strictly by integer [Money] (paise).
class IndianCurrency {
  static String formatPaise(
    int paise, {
    String symbol = '₹',
    bool indianGrouping = true,
    bool showDecimals = true,
    bool showSign = false,
  }) =>
      Money.paise(paise).format(
        symbol: symbol,
        indianGrouping: indianGrouping,
        showDecimals: showDecimals,
        showSign: showSign,
      );

  static String formatMoney(
    Money amount, {
    String symbol = '₹',
    bool indianGrouping = true,
    bool showDecimals = true,
    bool showSign = false,
  }) =>
      amount.format(
        symbol: symbol,
        indianGrouping: indianGrouping,
        showDecimals: showDecimals,
        showSign: showSign,
      );

  static String formatCompactPaise(
    int paise, {
    String symbol = '₹',
    bool indianGrouping = true,
  }) =>
      Money.paise(paise).formatCompact(
        symbol: symbol,
        indianGrouping: indianGrouping,
      );

  static String toIndianWordsPaise(int paise) => Money.paise(paise).toIndianWords();

  /// Evaluates password strength score (0..4) for Vault creation.
  static int passwordStrength(String password) {
    if (password.isEmpty) return 0;
    var score = 0;
    if (password.length >= 8) score++;
    if (password.length >= 12) score++;
    if (RegExp(r'[A-Z]').hasMatch(password) &&
        RegExp(r'[a-z]').hasMatch(password)) {
      score++;
    }
    if (RegExp(r'[0-9]').hasMatch(password) ||
        RegExp(r'[^A-Za-z0-9]').hasMatch(password)) {
      score++;
    }
    return math.min(4, score);
  }
}
