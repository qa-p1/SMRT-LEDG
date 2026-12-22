/// Exact integer monetary, quantity, and basis-point rate value types.
/// A Hindi keyboard may type १२३ for 123.
String westernDigits(String text) =>
    text.replaceAllMapped(RegExp('[०-९]'), (d) => '${d[0]!.codeUnitAt(0) - 0x966}');

///
/// Rounding Policy (documented per Spec §3.1 & §5):
/// - All monetary values are stored strictly as integer **paise** (₹1.00 = 100 paise).
/// - All quantities are stored strictly as integer **milli-units** (1.000 = 1000).
/// - All percentage rates (GST, discount, interest, cess) are stored strictly as
///   integer **basis points** (1% = 100 bps, 18% = 1800 bps, 2.5% = 250 bps).
/// - All fractional multiplications/divisions use **BigInt** arithmetic with
///   **round half up** (away from zero on ties) to prevent floating-point drift
///   and 53-bit JS integer overflow on Flutter Web.
/// - GST is computed **per invoice line** on the line's integer taxable paise,
///   then summed across lines; invoice-level round-off is stored in its own field.
/// - For intra-state GST (CGST + SGST/UTGST), total line GST is computed first
///   (`totalTax = taxable.multiplyBps(gstRateBps)`), then `cgst = (totalTax + 1) ~/ 2`
///   and `sgst = totalTax - cgst` so `cgst + sgst == totalTax` ALWAYS holds to the exact paisa.
class Money implements Comparable<Money> {
  final int paise;

  const Money.paise(this.paise);
  const Money.rupees(int rupees) : paise = rupees * 100;
  static const Money zero = Money.paise(0);

  /// Only for migrating legacy v1 SQLite `REAL` values into integer paise.
  factory Money.fromLegacyDouble(double rupees) {
    if (rupees.isNaN || rupees.isInfinite) return Money.zero;
    final scaled = rupees * 100.0;
    return Money.paise(scaled >= 0 ? (scaled + 0.5).floor() : (scaled - 0.5).ceil());
  }

  /// Parses a user-entered rupee string (e.g. "1,23,456.78", "-99.995", "₹500")
  /// directly into integer paise using string digit parsing (ZERO `double`).
  factory Money.parse(String raw) {
    final parsed = tryParse(raw);
    if (parsed == null) {
      throw FormatException('Invalid monetary amount: "$raw"');
    }
    return parsed;
  }

  static Money? tryParse(String raw) {
    var s = westernDigits(raw).trim();
    if (s.isEmpty) return null;
    s = s.replaceAll(RegExp(r'[₹,\s_]'), '');
    if (s.isEmpty) return null;

    var negative = false;
    if (s.startsWith('-')) {
      negative = true;
      s = s.substring(1);
    } else if (s.startsWith('+')) {
      s = s.substring(1);
    }
    if (s.isEmpty) return null;

    final parts = s.split('.');
    if (parts.length > 2) return null;

    final intPartStr = parts[0].isEmpty ? '0' : parts[0];
    if (!RegExp(r'^\d+$').hasMatch(intPartStr)) return null;

    final fracStr = parts.length == 2 ? parts[1] : '';
    if (fracStr.isNotEmpty && !RegExp(r'^\d+$').hasMatch(fracStr)) return null;

    final rupees = BigInt.parse(intPartStr);
    BigInt paisePart;
    if (fracStr.isEmpty) {
      paisePart = BigInt.zero;
    } else if (fracStr.length == 1) {
      paisePart = BigInt.parse('${fracStr}0');
    } else if (fracStr.length == 2) {
      paisePart = BigInt.parse(fracStr);
    } else {
      // Round half up on 3rd+ decimal digit
      final firstTwo = BigInt.parse(fracStr.substring(0, 2));
      final thirdDigit = int.parse(fracStr[2]);
      paisePart = thirdDigit >= 5 ? firstTwo + BigInt.one : firstTwo;
    }

    var total = rupees * BigInt.from(100) + paisePart;
    if (negative) total = -total;
    return Money.paise(total.toInt());
  }

  bool get isZero => paise == 0;
  bool get isPositive => paise > 0;
  bool get isNegative => paise < 0;

  Money operator +(Money other) => Money.paise(paise + other.paise);
  Money operator -(Money other) => Money.paise(paise - other.paise);
  Money operator -() => Money.paise(-paise);
  Money abs() => Money.paise(paise < 0 ? -paise : paise);

