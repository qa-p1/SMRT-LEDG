import '../models/bank.dart';
import '../models/money.dart';

/// The columns of a bank statement.
enum BankColumn {
  date('Date', ['date', 'txn date', 'transaction date', 'tran date', 'value date', 'posting date']),
  description('Details', ['narration', 'description', 'particulars', 'details', 'remarks', 'transaction remarks', 'transaction details', 'transaction particulars']),
  reference('Reference', ['chq./ref.no.', 'ref no./cheque no.', 'reference', 'ref no', 'cheque no', 'cheque number', 'chq/ref number', 'utr', 'chq no', 'instrument id', 'reference no', 'transaction id']),
  out('Money out', ['withdrawal amt.', 'withdrawal', 'withdrawals', 'debit', 'debit amount', 'withdrawal amount', 'withdrawal amount (inr )', 'withdrawal (dr)', 'dr', 'paid out', 'amount debited']),
  into('Money in', ['deposit amt.', 'deposit', 'deposits', 'credit', 'credit amount', 'deposit amount', 'deposit amount (inr )', 'deposit (cr)', 'cr', 'paid in', 'amount credited']),
  amount('Amount', ['amount', 'transaction amount', 'amount (inr)', 'txn amount']),
  side('Dr or Cr', ['dr / cr', 'dr/cr', 'cr/dr', 'type', 'transaction type', 'debit/credit']),
  balance('Balance', ['closing balance', 'balance', 'running balance', 'available balance', 'balance (inr)', 'balance amount']);

  final String label;
  final List<String> names;
  const BankColumn(this.label, this.names);
}

/// A statement as read from a file, with what could not be read.
class BankStatement {
  final List<BankLine> lines;
  final List<String> problems;
  const BankStatement(this.lines, this.problems);
}

/// Reads statements that banks give as CSV or Excel. Each bank has its own columns, and some lines
/// above and below the table.
abstract final class BankStatementReader {
  static String _plain(String s) => s.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();

  /// The row with the column names, and what each column is.
  static ({int row, Map<BankColumn, int> columns})? findTable(List<List<String>> rows) {
    ({int row, Map<BankColumn, int> columns})? best;
    for (final (i, r) in rows.take(60).indexed) {
      final found = guess(r);
      final money = found.containsKey(BankColumn.amount) ||
          found.containsKey(BankColumn.out) ||
          found.containsKey(BankColumn.into);
      if (!found.containsKey(BankColumn.date) || !money) continue;
      if (best == null || found.length > best.columns.length) best = (row: i, columns: found);
    }
    return best;
  }

  static Map<BankColumn, int> guess(List<String> head) {
    final names = [for (final h in head) _plain(h)];
    final out = <BankColumn, int>{};
    bool free(int i) => i >= 0 && !out.containsValue(i);
    // The exact names first, so that "Value Date" does not take the place of "Date".
    for (final c in BankColumn.values) {
      for (final n in c.names) {
        final i = names.indexOf(n);
        if (free(i)) {
          out[c] = i;
          break;
        }
      }
    }
    for (final c in BankColumn.values) {
      if (out.containsKey(c)) continue;
      final i = names.indexWhere((h) => h.isNotEmpty && c.names.any((n) => n.length > 3 && h.startsWith(n)));
      if (free(i)) out[c] = i;
    }
    if (out.containsKey(BankColumn.out) && out.containsKey(BankColumn.into)) out.remove(BankColumn.amount);
    return out;
  }

  static const _months = {
    'jan': 1, 'feb': 2, 'mar': 3, 'apr': 4, 'may': 5, 'jun': 6,
    'jul': 7, 'aug': 8, 'sep': 9, 'oct': 10, 'nov': 11, 'dec': 12, //
  };

  /// Day first, as Indian banks write it; also 2026-11-03, 03-Nov-26, and Excel's day numbers.
  static DateTime? day(String raw) {
    final s = raw.trim();
    final iso = RegExp(r'^(\d{4})[-/.](\d{1,2})[-/.](\d{1,2})').firstMatch(s);
    if (iso != null) return _valid(int.parse(iso[1]!), int.parse(iso[2]!), int.parse(iso[3]!));
    final dmy = RegExp(r'^(\d{1,2})[-/. ](\d{1,2}|[A-Za-z]{3,9})[-/., ]+(\d{4}|\d{2})\b').firstMatch(s);
    if (dmy != null) {
      final m = int.tryParse(dmy[2]!) ?? _months[dmy[2]!.toLowerCase().substring(0, 3)];
      final y = int.parse(dmy[3]!);
      return m == null ? null : _valid(y < 100 ? 2000 + y : y, m, int.parse(dmy[1]!));
    }
    final serial = double.tryParse(s);
    if (serial != null && serial > 36526 && serial < 73051) return DateTime(1899, 12, 30 + serial.floor());
    return null;
  }

