import '../constants/indian_states.dart';
import '../models/money.dart';

/// A piece of text on a photo and where it stands, from 0 at the left and the top to 1.
class TextPiece {
  final String text;
  final double left, top, right, bottom;
  const TextPiece(this.text, {required this.left, required this.top, required this.right, required this.bottom});

  double get height => bottom - top;
  double get middle => (top + bottom) / 2;
}

/// What the text of a photographed bill says. Anything that is not clear stays empty: a wrong amount
/// that looks right is worse than one that has to be typed.
class BillText {
  final Money? total;
  final DateTime? date;
  final String billNo;
  final String gstin;
  final String seller;
  const BillText({this.total, this.date, this.billNo = '', this.gstin = '', this.seller = ''});

  bool get isEmpty => total == null && date == null && billNo.isEmpty && gstin.isEmpty;

  static BillText read(List<TextPiece> pieces, {required DateTime today, String ownGstin = ''}) {
    final rows = _rows(pieces);
    return BillText(
      total: _total(rows),
      date: _date(rows, today),
      billNo: _billNo(rows),
      gstin: _gstin(rows, ownGstin.trim().toUpperCase()),
      seller: _seller(rows),
    );
  }

  /// The word "Total" and its amount are far apart on a bill, so they come as two pieces. Pieces on the
  /// same height are put together into one row again.
  static List<String> _rows(List<TextPiece> pieces) {
    final left = [for (final p in pieces) if (p.text.trim().isNotEmpty) p]..sort((a, b) => a.middle.compareTo(b.middle));
    final rows = <List<TextPiece>>[];
    for (final p in left) {
      final row = rows.lastOrNull;
      final last = row?.last;
      if (last != null && (p.middle - last.middle).abs() < 0.5 * (p.height < last.height ? p.height : last.height)) {
        row!.add(p);
      } else {
        rows.add([p]);
      }
    }
    return [
      for (final r in rows) (r..sort((a, b) => a.left.compareTo(b.left))).map((p) => p.text.trim()).join('  '),
    ];
  }

  static final _amount = RegExp(r'(₹|\brs\.?|\binr)?\s*(?<![\d.,/-])(\d{1,3}(?:,\d{2,3})+|\d{1,8})(\.\d{1,2})?(?![\d%/-]|[.,]\d)', caseSensitive: false);

  static List<({Money money, bool signed, bool paise})> _amounts(String row) => [
        for (final m in _amount.allMatches(row))
          if (Money.tryParse('${m[2]!.replaceAll(',', '')}${m[3] ?? ''}') case final money? when money.isPositive)
            (money: money, signed: m[1] != null, paise: m[3] != null),
      ];

  /// The surest words first.
  static final _totalWords = [
    RegExp(r'grand\s*total|net\s*pay(able)?|amount\s*pay(able)?|total\s*pay(able)?|net\s*amount|amount\s*due|bill\s*(amount|total)|invoice\s*(amount|total|value)', caseSensitive: false),
    RegExp(r'total\s*amount|\btotal\b|amount\s*paid|\bnet\s*total', caseSensitive: false),
  ];
  static final _otherTotals = RegExp(
    r'sub\s*-?\s*total|total\s*(qty|quantity|items?|pcs|nos|tax|gst|cgst|sgst|igst|discount|saving|savings|weight)|saved|savings|taxable|before\s*tax|in\s*words',
    caseSensitive: false,
  );

  static Money? _total(List<String> rows) {
    for (final words in _totalWords) {
      Money? best;
      for (final (i, row) in rows.indexed) {
        if (!words.hasMatch(row) || _otherTotals.hasMatch(row)) continue;
        // What stands before the word belongs to something else.
        final after = row.substring(words.firstMatch(row)!.end);
        var found = _amounts(after);
        if (found.isEmpty && i + 1 < rows.length && !RegExp('[a-z]{4,}', caseSensitive: false).hasMatch(rows[i + 1])) {
          found = _amounts(rows[i + 1]);
        }
        final m = found.lastOrNull?.money;
        if (m != null && (best == null || m > best)) best = m;
      }
      if (best != null) return best;
    }
    // A payment message shows one amount with a rupee sign and no word for it.
    final signed = {for (final r in rows) for (final a in _amounts(r)) if (a.signed) a.money.paise};
    return signed.length == 1 ? Money.paise(signed.single) : null;
  }