  @override
  int compareTo(Money other) => paise.compareTo(other.paise);
  bool operator >(Money other) => paise > other.paise;
  bool operator >=(Money other) => paise >= other.paise;
  bool operator <(Money other) => paise < other.paise;
  bool operator <=(Money other) => paise <= other.paise;

  @override
  bool operator ==(Object other) => other is Money && other.paise == paise;

  @override
  int get hashCode => paise.hashCode;

  /// Exact integer round-half-up (away from zero on ties) of `numerator / denominator`.
  static int roundHalfUpBigInt(BigInt numerator, BigInt denominator) {
    assert(denominator > BigInt.zero);
    if (numerator == BigInt.zero) return 0;
    final neg = numerator.isNegative;
    final absNum = numerator.abs();
    final q = absNum ~/ denominator;
    final r = absNum % denominator;
    final rounded = (r * BigInt.two >= denominator) ? q + BigInt.one : q;
    return (neg ? -rounded : rounded).toInt();
  }

  /// Multiplies this amount by a rate in basis points (10000 bps = 100.00%).
  Money multiplyBps(int basisPoints) {
    if (paise == 0 || basisPoints == 0) return Money.zero;
    final num = BigInt.from(paise) * BigInt.from(basisPoints);
    return Money.paise(roundHalfUpBigInt(num, BigInt.from(10000)));
  }

  /// Multiplies a per-unit price (in paise) by a quantity in milli-units (1000 = 1.000).
  Money multiplyMilliUnits(int milliUnits) {
    if (paise == 0 || milliUnits == 0) return Money.zero;
    final num = BigInt.from(paise) * BigInt.from(milliUnits);
    return Money.paise(roundHalfUpBigInt(num, BigInt.from(1000)));
  }

  /// Extracts exact taxable value from a tax-inclusive gross amount given total tax rate in bps.
  Money extractTaxableFromInclusive(int totalTaxRateBps) {
    if (paise == 0 || totalTaxRateBps <= 0) return this;
    final num = BigInt.from(paise) * BigInt.from(10000);
    final den = BigInt.from(10000 + totalTaxRateBps);
    return Money.paise(roundHalfUpBigInt(num, den));
  }

  /// Rounds this amount half-up to the nearest whole rupee (multiple of 100 paise).
  Money roundToRupee() {
    if (paise == 0) return Money.zero;
    final wholeRupees = roundHalfUpBigInt(BigInt.from(paise), BigInt.from(100));
    return Money.paise(wholeRupees * 100);
  }

  /// Splits GST tax on this taxable amount into exact integer CGST, SGST/UTGST, IGST, and Cess.
  /// Guarantees `cgst + sgst == totalGst` on intra-state supplies even for odd-paisa totals.
  GstTaxBreakdown calculateGst({
    required int gstRateBps,
    int cessRateBps = 0,
    required bool isInterstate,
  }) {
    final totalGst = multiplyBps(gstRateBps);
    final cess = cessRateBps > 0 ? multiplyBps(cessRateBps) : Money.zero;
    if (isInterstate) {
      return GstTaxBreakdown(
        cgst: Money.zero,
        sgst: Money.zero,
        igst: totalGst,
        cess: cess,
      );
    }
    // Split totalGst so cgst + sgst == totalGst to the exact paisa.
    final absPaise = totalGst.paise.abs();
    final cgstAbs = (absPaise + 1) ~/ 2;
    final sgstAbs = absPaise - cgstAbs;
    final sign = totalGst.paise < 0 ? -1 : 1;
    return GstTaxBreakdown(
      cgst: Money.paise(cgstAbs * sign),
      sgst: Money.paise(sgstAbs * sign),
      igst: Money.zero,
      cess: cess,
    );
  }

  /// Splits a known [tax] amount on this taxable value: cess in proportion to its rate, and the rest
  /// as IGST or as CGST and SGST. The parts always add up to [tax].
  GstTaxBreakdown splitTax(
    Money tax, {
    required int gstRateBps,
    int cessRateBps = 0,
    required bool isInterstate,
  }) {
    final both = gstRateBps + cessRateBps;
    final cess = cessRateBps <= 0
        ? Money.zero
        : Money.paise(roundHalfUpBigInt(BigInt.from(tax.paise) * BigInt.from(cessRateBps), BigInt.from(both)));
    final gst = tax - cess;
    final half = (gst.paise + 1) ~/ 2;
    return GstTaxBreakdown(
      cgst: isInterstate ? Money.zero : Money.paise(half),
      sgst: isInterstate ? Money.zero : Money.paise(gst.paise - half),
      igst: isInterstate ? gst : Money.zero,
      cess: cess,
    );
  }

