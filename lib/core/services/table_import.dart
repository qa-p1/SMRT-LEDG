import '../constants/accounting_constants.dart';
import '../constants/indian_states.dart';
import '../models/import_data.dart';
import '../models/money.dart';
import 'bank_statement.dart';

/// What the lines of a list are.
enum TableKind {
  parties('Customers and suppliers', 'One line for each, with what is owed'),
  entries('Entries', 'One line for each time you gave or got, sold or paid'),
  items('Items', 'One line for each thing you sell or buy');

  final String label;
  final String hint;
  const TableKind(this.label, this.hint);
}

/// The columns a list of parties or entries can have. The headings are the words Khatabook,
/// OkCredit, Vyapar, myBillBook and accountants' lists use for them. None of these apps publishes
/// its columns, so the person sees what was found and can change it.
enum ImportColumn {
  date('Date', ['date', 'txn date', 'transaction date', 'entry date', 'bill date', 'invoice date', 'voucher date', 'created on']),
  party('Name', [
    'party name', 'customer name', 'supplier name', 'customer', 'supplier', 'party', 'name', 'account name',
    'ledger name', 'particulars', 'contact name', 'customer/supplier name', //
  ]),
  phone('Phone', ['phone', 'mobile', 'phone number', 'mobile number', 'phone no', 'mobile no', 'contact number', 'contact', 'contact no', 'phone no.', 'mobile no.']),
  gave('You gave (they owe more)', [
    'you gave', "you'll get", 'you will get', 'youll get', 'debit', 'debit amount', 'debit(-)', 'debit (-)', 'dr', 'gave', 'receivable',
    'receivable balance', 'to receive', 'to collect', 'amount receivable', 'due', 'due amount', 'balance due', 'udhaar', 'you gave(-)',
    'you gave (-)', //
  ]),
  got('You got (they owe less)', [
    'you got', "you'll give", 'you will give', 'youll give', 'credit', 'credit amount', 'credit(+)', 'credit (+)', 'cr', 'got', 'payable',
    'payable balance', 'to pay', 'amount payable', 'advance', 'you got(+)', 'you got (+)', 'jama', //
  ]),
  amount('Amount', [
    'amount', 'total amount', 'total', 'balance', 'opening balance', 'closing balance', 'net balance', 'current balance', 'invoice amount',
    'bill amount', 'value', 'grand total', 'outstanding', //
  ]),
  settled('Paid at once', ['received/paid amount', 'received / paid amount', 'received amount', 'paid amount', 'amount paid', 'amount received', 'received', 'paid']),
  kind('Type', ['type', 'transaction type', 'txn type', 'entry type', 'voucher type', 'dr/cr', 'cr/dr', 'debit/credit', 'balance type', 'vch type']),
  number('Bill or reference no.', ['invoice no', 'invoice no.', 'bill no', 'bill no.', 'ref no', 'ref no.', 'reference no', 'invoice number', 'bill number', 'voucher no', 'voucher no.', 'vch no.', 'reference', 'invoice no./txn no.', 'txn no', 'number']),
  details('Details', ['details', 'description', 'note', 'notes', 'remark', 'remarks', 'narration', 'entry details', 'bill details']),
  mode('How it was paid', ['payment type', 'payment mode', 'mode', 'payment method', 'mode of payment']),
  category('Category', ['category', 'expense category', 'head']),
  partyType('Customer or supplier', ['party type', 'contact type', 'customer/supplier', 'relation']),
  gstin('GSTIN', ['gstin', 'gst no', 'gst number', 'gst no.', 'gstin/uin', 'gstin number', 'tin number']),
  email('Email', ['email', 'e-mail', 'email id', 'email address']),
  address('Address', ['address', 'billing address', 'full address']),
  state('State', ['state', 'state name', 'place of supply']);

  final String label;
  final List<String> headings;
  const ImportColumn(this.label, this.headings);

  bool get forParties => !const {date, settled, number, details, mode, category}.contains(this);
  bool get forEntries => !const {gstin, email, address, state, partyType}.contains(this);
}

class TableGuess {
  final int headerRow;
  final TableKind kind;
  final Map<ImportColumn, int> columns;
  const TableGuess(this.headerRow, this.kind, this.columns);
}

