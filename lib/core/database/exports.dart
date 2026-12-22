part of 'ledger_database.dart';

/// Everything in the file for other programs: open tables, and Tally's own format (§4 Phase 6).
extension Exports on LedgerDatabase {
  static const _live = "v.deleted_at IS NULL AND v.status != 'cancelled'";

  /// Every row of every table.
  Map<String, List<Map<String, Object?>>> getAllTables() => {
        for (final t in db.select("SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%' ORDER BY name;"))
          t['name'] as String: [
            for (final r in db.select('SELECT * FROM "${t['name']}" ORDER BY rowid;')) {...r},
          ],
      };

  /// The tables most people look for, with words for headings and rupees for amounts.
  Map<String, List<List<Object?>>> getReadableTables() {
    Money p(Object? v) => Money.paise((v as num? ?? 0).toInt());
    String day(Object? v) => (v as String? ?? '').split('T').first;
    return {
      'Parties': [
        ['Name', 'Type', 'Phone', 'GSTIN', 'Address', 'State', 'They owe', 'You owe', 'Archived'],
        for (final s in getPartySummaries(includeArchived: true))
          [
            s.party.name, s.party.partyType.label, s.party.phone, s.party.gstin, s.party.address, s.party.stateCode,
            s.netBalance.isPositive ? s.netBalance.toInputString() : '', s.netBalance.isNegative ? s.netBalance.abs().toInputString() : '',
            s.party.isArchived ? 'Yes' : '', //
          ],
      ],
      'Entries': [
        ['Date', 'Number', 'Type', 'Party', 'You gave', 'You got', 'How', 'Account', 'Category', 'Reference', 'Note'],
        for (final r in db.select('''
          SELECT v.*, COALESCE(p.name, '') AS party, COALESCE(a.name, '') AS account FROM vouchers v
          LEFT JOIN parties p ON p.id = v.party_id LEFT JOIN accounts a ON a.id = v.account_id
          WHERE $_live ORDER BY v.entry_date, v.entry_seq;
        '''))
          [
            day(r['entry_date']), r['voucher_no'], VoucherType.fromValue(r['voucher_type'] as String).label, r['party'],
            r['debit_paise'] == 0 ? '' : p(r['debit_paise']).toInputString(), r['credit_paise'] == 0 ? '' : p(r['credit_paise']).toInputString(),
            PaymentMode.fromValue(r['payment_mode'] as String?).label, r['account'], r['category'], r['reference_no'], r['narration'], //
          ],
      ],
      'Bills': [
        ['Date', 'Number', 'Kind', 'Party', 'Taxable', 'CGST', 'SGST', 'IGST', 'Cess', 'Total', 'Paid', 'Due date', 'Status'],
        for (final r in db.select('''
          SELECT i.*, p.name AS party FROM invoices i INNER JOIN parties p ON p.id = i.party_id
          WHERE i.deleted_at IS NULL ORDER BY i.invoice_date, i.rowid;
        '''))
          [
            day(r['invoice_date']), r['invoice_no'], VoucherType.fromValue(r['doc_type'] as String).label, r['party'],
            for (final c in const ['taxable', 'cgst', 'sgst', 'igst', 'cess', 'grand_total', 'paid']) p(r['${c}_paise']).toInputString(),
            day(r['due_date']), r['status'], //
          ],
      ],
      'Items': [
        ['Name', 'Code', 'Barcode', 'HSN or SAC', 'Category', 'Unit', 'Sale price', 'Purchase price', 'MRP', 'GST %', 'Stock'],
        for (final s in getItems(includeArchived: true))
          [
            s.item.name, s.item.sku, s.item.barcode, s.item.hsn, s.item.category, s.item.unit, s.item.salePrice.toInputString(),
            s.item.purchasePrice.toInputString(), s.item.mrp.toInputString(), s.item.gstRate.format(showPercentSign: false),
            s.item.tracksStock ? s.onHand.format() : '', //
          ],
      ],
      'Accounts': [
        ['Code', 'Name', 'Group', 'Under', 'Balance'],
        for (final a in getChartOfAccounts(includeArchived: true)) [a.code, a.name, a.group.label, a.subGroup, a.currentBalance.toInputString()],
      ],
    };
  }