  /// Returns an exact decimal string suitable for text input fields ("1245.50" or "1245").
  String toInputString({bool trimZeroDecimals = false}) {
    final neg = paise < 0;
    final abs = paise.abs();
    final r = abs ~/ 100;
    final p = abs % 100;
    final prefix = neg ? '-' : '';
    if (trimZeroDecimals && p == 0) return '$prefix$r';
    return '$prefix$r.${p.toString().padLeft(2, '0')}';
  }

  /// Formats using Indian numbering (`₹12,45,800.00`) or International (`₹1,245,800.00`).
  String format({
    String symbol = '₹',
    bool indianGrouping = true,
    bool showDecimals = true,
    bool showSign = false,
  }) {
    final neg = paise < 0;
    final abs = paise.abs();
    final rupees = showDecimals
        ? abs ~/ 100
        : roundHalfUpBigInt(BigInt.from(abs), BigInt.from(100));
    final dec = abs % 100;
    final intStr = rupees.toString();
    final grouped = indianGrouping
        ? _groupIndian(intStr)
        : _groupInternational(intStr);
    final decStr = showDecimals ? '.${dec.toString().padLeft(2, '0')}' : '';
    final sign = neg ? '-' : (showSign && paise > 0 ? '+' : '');
    return '$sign$symbol$grouped$decStr';
  }

  String formatCompact({
    String symbol = '₹',
    bool indianGrouping = true,
  }) {
    final neg = paise < 0;
    final absPaise = paise.abs();
    final sign = neg ? '-' : '';
    if (!indianGrouping) {
      if (absPaise >= 100000000000) {
        return '$sign$symbol${_scaledDecimal(absPaise, 100000000000, 2)}B';
      }
      if (absPaise >= 100000000) {
        return '$sign$symbol${_scaledDecimal(absPaise, 100000000, 2)}M';
      }
      if (absPaise >= 100000) {
        return '$sign$symbol${_scaledDecimal(absPaise, 100000, 1)}K';
      }
      return format(symbol: symbol, indianGrouping: false);
    }
    if (absPaise >= 1000000000) {
      // >= 1 Crore (10^7 rupees = 10^9 paise)
      return '$sign$symbol${_scaledDecimal(absPaise, 1000000000, 2)} Cr';
    }
    if (absPaise >= 10000000) {
      // >= 1 Lakh (10^5 rupees = 10^7 paise)
      return '$sign$symbol${_scaledDecimal(absPaise, 10000000, 2)} L';
    }
    if (absPaise >= 100000) {
      final wholeRupees = roundHalfUpBigInt(BigInt.from(absPaise), BigInt.from(100));
      return '$sign$symbol${_groupIndian(wholeRupees.toString())}';
    }
    return format(
      symbol: symbol,
      indianGrouping: true,
      showDecimals: absPaise % 100 != 0,
    );
  }

  static String _scaledDecimal(int value, int unit, int decimals) {
    final scale = decimals == 1 ? 10 : 100;
    final rounded = roundHalfUpBigInt(
      BigInt.from(value) * BigInt.from(scale),
      BigInt.from(unit),
    );
    final whole = rounded ~/ scale;
    final frac = rounded % scale;
    return '$whole.${frac.toString().padLeft(decimals, '0')}';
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
    if (remaining.isNotEmpty) groups.insert(0, remaining);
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

  /// Exact integer Indian Rupees-and-Paise amount-in-words converter.
  String toIndianWords() {
    final abs = paise.abs();
    final rupees = abs ~/ 100;
    final remPaise = abs % 100;

    if (rupees == 0 && remPaise == 0) return 'Rupees Zero Only';
    final rupeeWords = rupees > 0 ? _intToIndianWords(rupees) : '';
    final paiseWords = remPaise > 0 ? _intToIndianWords(remPaise) : '';

    if (rupeeWords.isNotEmpty && paiseWords.isNotEmpty) {
      return 'Rupees $rupeeWords and $paiseWords Paise Only';
    }
    if (rupeeWords.isNotEmpty) return 'Rupees $rupeeWords Only';
    return '$paiseWords Paise Only';
  }

  static const _ones = [
    '', 'One', 'Two', 'Three', 'Four', 'Five', 'Six', 'Seven', 'Eight', 'Nine',
    'Ten', 'Eleven', 'Twelve', 'Thirteen', 'Fourteen', 'Fifteen', 'Sixteen',
    'Seventeen', 'Eighteen', 'Nineteen',
  ];

  static const _tens = [
    '', '', 'Twenty', 'Thirty', 'Forty', 'Fifty', 'Sixty', 'Seventy', 'Eighty', 'Ninety',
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
    if (crores > 0) parts.add('${_intToIndianWords(crores)} Crore');
    final lakhs = rem ~/ 100000;
    rem %= 100000;
    if (lakhs > 0) parts.add('${_twoDigits(lakhs)} Lakh');
    final thousands = rem ~/ 1000;
    rem %= 1000;
    if (thousands > 0) parts.add('${_twoDigits(thousands)} Thousand');
    final hundreds = rem ~/ 100;
    rem %= 100;
    if (hundreds > 0) parts.add('${_ones[hundreds]} Hundred');
    if (rem > 0) parts.add(_twoDigits(rem));
    return parts.join(' ');
  }

  @override
  String toString() => format();
}

class GstTaxBreakdown {
  static const none =
      GstTaxBreakdown(cgst: Money.zero, sgst: Money.zero, igst: Money.zero, cess: Money.zero);