  static const _months = ['jan', 'feb', 'mar', 'apr', 'may', 'jun', 'jul', 'aug', 'sep', 'oct', 'nov', 'dec'];
  static final _numbers = RegExp(r'(?<!\d)(\d{1,2})\s?[-/.]\s?(\d{1,2})\s?[-/.]\s?(\d{4}|\d{2})(?!\d)');
  static final _iso = RegExp(r'(?<!\d)(20\d{2})-(\d{1,2})-(\d{1,2})(?!\d)');
  static final _dayFirst = RegExp(r"(?<!\d)(\d{1,2})(?:st|nd|rd|th)?[\s\-/.,]*([a-z]{3,9})[\s\-/.,']*(\d{4}|\d{2})(?!\d)", caseSensitive: false);
  static final _monthFirst = RegExp(r"\b([a-z]{3,9})\s+(\d{1,2})(?:st|nd|rd|th)?,?\s+(\d{4})(?!\d)", caseSensitive: false);

  static DateTime? _date(List<String> rows, DateTime today) {
    DateTime? made(int y, int m, int d) {
      final year = y < 100 ? 2000 + y : y;
      if (m < 1 || m > 12 || d < 1) return null;
      final day = DateTime(year, m, d);
      if (day.month != m || day.isAfter(today.add(const Duration(days: 1))) || day.year < today.year - 5) return null;
      return day;
    }

    int month(String word) {
      final i = _months.indexWhere(word.toLowerCase().startsWith);
      return i + 1;
    }

    DateTime? inRow(String row) {
      if (_iso.firstMatch(row) case final m?) return made(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!));
      for (final m in _numbers.allMatches(row)) {
        if (made(int.parse(m[3]!), int.parse(m[2]!), int.parse(m[1]!)) case final d?) return d;
      }
      for (final m in _dayFirst.allMatches(row)) {
        if (made(int.parse(m[3]!), month(m[2]!), int.parse(m[1]!)) case final d?) return d;
      }
      for (final m in _monthFirst.allMatches(row)) {
        if (made(int.parse(m[3]!), month(m[1]!), int.parse(m[2]!)) case final d?) return d;
      }
      return null;
    }

    final other = RegExp(r'\bdue\b|expir|\bexp\b|valid|best\s*before|\bmfg\b|deliver', caseSensitive: false);
    final rest = [for (final r in rows) if (!other.hasMatch(r)) r];
    final named = [for (final r in rest) if (RegExp(r'\bdate\b|\bdated\b|\bdt\b', caseSensitive: false).hasMatch(r)) r];
    for (final r in [...named, ...rest]) {
      if (inRow(r) case final d?) return d;
    }
    return null;
  }

  static final _number = RegExp(
    r'\b(?:invoice|inv|bill|receipt|rcpt|memo|voucher)\b\.?\s*(?:no\b|number\b|num\b|#)\.?\s*[:#.\-]*\s*([a-z0-9][a-z0-9/\-]*)',
    caseSensitive: false,
  );

  static String _billNo(List<String> rows) {
    for (final r in rows) {
      final n = _number.firstMatch(r)?[1] ?? '';
      if (n.contains(RegExp(r'\d'))) return n;
    }
    return '';
  }

  static String _gstin(List<String> rows, String own) {
    const toDigit = {'O': '0', 'Q': '0', 'D': '0', 'I': '1', 'L': '1', 'Z': '2', 'S': '5', 'B': '8', 'G': '6'};
    const toLetter = {'0': 'O', '1': 'I', '2': 'Z', '5': 'S', '8': 'B', '6': 'G'};
    // Where a GSTIN has digits and where it has letters. The 13th and the last can be either.
    const shape = '99AAAAA9999A*A*';
    for (final r in rows) {
      for (final word in RegExp(r'[A-Z0-9]{15}(?![A-Z0-9])').allMatches(r.toUpperCase().replaceAll(RegExp(r'[:.]'), ' '))) {
        final raw = word[0]!;
        final fixed = [
          for (var i = 0; i < 15; i++)
            switch (shape[i]) { '9' => toDigit[raw[i]] ?? raw[i], 'A' => toLetter[raw[i]] ?? raw[i], _ => raw[i] },
        ].join();
        if (fixed != own && GstinValidator.isValid(fixed) && GstinValidator.checkDigitFits(fixed)) return fixed;
      }
    }
    return '';
  }

  static String _seller(List<String> rows) {
    final heading = RegExp(
      r'invoice|bill|receipt|memo|gst|original|duplicate|copy|estimate|quotation|phone|mobile|\btel\b|\bdate\b|paid|welcome|www\.|@',
      caseSensitive: false,
    );
    for (final r in rows.take(6)) {
      if (heading.hasMatch(r)) continue;
      if (RegExp(r'[A-Za-z]').allMatches(r).length >= 4) return r.replaceAll(RegExp(r'\s+'), ' ');
    }
    return '';
  }
}