  static String _tallyGroup(String code, String group, String sub, String? money) {
    if (money != null) return money == 'cash' || money == 'petty_cash' ? 'Cash-in-Hand' : 'Bank Accounts';
    if (code == SystemAccountCodes.suspense) return 'Suspense A/c';
    return switch (group) {
      'Assets' => switch (sub) {
          'Fixed Assets' => 'Fixed Assets',
          'Duties & Taxes' => 'Duties & Taxes',
          'Investments' => 'Investments',
          _ => code == SystemAccountCodes.loansGiven ? 'Loans & Advances (Asset)' : 'Current Assets',
        },
      'Liabilities' => switch (sub) {
          'Duties & Taxes' => 'Duties & Taxes',
          'Loans' => 'Loans (Liability)',
          _ => code == SystemAccountCodes.provisions ? 'Provisions' : 'Current Liabilities',
        },
      'Equity' => 'Capital Account',
      'Income' => code == SystemAccountCodes.sales || code == SystemAccountCodes.salesReturn
          ? 'Sales Accounts'
          : (sub == 'Direct Income' ? 'Direct Incomes' : 'Indirect Incomes'),
      _ => code == SystemAccountCodes.purchases || code == SystemAccountCodes.purchaseReturn
          ? 'Purchase Accounts'
          : (sub == 'Direct Expenses' ? 'Direct Expenses' : 'Indirect Expenses'),
    };
  }