  final Money cgst;
  final Money sgst;
  final Money igst;
  final Money cess;

  const GstTaxBreakdown({
    required this.cgst,
    required this.sgst,
    required this.igst,
    required this.cess,
  });

  Money get totalTax => cgst + sgst + igst + cess;
}

/// Exact integer quantity in milli-units (scale 3: 1.000 = 1000, 2.500 = 2500).
class QtyMilli {
  final int milli;
  const QtyMilli(this.milli);
  static const QtyMilli one = QtyMilli(1000);
  static const QtyMilli zero = QtyMilli(0);

  bool operator >(QtyMilli other) => milli > other.milli;

  @override
  bool operator ==(Object other) => other is QtyMilli && other.milli == milli;

  @override
  int get hashCode => milli.hashCode;

  factory QtyMilli.fromLegacyDouble(double v) =>
      QtyMilli((v * 1000.0).round());

  static QtyMilli? tryParse(String raw) {
    var s = westernDigits(raw).trim().replaceAll(',', '');
    if (s.isEmpty) return null;
    var neg = false;
    if (s.startsWith('-')) {
      neg = true;
      s = s.substring(1);
    }
    final parts = s.split('.');
    if (parts.length > 2) return null;
    final wholeStr = parts[0].isEmpty ? '0' : parts[0];
    if (!RegExp(r'^\d+$').hasMatch(wholeStr)) return null;
    final fracStr = parts.length == 2 ? parts[1] : '';
    if (fracStr.isNotEmpty && !RegExp(r'^\d+$').hasMatch(fracStr)) return null;

    final whole = BigInt.parse(wholeStr);
    BigInt frac;
    if (fracStr.isEmpty) {
      frac = BigInt.zero;
    } else if (fracStr.length <= 3) {
      frac = BigInt.parse(fracStr.padRight(3, '0'));
    } else {
      final firstThree = BigInt.parse(fracStr.substring(0, 3));
      final fourth = int.parse(fracStr[3]);
      frac = fourth >= 5 ? firstThree + BigInt.one : firstThree;
    }
    var total = whole * BigInt.from(1000) + frac;
    if (neg) total = -total;
    return QtyMilli(total.toInt());
  }

  String format() {
    final neg = milli < 0;
    final abs = milli.abs();
    final whole = abs ~/ 1000;
    final frac = abs % 1000;
    final prefix = neg ? '-' : '';
    if (frac == 0) return '$prefix$whole';
    final fracStr = frac.toString().padLeft(3, '0').replaceFirst(RegExp(r'0+$'), '');
    return '$prefix$whole.$fracStr';
  }
}

/// Exact integer percentage rate in basis points (18% = 1800, 2.5% = 250).
class RateBps {
  final int bps;
  const RateBps(this.bps);
  static const RateBps zero = RateBps(0);

  @override
  bool operator ==(Object other) => other is RateBps && other.bps == bps;

  @override
  int get hashCode => bps.hashCode;

  factory RateBps.fromLegacyPercent(double pct) => RateBps((pct * 100.0).round());

  static RateBps? tryParse(String raw) {
    final m = Money.tryParse(raw.replaceAll('%', ''));
    if (m == null) return null;
    return RateBps(m.paise);
  }

  String format({bool showPercentSign = true}) {
    final whole = bps ~/ 100;
    final rem = bps.abs() % 100;
    final sign = showPercentSign ? '%' : '';
    if (rem == 0) return '$whole$sign';
    final remStr = rem.toString().padLeft(2, '0').replaceFirst(RegExp(r'0+$'), '');
    return '$whole.$remStr$sign';
  }
}
