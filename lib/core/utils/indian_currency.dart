import 'dart:math' as math;

/// Precision Indian numbering formatter (₹12,45,800.00), compact Lakhs/Crores,
/// and Indian Rupees amount-in-words converter for Tax Invoices & Statements.
class IndianCurrency {
  static String format(
    double amount, {
    String symbol = '₹',
    bool indianGrouping = true,
    bool showDecimals = true,
    bool showSign = false,
  }) {
    final isNegative = amount < -0.004;
    final absVal = amount.abs();
    final fixed = showDecimals
        ? absVal.toStringAsFixed(2)
        : absVal.round().toString();
    final parts = fixed.split('.');
    final intPart = parts[0];
    final decPart = parts.length > 1 ? '.${parts[1]}' : '';

    final grouped = indianGrouping
        ? _groupIndian(intPart)
        : _groupInternational(intPart);

    final sign = isNegative
        ? '-'
        : (showSign && absVal > 0.004 ? '+' : '');
    return '$sign$symbol$grouped$decPart';
  }

  static String formatCompact(
    double amount, {
    String symbol = '₹',
    bool indianGrouping = true,
  }) {
    final isNeg = amount < -0.004;
    final abs = amount.abs();
    final sign = isNeg ? '-' : '';
    if (!indianGrouping) {
      if (abs >= 1e9) return '$sign$symbol${(abs / 1e9).toStringAsFixed(2)}B';
      if (abs >= 1e6) return '$sign$symbol${(abs / 1e6).toStringAsFixed(2)}M';
      if (abs >= 1e3) return '$sign$symbol${(abs / 1e3).toStringAsFixed(1)}K';
      return format(amount, symbol: symbol, indianGrouping: false);
    }
    if (abs >= 1e7) {
      return '$sign$symbol${(abs / 1e7).toStringAsFixed(2)} Cr';
    }
    if (abs >= 1e5) {
      return '$sign$symbol${(abs / 1e5).toStringAsFixed(2)} L';
    }
    if (abs >= 1e3) {
      return '$sign$symbol${_groupIndian(abs.round().toString())}';
    }
    return format(amount, symbol: symbol, showDecimals: abs % 1 != 0);
  }

  static String _groupIndian(String digits) {
    if (digits.length <= 3) return digits;
    final lastThree = digits.substring(digits.length - 3);
    var remaining = digits.substring(0, digits.length - 3);
    final groups = <String>[];
    while (remaining.length > 2) {
      groups.insert(0, remaining.substring(remaining.length - 2));
      remaining = remaining.substring(0, remaining.length - 2);
    }
    if (remaining.isNotEmpty) {
      groups.insert(0, remaining);
    }
    return '${groups.join(',')},$lastThree';
  }

  static String _groupInternational(String digits) {
    final buf = StringBuffer();
    for (var i = 0; i < digits.length; i++) {
      final posFromEnd = digits.length - i;
      if (i > 0 && posFromEnd % 3 == 0) buf.write(',');
      buf.write(digits[i]);
    }
    return buf.toString();
  }

  /// Rounds monetary values cleanly to 2 decimal places (paise precision).
  static double roundMoney(double value) {
    return (value * 100).roundToDouble() / 100.0;
  }

  /// Converts an INR amount into Indian legal invoice words, e.g.:
  /// 124580.50 -> "Rupees One Lakh Twenty Four Thousand Five Hundred Eighty and Fifty Paise Only"
  static String toIndianWords(double amount) {
    final abs = amount.abs();
    final rupees = abs.floor();
    final paise = ((abs - rupees) * 100).round();

    if (rupees == 0 && paise == 0) return 'Rupees Zero Only';

    final rupeeWords = rupees > 0 ? _intToIndianWords(rupees) : '';
    final paiseWords = paise > 0 ? _intToIndianWords(paise) : '';

    if (rupeeWords.isNotEmpty && paiseWords.isNotEmpty) {
      return 'Rupees $rupeeWords and $paiseWords Paise Only';
    }
    if (rupeeWords.isNotEmpty) {
      return 'Rupees $rupeeWords Only';
    }
    return '$paiseWords Paise Only';
  }

  static const _ones = [
    '',
    'One',
    'Two',
    'Three',
    'Four',
    'Five',
    'Six',
    'Seven',
    'Eight',
    'Nine',
    'Ten',
    'Eleven',
    'Twelve',
    'Thirteen',
    'Fourteen',
    'Fifteen',
    'Sixteen',
    'Seventeen',
    'Eighteen',
    'Nineteen',
  ];

  static const _tens = [
    '',
    '',
    'Twenty',
    'Thirty',
    'Forty',
    'Fifty',
    'Sixty',
    'Seventy',
    'Eighty',
    'Ninety',
  ];

  static String _twoDigits(int n) {
    if (n < 20) return _ones[n];
    final t = n ~/ 10;
    final o = n % 10;
    return o == 0 ? _tens[t] : '${_tens[t]} ${_ones[o]}';
  }

  static String _intToIndianWords(int n) {
    if (n == 0) return 'Zero';
    final parts = <String>[];
    var rem = n;

    final crores = rem ~/ 10000000;
    rem %= 10000000;
    if (crores > 0) {
      parts.add('${_intToIndianWords(crores)} Crore');
    }

    final lakhs = rem ~/ 100000;
    rem %= 100000;
    if (lakhs > 0) {
      parts.add('${_twoDigits(lakhs)} Lakh');
    }

    final thousands = rem ~/ 1000;
    rem %= 1000;
    if (thousands > 0) {
      parts.add('${_twoDigits(thousands)} Thousand');
    }

    final hundreds = rem ~/ 100;
    rem %= 100;
    if (hundreds > 0) {
      parts.add('${_ones[hundreds]} Hundred');
    }

    if (rem > 0) {
      parts.add(_twoDigits(rem));
    }

    return parts.join(' ');
  }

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