  static DateTime? _valid(int y, int m, int d) {
    final out = DateTime(y, m, d);
    return out.month == m && out.day == d ? out : null;
  }

  /// "1,250.50 Cr", "(300.00)", "-300" and "₹ 1,250".
  static ({Money? money, bool? isCredit}) amount(String raw) {
    var s = raw.trim().toLowerCase();
    if (s.isEmpty || s == '-') return (money: null, isCredit: null);
    bool? credit;
    if (RegExp(r'\bcr\.?$|\(cr\)$|^cr\b').hasMatch(s)) credit = true;
    if (RegExp(r'\bdr\.?$|\(dr\)$|^dr\b').hasMatch(s)) credit = false;
    final below = s.startsWith('(') && RegExp(r'^\([\d.,₹ ]+\)$').hasMatch(s) || s.contains(RegExp(r'^[₹a-z. ]*-[₹a-z. ]*\d')) || s.endsWith('-');
    s = s.replaceAll(RegExp(r'[^0-9.]'), '').replaceAll(RegExp(r'^\.+'), '');
    final m = Money.tryParse(s);
    return (money: m == null ? null : (below ? -m : m), isCredit: credit);
  }

  static BankStatement read(List<List<String>> rows, Map<BankColumn, int> columns) {
    final lines = <BankLine>[];
    final problems = <String>[];
    for (final (i, r) in rows.indexed) {
      String cell(BankColumn c) {
        final at = columns[c];
        return at == null || at >= r.length ? '' : r[at].trim();
      }

      if (r.every((c) => c.trim().isEmpty)) continue;
      final date = day(cell(BankColumn.date));
      final description = cell(BankColumn.description).replaceAll(RegExp(r'\s+'), ' ');
      if (date == null) {
        // A long description often goes on in the next row. Everything else without a date is not a line.
        final onlyText = [for (final (j, c) in r.indexed) if (j != columns[BankColumn.description]) c].every((c) => c.trim().isEmpty);
        if (onlyText && lines.isNotEmpty && description.isNotEmpty) {
          final last = lines.removeLast();
          lines.add(BankLine(
            id: '', day: last.day, description: '${last.description} $description', reference: last.reference,
            amount: last.amount, balance: last.balance, //
          ));
        }
        continue;
      }
      final Money? moved;
      if (columns.containsKey(BankColumn.out) || columns.containsKey(BankColumn.into)) {
        final out = amount(cell(BankColumn.out)).money?.abs() ?? Money.zero;
        final into = amount(cell(BankColumn.into)).money?.abs() ?? Money.zero;
        moved = into - out;
      } else {
        final a = amount(cell(BankColumn.amount));
        final side = cell(BankColumn.side).toLowerCase();
        final credit = a.isCredit ?? (side.startsWith('c') || side.startsWith('dep') ? true : (side.startsWith('d') || side.startsWith('w') ? false : null));
        moved = a.money == null ? null : (credit == null ? a.money : (credit ? a.money!.abs() : -a.money!.abs()));
      }
      final balance = amount(cell(BankColumn.balance));
      if (moved == null || moved.isZero) {
        // "Opening balance" lines have no movement.
        if (!RegExp('opening|closing|brought|b/f|total', caseSensitive: false).hasMatch(description)) {
          problems.add('Row ${i + 1}: no amount');
        }
        continue;
      }
      lines.add(BankLine(
        id: '',
        day: date,
        description: description,
        reference: cell(BankColumn.reference).replaceAll(RegExp(r'^0+$'), ''),
        amount: moved,
        balance: balance.money == null ? null : (balance.isCredit == false ? -balance.money!.abs() : balance.money),
      ));
    }
    // Some banks put the newest line first.
    final newestFirst = lines.length > 1 && lines.first.day.isAfter(lines.last.day);
    return BankStatement(newestFirst ? lines.reversed.toList() : lines, problems);
  }
}