  /// The books from [from] to [to] as Tally sees them. What happened before is in the opening balances,
  /// and the profit of before is in retained earnings, as after closing a year.
  ({List<TallyLedger> ledgers, List<TallyItem> items, List<TallyVoucher> vouchers}) getForTally(DateTime from, DateTime to) {
    final start = DateTime(from.year, from.month, from.day);
    final startText = start.toIso8601String();
    final end = DateTime(to.year, to.month, to.day + 1).toIso8601String();

    // What was there on the first day. Opening balances typed in later count as well.
    const before = "(v.voucher_type = 'opening' OR v.entry_date < ?1) AND v.entry_date < ?2";
    final opening = <(String account, String? party), int>{};
    var profitBefore = 0;
    final accounts = {for (final r in db.select('SELECT * FROM accounts;')) r['id'] as String: r};
    for (final r in db.select('''
      SELECT j.account_id AS a, j.party_id AS p, SUM(j.debit_paise - j.credit_paise) AS n
      FROM journal_lines j INNER JOIN vouchers v ON v.id = j.voucher_id
      WHERE $_live AND $before GROUP BY j.account_id, j.party_id;
    ''', [startText, end])) {
      final id = r['a'] as String;
      final n = (r['n'] as num).toInt();
      if (const {'Income', 'Expenses'}.contains(accounts[id]!['account_group'])) {
        profitBefore += n;
      } else {
        opening[(id, r['p'] as String?)] = n;
      }
    }

    final items = <TallyItem>[];
    var stockValue = 0;
    final costs = getStockCosts(until: DateTime(start.year, start.month, start.day - 1));
    final typedIn = {
      for (final r in db.select(
        "SELECT item_id, SUM(qty_milli) AS q, SUM(COALESCE(cost_paise, 0)) AS c FROM stock_moves WHERE kind = 'opening' AND day >= ? AND day <= ? GROUP BY item_id;",
        [_dayText(start), _dayText(to)],
      ))
        r['item_id'] as String: (r['q'] as int, r['c'] as int),
    };
    final itemNames = <String>{};
    for (final s in getItems(includeArchived: true)) {
      if (s.item.isGroup || s.item.isService) continue;
      final had = costs.stockOf(s.item.id);
      final (q, c) = typedIn[s.item.id] ?? (0, 0);
      if (s.item.isArchived && had.quantity.milli == 0 && q == 0) continue;
      final quantity = had.quantity.milli + q, value = had.value.paise + c;
      if (quantity > 0) stockValue += value;
      items.add(TallyItem(TallyWriter.uniqueName(s.item.name, itemNames), s.item.unit, QtyMilli(quantity > 0 ? quantity : 0), Money.paise(quantity > 0 ? value : 0)));
    }
    void addTo(String code, int paise) {
      final k = (_systemAccountId(code), null as String?);
      opening[k] = (opening[k] ?? 0) + paise;
    }

    if (profitBefore != 0) addTo(SystemAccountCodes.retainedEarnings, profitBefore);
    // The goods are an asset. Somebody owned them.
    if (stockValue != 0) addTo(SystemAccountCodes.openingBalanceEquity, -stockValue);

    final lines = db.select('''
      SELECT v.id, v.voucher_type, v.voucher_no, v.entry_date, v.narration, v.reference_no, v.party_id AS on_party,
             j.account_id, j.party_id, j.debit_paise - j.credit_paise AS n
      FROM vouchers v INNER JOIN journal_lines j ON j.voucher_id = v.id
      WHERE $_live AND v.voucher_type != 'opening' AND v.entry_date >= ? AND v.entry_date < ?
      ORDER BY v.entry_date, v.entry_seq, j.rowid;
    ''', [startText, end]);

    // Names. Parties first: they are what people look for.
    final names = <String, String>{};
    final used = <String>{};
    final ledgers = <TallyLedger>[];
    final states = {for (final s in kIndianStates) s.code: s.name};
    final posted = {for (final l in lines) l['account_id'] as String};
    final met = {for (final l in lines) l['party_id'] as String?};
    final owed = <String, int>{};
    for (final MapEntry(key: (_, party), value: n) in opening.entries) {
      if (party != null) owed[party] = (owed[party] ?? 0) + n;
    }
    for (final s in getPartySummaries(includeArchived: true)) {
      final p = s.party;
      final mine = owed[p.id] ?? 0;
      if (p.isArchived && mine == 0 && !met.contains(p.id)) continue;
      names[p.id] = TallyWriter.uniqueName(p.name, used);
      ledgers.add(TallyLedger(
        names[p.id]!,
        p.partyType == PartyType.supplier ? 'Sundry Creditors' : 'Sundry Debtors',
        opening: Money.paise(mine),
        phone: p.phone,
        email: p.email,
        gstin: p.gstin,
        address: p.address,
        state: states[p.stateCode] ?? '',
      ));
    }
    for (final MapEntry(key: id, value: a) in accounts.entries) {
      final mine = Money.paise(opening[(id, null)] ?? 0);
      final code = a['code'] as String;
      if (code == SystemAccountCodes.sundryDebtors || code == SystemAccountCodes.sundryCreditors) continue;
      if (mine.isZero && !posted.contains(id)) continue;
      names[id] = TallyWriter.uniqueName(a['name'] as String, used);
      ledgers.add(TallyLedger(
        names[id]!,
        _tallyGroup(code, a['account_group'] as String, a['sub_group'] as String? ?? '', a['payment_account_type'] as String?),
        opening: mine,
      ));
    }

    final vouchers = <TallyVoucher>[];
    for (var i = 0; i < lines.length;) {
      final first = lines[i];
      final amounts = <String, int>{};
      var money = 0;
      final codes = <String>{};
      for (; i < lines.length && lines[i]['id'] == first['id']; i++) {
        final l = lines[i], n = (l['n'] as num).toInt();
        final account = accounts[l['account_id']]!;
        if (account['payment_account_type'] != null) money += n;
        codes.add(account['code'] as String);
        final name = names[l['party_id'] ?? l['account_id']]!;
        amounts[name] = (amounts[name] ?? 0) + n;
      }
      amounts.removeWhere((_, n) => n == 0);
      if (amounts.length < 2) continue;
      final type = VoucherType.fromValue(first['voucher_type'] as String);
      vouchers.add(TallyVoucher(
        date: DateTime.parse(first['entry_date'] as String),
        number: first['voucher_no'] as String,
        party: names[first['on_party']] ?? '',
        narration: [first['narration'] as String, if ((first['reference_no'] as String).isNotEmpty) 'Ref ${first['reference_no']}'].where((s) => s.isNotEmpty).join(' · '),
        type: switch (type) {
          VoucherType.saleInvoice => 'Sales',
          VoucherType.purchaseBill => 'Purchase',
          VoucherType.creditNote || VoucherType.salesReturn => 'Credit Note',
          VoucherType.debitNote || VoucherType.purchaseReturn => 'Debit Note',
          VoucherType.contra => 'Contra',
          _ when money < 0 => 'Payment',
          _ when money > 0 => 'Receipt',
          VoucherType.youGave when codes.contains(SystemAccountCodes.sales) => 'Sales',
          VoucherType.youGot when codes.contains(SystemAccountCodes.purchases) => 'Purchase',
          _ => 'Journal',
        },
        lines: [for (final a in amounts.entries) ImportLine(a.key, Money.paise(a.value))],
      ));
    }
    return (ledgers: ledgers, items: items, vouchers: vouchers);
  }
}