abstract final class TableImport {
  static String _plain(String s) => s
      .toLowerCase()
      .replaceAll('’', "'")
      .replaceAll(RegExp(r'\((₹|rs\.?|inr)\)|₹'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  static Map<ImportColumn, int> guess(List<String> head) {
    final names = [for (final h in head) _plain(h)];
    final out = <ImportColumn, int>{};
    for (final c in ImportColumn.values) {
      for (final h in c.headings) {
        final i = names.indexOf(h);
        if (i >= 0 && !out.containsValue(i)) {
          out[c] = i;
          break;
        }
      }
    }
    // OkCredit calls what you gave "Credit" and what you got "Payment".
    final payment = names.indexWhere((n) => n == 'payment' || n == 'payments' || n == 'payment received');
    final credit = names.indexWhere((n) => n == 'credit' || n == 'credit given' || n == 'credits');
    if (payment >= 0 && credit >= 0 && !names.contains('debit')) {
      out[ImportColumn.gave] = credit;
      out[ImportColumn.got] = payment;
    }
    // With a date, "Balance Due" is what was left of that bill and not what was given.
    if (out.containsKey(ImportColumn.date)) {
      out.removeWhere((c, i) =>
          (c == ImportColumn.gave || c == ImportColumn.got || c == ImportColumn.amount) &&
          names[i].contains(RegExp('balance|due|receivable|payable')));
      final total = names.indexWhere((n) => ImportColumn.amount.headings.contains(n) && !n.contains('balance') && n != 'outstanding');
      if (total >= 0 && !out.containsValue(total)) out[ImportColumn.amount] = total;
    }
    // Two columns say more than one, unless there is a type and an amount as well.
    if (out.containsKey(ImportColumn.gave) && out.containsKey(ImportColumn.got)) out.remove(ImportColumn.amount);
    return out;
  }

  static bool _hasMoney(Map<ImportColumn, int> c) =>
      c.containsKey(ImportColumn.gave) || c.containsKey(ImportColumn.got) || c.containsKey(ImportColumn.amount);

  /// The row with the headings and what the list seems to be. Apps put their name, the shop and a
  /// date range above the table.
  static TableGuess? find(List<List<String>> rows) {
    TableGuess? best;
    for (final (i, r) in rows.take(40).indexed) {
      final c = guess(r);
      final plain = [for (final h in r) _plain(h)];
      final TableKind kind;
      if (c.containsKey(ImportColumn.date) && _hasMoney(c)) {
        kind = TableKind.entries;
      } else if (plain.any((h) => h.contains('item') || h == 'hsn' || h.contains('hsn') || h == 'sku' || h == 'product name' || h == 'sale price')) {
        kind = TableKind.items;
      } else if (c.containsKey(ImportColumn.party) && c.length > 1) {
        kind = TableKind.parties;
      } else {
        continue;
      }
      if (best == null || c.length > best.columns.length) best = TableGuess(i, kind, c);
    }
    return best;
  }

  /// The word the other app has for a kind of entry. Null: not an entry that moves money.
  static ImportEntryKind? kindOf(String raw) {
    final s = _plain(raw).replaceAll(RegExp('[-_]'), ' ');
    bool has(String pattern) => RegExp(pattern).hasMatch(s);
    if (has('order|estimate|quot|challan|proforma|cancel|draft')) return null;
    if (has('opening|b/f|brought')) return has(r'payable|credit|\bcr\b') ? ImportEntryKind.weOwed : ImportEntryKind.theyOwed;
    if (has('sales? return|credit note|return in')) return ImportEntryKind.creditNote;
    if (has('purchase return|debit note|return out')) return ImportEntryKind.debitNote;
    if (has(r'^(pos )?sale|invoice|tax invoice|\bbill\b.*sale')) return ImportEntryKind.sale;
    if (has('purchase')) return ImportEntryKind.purchase;
    if (has(r'payment ?in|receipt|received|income|money in|cash in\b')) return ImportEntryKind.moneyIn;
    if (has(r'payment ?out|expense|paid|money out|cash out|payment made|salary')) return ImportEntryKind.moneyOut;
    if (has(r'gave|get\b|debit|^dr\.?$|given|receiv|collect|udhaar')) return ImportEntryKind.gave;
    if (has(r"got|give\b|credit|^cr\.?$|payment|pay\b|payable|jama")) return ImportEntryKind.got;
    return null;
  }

  /// A cheque of long ago is money in the bank, not one that still has to clear.
  static PaymentMode _mode(String raw) {
    final s = raw.toLowerCase();
    if (s.contains('upi') || s.contains('gpay') || s.contains('google') || s.contains('phonepe') || s.contains('paytm') || s.contains('online')) {
      return PaymentMode.upi;
    }
    if (s.contains('card')) return PaymentMode.card;
    if (s.contains('bank') || s.contains('cheque') || s.contains('neft') || s.contains('imps') || s.contains('rtgs')) return PaymentMode.bankTransfer;
    return PaymentMode.cash;
  }

  static String cleanPhone(String raw) {
    // Excel turns a long number into 9.1987E+11 or 919876543210.0.
    var s = raw.trim().replaceAll(RegExp(r'\.0$'), '');
    final asNumber = s.toUpperCase().contains('E+') ? double.tryParse(s) : null;
    if (asNumber != null) s = asNumber.toStringAsFixed(0);
    final digits = s.replaceAll(RegExp(r'[^0-9]'), '');
    return digits.length > 10 && digits.startsWith('91') ? digits.substring(digits.length - 10) : digits;
  }

  static String stateCode(String raw) {
    final s = raw.trim().toLowerCase();
    if (s.isEmpty) return '';
    for (final st in kIndianStates) {
      if (st.name.toLowerCase() == s || st.code == s.split(RegExp('[- ]')).first || st.shortCode.toLowerCase() == s) return st.code;
    }
    return '';
  }

  static final _summaryLine = RegExp(r'^(grand |sub |net )?(total|totals|balance|closing balance|summary)\b', caseSensitive: false);

  /// Reads the rows below the heading. [firstLine] is the number of the first of them in the file.
  /// [onlyParty] is for a list that is all about one party. [usualType] is what a party is when the
  /// file does not say. [swapped]: what this file calls given is what was got, and the other way round.
  static ImportData read(
    List<List<String>> rows,
    Map<ImportColumn, int> columns,
    TableKind kind, {
    int firstLine = 2,
    PartyType usualType = PartyType.customer,
    String onlyParty = '',
    bool swapped = false,
  }) {
    final problems = <String>[];
    final parties = <ImportParty>[];
    final entries = <ImportEntry>[];
    final seen = <String, int>{};
    var skipped = 0;
    for (final (i, r) in rows.indexed) {
      final line = firstLine + i;
      String cell(ImportColumn c) {
        final at = columns[c];
        return at == null || at >= r.length ? '' : r[at].replaceAll(RegExp(r'\s+'), ' ').trim();
      }

      void left(String why) => problems.add('Line $line: $why');
      if (r.every((c) => c.trim().isEmpty)) continue;
      final gave = BankStatementReader.amount(cell(ImportColumn.gave)).money;
      final got = BankStatementReader.amount(cell(ImportColumn.got)).money;
      final one = BankStatementReader.amount(cell(ImportColumn.amount));
      final name = cell(ImportColumn.party);
      final phone = cleanPhone(cell(ImportColumn.phone));

      if (kind == TableKind.parties) {
        if (name.isEmpty || _summaryLine.hasMatch(name)) continue;
        for (final c in const [ImportColumn.gave, ImportColumn.got, ImportColumn.amount]) {
          if (RegExp(r'\d').hasMatch(cell(c)) && BankStatementReader.amount(cell(c)).money == null) {
            left('"${cell(c)}" is not an amount');
          }
        }
        Money opening;
        final side = kindOf(cell(ImportColumn.kind));
        if (columns.containsKey(ImportColumn.gave) || columns.containsKey(ImportColumn.got)) {
          opening = (gave ?? Money.zero).abs() - (got ?? Money.zero).abs();
        } else {
          final m = one.money ?? Money.zero;
          final owes = one.isCredit != null ? !one.isCredit! : side?.addsToParty;
          opening = owes == null ? m : (owes ? m.abs() : -m.abs());
        }
        final typeText = '${cell(ImportColumn.partyType)} ${cell(ImportColumn.kind)}'.toLowerCase();
        final type = typeText.contains(RegExp('supplier|vendor|creditor'))
            ? PartyType.supplier
            : (typeText.contains(RegExp('customer|debtor|client')) ? PartyType.customer : usualType);
        final key = '${name.toLowerCase()}|$phone';
        if (seen[key] case final before?) {
          left('"$name" is on line $before already');
          continue;
        }
        seen[key] = line;
        final gstin = cell(ImportColumn.gstin).toUpperCase();
        final goodGstin = gstin.isEmpty || GstinValidator.isValid(gstin);
        if (!goodGstin) problems.add('Line $line: the GSTIN "$gstin" of $name is not right and is left out');
        parties.add(ImportParty(
          name,
          type: type,
          phone: phone,
          gstin: goodGstin ? gstin : '',
          email: cell(ImportColumn.email),
          address: cell(ImportColumn.address),
          stateCode: goodGstin && gstin.isNotEmpty ? gstin.substring(0, 2) : stateCode(cell(ImportColumn.state)),
          opening: swapped ? -opening : opening,
        ));
        continue;
      }

      // Entries.
      final date = BankStatementReader.day(cell(ImportColumn.date));
      final who = onlyParty.trim().isNotEmpty ? onlyParty.trim() : name;
      if (date == null) {
        final text = [for (final c in r) if (c.trim().isNotEmpty) c.trim()];
        // Totals and headings of the next page have no date and are not entries.
        if (cell(ImportColumn.date).isNotEmpty && RegExp(r'\d').hasMatch(cell(ImportColumn.date)) && !_summaryLine.hasMatch(text.first)) {
          left('"${cell(ImportColumn.date)}" is not a date');
        }
        continue;
      }
      if (date.isAfter(DateTime.now().add(const Duration(days: 366)))) {
        left('the date ${cell(ImportColumn.date)} is in the future');
        continue;
      }
      final typeText = cell(ImportColumn.kind);
      final said = typeText.isEmpty ? null : kindOf(typeText);
      if (typeText.isNotEmpty && said == null) {
        skipped++;
        continue;
      }
      final signed = (gave ?? Money.zero).abs() - (got ?? Money.zero).abs();
      final Money amount;
      final ImportEntryKind what;
      if (!signed.isZero) {
        amount = signed.abs();
        what = said != null && said.addsToParty == signed.isPositive
            ? said
            : (signed.isPositive ? ImportEntryKind.gave : ImportEntryKind.got);
      } else if (one.money != null && !one.money!.isZero) {
        amount = one.money!.abs();
        final isGot = one.isCredit ?? one.money!.isNegative;
        what = said ?? (isGot ? ImportEntryKind.got : ImportEntryKind.gave);
      } else {
        final settled = BankStatementReader.amount(cell(ImportColumn.settled)).money;
        if (said == null || settled == null || settled.isZero) {
          left('no amount');
          continue;
        }
        amount = settled.abs();
        what = said;
      }
      if (who.isEmpty && const {ImportEntryKind.theyOwed, ImportEntryKind.weOwed, ImportEntryKind.creditNote, ImportEntryKind.debitNote}.contains(what)) {
        left('no name');
        continue;
      }
      final mode = _mode(cell(ImportColumn.mode));
      final category = cell(ImportColumn.category);
      ImportEntry entry(ImportEntryKind k, Money m) => ImportEntry.simple(
            date: date,
            kind: k,
            amount: m,
            party: who.isEmpty ? null : who,
            phone: phone,
            number: cell(ImportColumn.number),
            narration: cell(ImportColumn.details),
            mode: mode,
            category: category,
          );
      entries.add(entry(
        switch (what) {
          ImportEntryKind.gave when swapped => ImportEntryKind.got,
          ImportEntryKind.got when swapped => ImportEntryKind.gave,
          _ => what,
        },
        amount,
      ));
      final paid = BankStatementReader.amount(cell(ImportColumn.settled)).money?.abs() ?? Money.zero;
      if (who.isNotEmpty && paid.isPositive && !paid.isZero) {
        final back = switch (what) {
          ImportEntryKind.sale || ImportEntryKind.debitNote => ImportEntryKind.moneyIn,
          ImportEntryKind.purchase || ImportEntryKind.creditNote => ImportEntryKind.moneyOut,
          _ => null,
        };
        if (back != null) entries.add(entry(back, paid > amount ? amount : paid));
      }
    }
    return ImportData(
      source: 'a list',
      parties: parties,
      entries: entries,
      problems: problems,
      notes: [
        if (skipped > 0) '$skipped ${skipped == 1 ? 'line is' : 'lines are'} left out: orders, estimates, cancelled bills and kinds the app does not know.',
      ],
    );
  }
}
