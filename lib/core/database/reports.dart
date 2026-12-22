part of 'ledger_database.dart';

/// A cell that is sorted by [key] and read as [label], such as a month.
class _Timed {
  final String key;
  final String label;
  const _Timed(this.key, this.label);

  @override
  bool operator ==(Object other) => other is _Timed && other.key == key;

  @override
  int get hashCode => key.hashCode;

  @override
  String toString() => label;
}

/// Reports as tables (§4 Phase 5).
extension Reports on LedgerDatabase {
  static const _live = "v.deleted_at IS NULL AND v.status != 'cancelled'";

  static String periodText(DateTime? from, DateTime to) => from == null
      ? 'As on ${DateHelpers.shortDate.format(to)}'
      : '${DateHelpers.shortDate.format(from)} – ${DateHelpers.shortDate.format(to)}';

  // ---------------------------------------------------------------------------
  // Registers and own reports
  // ---------------------------------------------------------------------------

  Map<ReportField, Object?> _timeCells(DateTime d) {
    final fy = getBusinessProfile().fyStartMonth;
    final day = DateTime(d.year, d.month, d.day);
    final startYear = d.month >= fy ? d.year : d.year - 1;
    final quarter = ((d.month - fy) % 12) ~/ 3 + 1;
    final year = DateHelpers.financialYearForDate(d, startMonth: fy);
    return {
      ReportField.day: day,
      ReportField.month: _Timed('${d.year}-${'${d.month}'.padLeft(2, '0')}', DateHelpers.monthYear.format(d)),
      ReportField.quarter: _Timed('$startYear-$quarter', 'Q$quarter, $year'),
      ReportField.year: _Timed('$startYear', year),
      ReportField.weekday: _Timed('${d.weekday}', DateFormat('EEEE').format(d)),
    };
  }

  /// The two bounds of a query, as text that compares like the stored dates.
  static List<Object?> _bounds(DateTime? from, DateTime? to) => [
        from == null ? '' : _dayText(from),
        to == null ? '9999' : _dayText(DateTime(to.year, to.month, to.day + 1)),
      ];

  /// The plain records of [source] in a period, each with its id.
  List<({String id, Map<ReportField, Object?> cells})> _records(ReportSource source, DateTime? from, DateTime? to) {
    final bounds = _bounds(from, to);
    String text(Object? v) => v as String? ?? '';
    Map<ReportField, Object?> common(Map<String, Object?> r) => {
          ReportField.party: text(r['party_name']),
          ReportField.area: text(r['area_route']),
          ReportField.partyGroup: text(r['party_group']),
          ReportField.staff: text(r['staff']),
          ReportField.branch: text(r['branch_name']),
          ReportField.centre: text(r['centre_name']),
          ReportField.tags: text(r['tags']),
        };
    const names = '''
      p.name AS party_name, p.gstin AS party_gstin, p.area_route, p.party_group,
      f.name AS staff, b.name AS branch_name, c.name AS centre_name''';

    if (source.isBills || source.isItems) {
      final selling = source == ReportSource.sales || source == ReportSource.itemsSold;
      final types = selling
          ? const [VoucherType.saleInvoice, VoucherType.saleDebitNote, VoucherType.salesReturn, VoucherType.creditNote]
          : const [VoucherType.purchaseBill, VoucherType.purchaseReturn, VoucherType.debitNote];
      const joins = '''
        LEFT JOIN parties p ON p.id = i.party_id
        LEFT JOIN vouchers v ON v.id = i.ledger_entry_id
        LEFT JOIN profiles f ON f.id = v.created_by_profile_id
        LEFT JOIN branches b ON b.id = i.branch_id
        LEFT JOIN cost_centres c ON c.id = i.cost_centre_id''';
      final where = '''
        i.deleted_at IS NULL AND i.status NOT IN ('cancelled', 'draft')
        AND i.doc_type IN (${types.map((t) => "'${t.value}'").join(', ')})
        AND i.invoice_date >= ? AND i.invoice_date < ?''';
      if (source.isBills) {
        return [
          for (final r in db.select(
            'SELECT i.*, $names FROM invoices i $joins WHERE $where ORDER BY i.invoice_date, i.created_at;',
            bounds,
          ))
            () {
              final i = Invoice.fromRow(r);
              final less = i.invoiceType.isReturnOrNote;
              Money m(Money v) => less ? -v : v;
              return (
                id: 'bill:${i.id}',
                cells: {
                  ..._timeCells(i.invoiceDate),
                  ...common(r),
                  ReportField.number: i.invoiceNo,
                  ReportField.type: i.invoiceType.label,
                  ReportField.gstin: i.partyGstin,
                  ReportField.mode: i.paymentMode.label,
                  ReportField.status: less ? '' : i.status.label,
                  ReportField.due: less ? null : i.dueDate,
                  ReportField.discount: m(i.discountAmount),
                  ReportField.taxable: m(i.taxableAmount),
                  ReportField.cgst: m(i.cgstTotal),
                  ReportField.sgst: m(i.sgstTotal),
                  ReportField.igst: m(i.igstTotal),
                  ReportField.cess: m(i.cessTotal),
                  ReportField.tax: m(i.cgstTotal + i.sgstTotal + i.igstTotal + i.cessTotal),
                  ReportField.total: m(i.grandTotal),
                  // A credit note is not a debt of its own: it is counted as paid on the bill it is for.
                  ReportField.paid: less ? Money.zero : i.paidAmount,
                  ReportField.unpaid: less ? Money.zero : i.grandTotal - i.paidAmount,
                },
              );
            }(),
        ];
      }
      return [
        for (final r in db.select(
          '''
          SELECT it.*, i.id AS bill_id, i.invoice_no, i.doc_type, i.invoice_date, i.tags, $names,
            COALESCE(m.name, it.item_name) AS item_label, m.unit AS main_unit, m.category AS item_category
          FROM invoice_items it INNER JOIN invoices i ON i.id = it.invoice_id $joins
          LEFT JOIN items m ON m.id = it.item_id
          WHERE $where ORDER BY i.invoice_date, i.created_at, it.sort_order;
          ''',
          bounds,
        ))
          () {
            final l = InvoiceLineItem.fromRow(r);
            final type = VoucherType.fromValue(r['doc_type'] as String?);
            final less = type.isReturnOrNote;
            Money m(Money v) => less ? -v : v;
            // Notes about a price change carry a quantity, but no goods moved.
            final moved = type != VoucherType.creditNote && type != VoucherType.debitNote && type != VoucherType.saleDebitNote;
            final main = r['main_qty_milli'] as int?;
            final quantity = main == null ? l.quantity.milli : main;
            final gross = l.unitPrice.multiplyMilliUnits(l.quantity.milli);
            return (
              id: 'bill:${r['bill_id']}',
              cells: {
                ..._timeCells(DateTime.parse(r['invoice_date'] as String)),
                ...common(r),
                ReportField.number: r['invoice_no'],
                ReportField.type: type.label,
                ReportField.gstin: text(r['party_gstin']),
                ReportField.item: r['item_label'],
                ReportField.itemCategory: text(r['item_category']),
                ReportField.hsn: l.hsnSac,
                ReportField.quantity: r['is_charge'] == 1 || !moved ? QtyMilli.zero : QtyMilli(less ? -quantity : quantity),
                ReportField.unit: main == null ? l.unit : text(r['main_unit']),
                ReportField.rate: l.unitPrice,
                ReportField.discount: m(gross.multiplyBps(l.discountRate.bps) + l.discountFlat + l.billDiscount),
                ReportField.taxable: m(l.taxableValue),
                ReportField.gstRate: l.gstRate,
                ReportField.tax: m(l.cgstAmount + l.sgstAmount + l.igstAmount + l.cessAmount),
                ReportField.total: m(l.lineTotal),
              },
            );
          }(),
      ];
    }

    const joins = '''
      LEFT JOIN profiles f ON f.id = v.created_by_profile_id
      LEFT JOIN branches b ON b.id = v.branch_id''';
    if (source == ReportSource.entries) {
      return [
        for (final r in db.select(
          '''
          SELECT v.*, $names, m.moved, m.accounts FROM vouchers v
          LEFT JOIN parties p ON p.id = v.party_id $joins
          LEFT JOIN cost_centres c ON c.id = v.cost_centre_id
          LEFT JOIN (
            SELECT j.voucher_id, SUM(j.debit_paise - j.credit_paise) AS moved, group_concat(DISTINCT a.name) AS accounts
            FROM journal_lines j INNER JOIN accounts a ON a.id = j.account_id
            WHERE a.payment_account_type IS NOT NULL GROUP BY j.voucher_id
          ) m ON m.voucher_id = v.id
          WHERE $_live AND v.entry_date >= ? AND v.entry_date < ? ORDER BY v.entry_date, v.entry_seq;
          ''',
          bounds,
        ))
          () {
            final v = LedgerEntry.fromRow(r);
            final moved = (r['moved'] as num? ?? 0).toInt();
            return (
              id: 'entry:${v.id}',
              cells: {
                ..._timeCells(v.entryDate),
                ...common(r),
                ReportField.number: v.voucherNo,
                ReportField.type: v.voucherType.label,
                ReportField.account: text(r['accounts']).replaceAll(',', ', '),
                ReportField.category: v.category,
                ReportField.mode: v.paymentMode.label,
                ReportField.reference: v.referenceNo,
                ReportField.note: v.narration,
                ReportField.amount: v.amount,
                ReportField.moneyIn: Money.paise(moved > 0 ? moved : 0),
                ReportField.moneyOut: Money.paise(moved < 0 ? -moved : 0),
              },
            );
          }(),
      ];
    }
    return [
      for (final r in db.select(
        '''
        SELECT v.id AS vid, v.voucher_no, v.voucher_type, v.entry_date, v.category, v.tags, v.narration AS about,
          j.narration AS line_note, j.debit_paise AS dr, j.credit_paise AS cr, a.name AS account_name, a.account_group,
          a.sub_group, $names
        FROM journal_lines j INNER JOIN vouchers v ON v.id = j.voucher_id INNER JOIN accounts a ON a.id = j.account_id
        LEFT JOIN parties p ON p.id = COALESCE(j.party_id, v.party_id) $joins
        LEFT JOIN cost_centres c ON c.id = COALESCE(j.cost_centre_id, v.cost_centre_id)
        WHERE $_live AND v.entry_date >= ? AND v.entry_date < ? ORDER BY v.entry_date, v.entry_seq, j.rowid;
        ''',
        bounds,
      ))
        (
          id: 'entry:${r['vid']}',
          cells: {
            ..._timeCells(DateTime.parse(r['entry_date'] as String)),
            ...common(r),
            ReportField.number: r['voucher_no'],
            ReportField.type: VoucherType.fromValue(r['voucher_type'] as String?).label,
            ReportField.account: r['account_name'],
            ReportField.group: r['account_group'],
            ReportField.subGroup: r['sub_group'],
            ReportField.category: r['category'],
            ReportField.note: text(r['about']).isEmpty ? text(r['line_note']) : r['about'],
            ReportField.debit: Money.paise(r['dr'] as int),
            ReportField.credit: Money.paise(r['cr'] as int),
            // Income grows on the credit side, so that a plus is a plus for expenses and for income.
            ReportField.net: Money.paise(
              r['account_group'] == AccountGroup.expenses.label || r['account_group'] == AccountGroup.assets.label
                  ? (r['dr'] as int) - (r['cr'] as int)
                  : (r['cr'] as int) - (r['dr'] as int),
            ),
          },
        ),
    ];
  }

  static int _compareCells(Object? a, Object? b) {
    if (a == null || b == null) return a == b ? 0 : (a == null ? -1 : 1);
    return switch ((a, b)) {
      (final Money x, final Money y) => x.paise.compareTo(y.paise),
      (final QtyMilli x, final QtyMilli y) => x.milli.compareTo(y.milli),
      (final RateBps x, final RateBps y) => x.bps.compareTo(y.bps),
      (final DateTime x, final DateTime y) => x.compareTo(y),
      (final num x, final num y) => x.compareTo(y),
      (final _Timed x, final _Timed y) => x.key.compareTo(y.key),
      _ => '$a'.toLowerCase().compareTo('$b'.toLowerCase()),
    };
  }

  static Object? _sumOf(ReportField f, Iterable<Map<ReportField, Object?>> rows) {
    if (f.kind == ColumnKind.quantity) {
      // Kilos and pieces do not add up.
      if ({for (final r in rows) r[ReportField.unit]}.length > 1) return null;
      return QtyMilli(rows.fold(0, (t, r) => t + (r[f] as QtyMilli).milli));
    }
    return rows.fold<Money>(Money.zero, (t, r) => t + (r[f] as Money));
  }

  /// Runs [spec] over a period. Every row knows what it stands for: "bill:…", "entry:…", or "group:…"
  /// with the filters that show its records.
  ReportTable runReport(ReportSpec spec, {DateTime? from, DateTime? to}) {
    final rows = [
      for (final r in _records(spec.source, from, to))
        if (spec.filters.every((f) => f.matches(r.cells[f.field]))) r,
    ];
    ReportColumn column(ReportField f) => ReportColumn(f.label, kind: f.kind, flex: f.flex);
    Object? plain(Object? v) => v is _Timed ? v.label : v;
    final about = [
      periodText(from, to ?? clock()),
      for (final f in spec.filters)
        if (!(f.rule == FilterRule.atLeast && f.value == '0.01')) f.text,
    ].join(' · ');

    if (spec.groupBy.isEmpty) {
      final columns = spec.columns;
      if (spec.sortBy != null) {
        final sign = spec.descending ? -1 : 1;
        // Same values stay in the order of the books.
        final at = {for (final (i, r) in rows.indexed) r: i};
        rows.sort((a, b) {
          final c = _compareCells(a.cells[spec.sortBy], b.cells[spec.sortBy]) * sign;
          return c != 0 ? c : at[a]!.compareTo(at[b]!);
        });
      }
      return ReportTable(
        title: spec.title,
        about: about,
        columns: [for (final f in columns) column(f)],
        rows: [for (final r in rows) [for (final f in columns) plain(r.cells[f])]],
        totals: rows.isEmpty || !columns.any((f) => f.isSum)
            ? null
            : [
                for (final (i, f) in columns.indexed)
                  f.isSum ? _sumOf(f, rows.map((r) => r.cells)) : (i == 0 ? 'Total' : null),
              ],
        ids: [for (final r in rows) r.id],
      );
    }

    final groups = <String, List<Map<ReportField, Object?>>>{};
    for (final r in rows) {
      final key = [
        for (final f in spec.groupBy) r.cells[f] is _Timed ? (r.cells[f]! as _Timed).key : ReportTable.text(r.cells[f]).toLowerCase(),
      ].join('\u0000');
      (groups[key] ??= []).add(r.cells);
    }
    final sums = [
      for (final f in spec.columns)
        if ((f.isSum || f == ReportField.unit) && !spec.groupBy.contains(f)) f,
    ];
    Object? unitOf(List<Map<ReportField, Object?>> g) {
      final units = {for (final r in g) r[ReportField.unit]};
      return units.length == 1 ? units.single : null;
    }

    final lines = [
      for (final g in groups.values)
        (
          keys: [for (final f in spec.groupBy) g.first[f]],
          sums: [for (final f in sums) f == ReportField.unit ? unitOf(g) : _sumOf(f, g)],
          count: g.length,
        ),
    ];
    final sortAt = spec.sortBy == null ? -1 : sums.indexOf(spec.sortBy!);
    final sortKey = spec.sortBy == null ? -1 : spec.groupBy.indexOf(spec.sortBy!);
    lines.sort((a, b) {
      final sign = spec.descending ? -1 : 1;
      if (sortAt >= 0) {
        final c = _compareCells(a.sums[sortAt], b.sums[sortAt]) * sign;
        if (c != 0) return c;
      }
      if (sortKey >= 0) {
        final c = _compareCells(a.keys[sortKey], b.keys[sortKey]) * sign;
        if (c != 0) return c;
      }
      for (var i = 0; i < a.keys.length; i++) {
        final c = _compareCells(a.keys[i], b.keys[i]);
        if (c != 0) return c;
      }
      return 0;
    });
    Object? named(ReportField f, Object? v) => ReportTable.text(v).isEmpty ? '(none)' : plain(v);
    return ReportTable(
      title: spec.title,
      about: about,
      columns: [
        for (final f in spec.groupBy) column(f),
        const ReportColumn('Records', kind: ColumnKind.number),
        for (final f in sums) column(f),
      ],
      rows: [
        for (final l in lines)
          [for (final (i, f) in spec.groupBy.indexed) named(f, l.keys[i]), l.count, ...l.sums],
      ],
      totals: rows.isEmpty
          ? null
          : [
              for (var i = 0; i < spec.groupBy.length; i++) i == 0 ? 'Total' : null,
              rows.length,
              for (final f in sums) f == ReportField.unit ? null : _sumOf(f, rows.map((r) => r.cells)),
            ],
      ids: [
        for (final l in lines)
          'group:${jsonEncode([
                for (final (i, f) in spec.groupBy.indexed)
                  ReportFilter(f, FilterRule.isExactly, ReportTable.text(l.keys[i])).toJson(),
              ])}',
      ],
    );
  }

  /// The values a field has, to choose a filter from.
  List<String> getFieldValues(ReportSource source, ReportField field) {
    final out = <String>{};
    for (final r in _records(source, null, null)) {
      final v = ReportTable.text(r.cells[field]);
      field == ReportField.tags ? out.addAll(v.split(',').map((t) => t.trim())) : out.add(v);
    }
    return out.where((v) => v.isNotEmpty).toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  }

  List<ReportSpec> getSavedReports() => [
        for (final r in db.select('SELECT * FROM saved_reports ORDER BY name COLLATE NOCASE;'))
          ReportSpec.fromJson(r['id'] as String, r['name'] as String, r['spec_json'] as String),
      ];

  String saveReport(ReportSpec s) => _runInTransaction(() {
        final name = s.title.trim();
        if (name.isEmpty) throw const FinancialIntegrityException('Give the report a name.');
        if (s.columns.isEmpty) throw const FinancialIntegrityException('Choose at least one column.');
        final id = s.id.isEmpty ? newUuid() : s.id;
        s.id.isEmpty
            ? _insertRow('saved_reports', {
                'id': id, 'name': name, 'spec_json': s.toJson(), 'created_at': clock().toIso8601String(), //
              })
            : _updateRow('saved_reports', id, {'name': name, 'spec_json': s.toJson()});
        return id;
      });

  void deleteReport(String id) => _runInTransaction(() => db.execute('DELETE FROM saved_reports WHERE id = ?;', [id]));

  // ---------------------------------------------------------------------------
  // Books of one account or party
  // ---------------------------------------------------------------------------

  /// Everything on one account, or on one party, with what was left after each entry: a cash book, a
  /// bank book, a ledger or a statement.
  ReportTable getAccountBook({String? accountId, String? partyId, DateTime? from, DateTime? to}) {
    assert((accountId == null) != (partyId == null));
    final isParty = partyId != null;
    final column = isParty ? 'j.party_id' : 'j.account_id';
    final id = partyId ?? accountId!;
    final bounds = _bounds(from, to);
    // A profile without the opening voucher of its own still starts from the right amount.
    var left = (db.select(
      'SELECT COALESCE(SUM(j.debit_paise - j.credit_paise), 0) AS n FROM journal_lines j INNER JOIN vouchers v ON v.id = j.voucher_id '
      'WHERE $column = ? AND $_live AND v.entry_date < ?;',
      [id, bounds.first],
    ).first['n'] as num)
        .toInt();
    final account = accountId == null ? null : LedgerAccount.fromRow(_requireRow('accounts', accountId, 'account'));
    final party = partyId == null ? null : Party.fromRow(_requireRow('parties', partyId, 'party'));
    final onCredit = account != null && account.normalSide == 'credit';
    Money balance(int n) => Money.paise(onCredit ? -n : n);
    final cash = account?.isPaymentAccount ?? false;

    final rows = <List<Object?>>[
      [from, '', 'Opening balance', null, null, balance(left)],
    ];
    final ids = <String?>[null];
    var dr = 0, cr = 0;
    for (final r in db.select(
      '''
      SELECT v.*, p.name AS party_name, SUM(j.debit_paise) AS dr, SUM(j.credit_paise) AS cr,
        (SELECT group_concat(DISTINCT a.name) FROM journal_lines o INNER JOIN accounts a ON a.id = o.account_id
          WHERE o.voucher_id = v.id AND o.account_id NOT IN (SELECT account_id FROM journal_lines x WHERE x.voucher_id = v.id AND ${isParty ? 'x.party_id' : 'x.account_id'} = ?1)) AS others
      FROM journal_lines j INNER JOIN vouchers v ON v.id = j.voucher_id LEFT JOIN parties p ON p.id = v.party_id
      WHERE $column = ?1 AND $_live AND v.entry_date >= ?2 AND v.entry_date < ?3
      GROUP BY v.id ORDER BY (v.voucher_type = 'opening') DESC, v.entry_date, v.entry_seq;
      ''',
      [id, ...bounds],
    )) {
      final v = LedgerEntry.fromRow(r);
      // Money moved within one party, such as a set-off, changes nothing here.
      final d = (r['dr'] as num).toInt(), c = (r['cr'] as num).toInt(), net = d - c;
      final debit = net > 0 ? net : 0, credit = net < 0 ? -net : 0;
      left += net;
      dr += debit;
      cr += credit;
      rows.add([
        v.entryDate,
        v.voucherNo,
        [
          isParty ? v.voucherType.label : (v.partyName ?? (r['others'] as String? ?? '').replaceAll(',', ', ')),
          v.narration,
          v.referenceNo,
        ].where((t) => t.isNotEmpty).toSet().join(' · '),
        debit == 0 ? null : Money.paise(debit),
        credit == 0 ? null : Money.paise(credit),
        balance(left),
      ]);
      ids.add(v.invoiceId != null && v.voucherType.isInvoice ? 'bill:${v.invoiceId}' : 'entry:${v.id}');
    }
    return ReportTable(
      title: party == null ? account!.name : 'Statement of ${party.name}',
      about: periodText(from, to ?? clock()),
      columns: [
        const ReportColumn('Date', kind: ColumnKind.date),
        const ReportColumn('Number'),
        const ReportColumn('About', flex: 2.4),
        ReportColumn(cash ? 'Money in' : 'Debit', kind: ColumnKind.money),
        ReportColumn(cash ? 'Money out' : 'Credit', kind: ColumnKind.money),
        const ReportColumn('Balance', kind: ColumnKind.money),
      ],
      rows: rows,
      ids: ids,
      bold: const {0},
      totals: [null, null, 'Closing balance', Money.paise(dr), Money.paise(cr), balance(left)],
    );
  }

  // ---------------------------------------------------------------------------
  // Statements
  // ---------------------------------------------------------------------------

  ReportTable getTrialBalanceTable(DateTime day) {
    final t = getTrialBalance(asOfDate: day);
    final ids = {for (final r in db.select('SELECT id, code FROM accounts;')) r['code'] as String: r['id'] as String};
    return ReportTable(
      title: 'Trial balance',
      about: periodText(null, day),
      columns: const [
        ReportColumn('Code', flex: 0.7), ReportColumn('Account', flex: 1.8), ReportColumn('Group', flex: 1.3),
        ReportColumn('Debit', kind: ColumnKind.money), ReportColumn('Credit', kind: ColumnKind.money), //
      ],
      rows: [
        for (final r in t.rows)
          [r.accountCode, r.accountName, r.groupName, r.debit.isZero ? null : r.debit, r.credit.isZero ? null : r.credit],
      ],
      totals: ['', 'Total', '', t.totalDebit, t.totalCredit],
      ids: [for (final r in t.rows) 'account:${ids[r.accountCode]}'],
    );
  }

  static Money _pick(Map<String, Money> m, String name) => m[name] ?? Money.zero;

  /// Income less costs for each of [periods] next to each other, and the change when there are two.
  ReportTable getProfitTable(List<({DateTime from, DateTime to})> periods) {
    final all = [for (final p in periods) getProfitAndLoss(startDate: p.from, endDate: p.to)];
    final accounts = {
      for (final r in db.select('SELECT name, code, sub_group, account_group FROM accounts ORDER BY code;'))
        r['name'] as String: (code: r['code'] as String, expense: r['account_group'] == 'Expenses'),
    };
    final rows = <List<Object?>>[];
    final bold = <int>{};
    void line(String name, List<Money> values, {bool strong = false}) {
      if (!strong && values.every((v) => v.isZero)) return;
      if (strong) bold.add(rows.length);
      rows.add([name, ...values, if (values.length == 2) values[0] - values[1]]);
    }

    List<Money> of(Money Function(ProfitAndLossReport) f) => [for (final p in all) f(p)];
    void accountLines(bool Function(String code, bool expense) test) {
      for (final MapEntry(:key, value: a) in accounts.entries) {
        if (test(a.code, a.expense)) line('  $key', of((p) => _pick(a.expense ? p.expenseByCategory : p.incomeByCategory, key)));
      }
    }

    const goods = {SystemAccountCodes.purchases, SystemAccountCodes.purchaseReturn};
    const selling = {SystemAccountCodes.sales, SystemAccountCodes.salesReturn};
    accountLines((code, expense) => selling.contains(code));
    line('Sales', of((p) => p.totalSales), strong: true);
    line('  Stock at the start', of((p) => p.openingStock));
    accountLines((code, expense) => goods.contains(code));
    line('  Less: stock at the end', of((p) => -p.closingStock));
    line('Cost of the goods sold', of((p) => p.costOfGoods), strong: true);
    line('Gross profit', of((p) => p.grossProfit), strong: true);
    accountLines((code, expense) => !expense && !selling.contains(code));
    line('Other income', of((p) => p.otherIncome), strong: true);
    accountLines((code, expense) => expense && !goods.contains(code));
    line('Expenses', of((p) => p.operatingExpenses), strong: true);
    final result = of((p) => p.netProfit);
    return ReportTable(
      title: 'Profit and loss',
      about: periodText(periods.first.from, periods.first.to),
      columns: [
        const ReportColumn('', flex: 2.4),
        for (final p in periods)
          ReportColumn(periods.length == 1 ? 'Amount' : periodText(p.from, p.to), kind: ColumnKind.money),
        if (periods.length == 2) const ReportColumn('Change', kind: ColumnKind.money),
      ],
      rows: rows,
      bold: bold,
      totals: [
        result.first.isNegative ? 'Net loss' : 'Net profit', ...result,
        if (result.length == 2) result[0] - result[1], //
      ],
    );
  }

  ReportTable getBalanceSheetTable(List<DateTime> days) {
    final all = [for (final d in days) getBalanceSheet(asOfDate: d)];
    final rows = <List<Object?>>[];
    final bold = <int>{};
    void line(String name, List<Money> values, {bool strong = false}) {
      if (!strong && values.every((v) => v.isZero)) return;
      if (strong) bold.add(rows.length);
      rows.add([name, ...values, if (values.length == 2) values[0] - values[1]]);
    }

    void part(String title, List<BalanceSheetRow> Function(BalanceSheetReport) of, {Money Function(BalanceSheetReport)? also}) {
      final groups = <String, Set<String>>{};
      for (final r in all) {
        for (final x in of(r)) {
          (groups[x.subGroup] ??= {}).add(x.name);
        }
      }
      Money sum(BalanceSheetReport r, bool Function(BalanceSheetRow) test) =>
          of(r).where(test).fold(Money.zero, (t, x) => t + x.amount);
      line(title, [for (final r in all) sum(r, (_) => true) + (also?.call(r) ?? Money.zero)], strong: true);
      for (final MapEntry(key: group, value: names) in groups.entries) {
        for (final n in names) {
          line('  $n', [for (final r in all) sum(r, (x) => x.name == n && x.subGroup == group)]);
        }
      }
    }

    part('What the business has', (r) => r.assets);
    part('What it owes others', (r) => r.liabilities);
    part("The owner's part", (r) => r.equity, also: (r) => r.netProfitOrLoss);
    line('  Profit so far', [for (final r in all) r.netProfitOrLoss]);
    return ReportTable(
      title: 'Balance sheet',
      about: periodText(null, days.first),
      columns: [
        const ReportColumn('', flex: 2.4),
        for (final d in days)
          ReportColumn(days.length == 1 ? 'Amount' : DateHelpers.shortDate.format(d), kind: ColumnKind.money),
        if (days.length == 2) const ReportColumn('Change', kind: ColumnKind.money),
      ],
      rows: rows,
      bold: bold,
      totals: [
        'Owed to others and the owner', for (final r in all) r.totalLiabilitiesAndEquity,
        if (all.length == 2) all[0].totalLiabilitiesAndEquity - all[1].totalLiabilitiesAndEquity, //
      ],
    );
  }

  /// Where the money in cash and bank came from and went (a cash flow statement by the direct method).
  /// Each entry that moves money is told by its other side.
  ReportTable getCashFlow(DateTime from, DateTime to) {
    const parts = ['From running the business', 'From buying and selling assets', 'From loans and the owner'];
    final sums = [<String, int>{}, <String, int>{}, <String, int>{}];
    for (final r in db.select(
      '''
      SELECT a.code, a.name, a.account_group, a.sub_group, SUM(j.credit_paise - j.debit_paise) AS n,
        SUM(CASE WHEN j.credit_paise > j.debit_paise THEN j.credit_paise - j.debit_paise ELSE 0 END) AS came,
        SUM(CASE WHEN j.debit_paise > j.credit_paise THEN j.debit_paise - j.credit_paise ELSE 0 END) AS went
      FROM journal_lines j INNER JOIN vouchers v ON v.id = j.voucher_id INNER JOIN accounts a ON a.id = j.account_id
      WHERE $_live AND v.entry_date >= ? AND v.entry_date < ? AND a.payment_account_type IS NULL
        AND EXISTS (SELECT 1 FROM journal_lines m INNER JOIN accounts ma ON ma.id = m.account_id
          WHERE m.voucher_id = v.id AND ma.payment_account_type IS NOT NULL)
      GROUP BY a.id ORDER BY a.code;
      ''',
      _bounds(from, to),
    )) {
      final code = r['code'] as String, sub = (r['sub_group'] as String).toLowerCase();
      final part = code == SystemAccountCodes.assetProfit ||
              code == SystemAccountCodes.assetLoss ||
              sub.contains('fixed assets') ||
              sub == 'loans given'
          ? 1
          : r['account_group'] == 'Equity' || sub.contains('loan') || code == SystemAccountCodes.interestPaid
              ? 2
              : 0;
      final into = sums[part];
      void add(String name, Object? n) => into[name] = (into[name] ?? 0) + (n as num).toInt();
      if (code == SystemAccountCodes.sundryDebtors) {
        add('Received from customers', r['came']);
        add('Paid back to customers', -(r['went'] as num));
      } else if (code == SystemAccountCodes.sundryCreditors) {
        add('Paid to suppliers', -(r['went'] as num));
        add('Received from suppliers', r['came']);
      } else {
        add(code == SystemAccountCodes.openingBalanceEquity ? 'Balances the file started with' : r['name'] as String, r['n']);
      }
    }
    Money cashOn(DateTime day) => [
          for (final a in db.select('SELECT id FROM accounts WHERE payment_account_type IS NOT NULL;'))
            _balanceOf(a['id'] as String, until: day),
        ].fold(Money.zero, (t, m) => t + m);
    final rows = <List<Object?>>[];
    final bold = <int>{};
    void strong(String name, Money m) {
      bold.add(rows.length);
      rows.add([name, m]);
    }

    strong('Cash and bank at the start', cashOn(DateTime(from.year, from.month, from.day - 1)));
    for (final (i, title) in parts.indexed) {
      final lines = sums[i].entries.where((e) => e.value != 0).toList();
      if (lines.isEmpty) continue;
      strong(title, Money.paise(lines.fold(0, (t, e) => t + e.value)));
      for (final e in lines) {
        rows.add(['  ${e.key}', Money.paise(e.value)]);
      }
    }
    return ReportTable(
      title: 'Cash flow',
      about: periodText(from, to),
      columns: const [ReportColumn('', flex: 2.4), ReportColumn('Amount', kind: ColumnKind.money)],
      rows: rows,
      bold: bold,
      totals: ['Cash and bank at the end', cashOn(to)],
    );
  }

  ReportTable getAgeingTable({required bool receivables}) {
    final rows = getAgingReport(receivables: receivables);
    Money sum(Money Function(AgingRow) f) => rows.fold(Money.zero, (t, r) => t + f(r));
    Money total(AgingRow r) => r.currentAmount + r.days1To30 + r.days31To60 + r.days61To90 + r.days90Plus;
    return ReportTable(
      title: receivables ? 'To collect, by age' : 'To pay, by age',
      about: 'Days after the due date, as on ${DateHelpers.shortDate.format(clock())}',
      columns: const [
        ReportColumn('Party', flex: 1.8), ReportColumn('Not due yet', kind: ColumnKind.money),
        ReportColumn('1–30 days', kind: ColumnKind.money), ReportColumn('31–60 days', kind: ColumnKind.money),
        ReportColumn('61–90 days', kind: ColumnKind.money), ReportColumn('Over 90 days', kind: ColumnKind.money),
        ReportColumn('Total', kind: ColumnKind.money), ReportColumn('Oldest, days', kind: ColumnKind.number), //
      ],
      rows: [
        for (final r in rows)
          [
            r.partySummary.party.name, r.currentAmount, r.days1To30, r.days31To60, r.days61To90, r.days90Plus,
            total(r), r.maxOverdueDays, //
          ],
      ],
      totals: [
        'Total', sum((r) => r.currentAmount), sum((r) => r.days1To30), sum((r) => r.days31To60),
        sum((r) => r.days61To90), sum((r) => r.days90Plus), sum(total), null, //
      ],
      ids: [for (final r in rows) 'party:${r.partySummary.party.id}'],
    );
  }

  /// Entries and bills that were cancelled or deleted, by whom and why.
  ReportTable getUndoneTable(DateTime from, DateTime to) => ReportTable(
        title: 'Cancelled and deleted',
        about: periodText(from, to),
        columns: const [
          ReportColumn('Date', kind: ColumnKind.date), ReportColumn('Number'), ReportColumn('Kind'),
          ReportColumn('Party', flex: 1.5), ReportColumn('Amount', kind: ColumnKind.money), ReportColumn('What'),
          ReportColumn('By'), ReportColumn('Why', flex: 1.6), //
        ],
        rows: [
          for (final r in _undone(from, to))
            [
              DateTime.parse(r['entry_date'] as String), r['voucher_no'],
              VoucherType.fromValue(r['voucher_type'] as String?).label, r['party_name'] ?? '',
              Money.paise(r['amount_paise'] as int), r['deleted_at'] == null ? 'Cancelled' : 'Deleted',
              r['deleted_by'] ?? r['cancelled_by'] ?? '', r['delete_reason'] ?? r['cancel_reason'] ?? '', //
            ],
        ],
      );

  List<Map<String, Object?>> _undone(DateTime from, DateTime to) => db.select(
        '''
        SELECT v.*, p.name AS party_name, i.cancel_reason, (
          SELECT e.profile_name FROM audit_logs e WHERE e.entity_id IN (v.id, v.invoice_id) AND e.event_type LIKE '%CANCEL%'
          ORDER BY e.created_at DESC LIMIT 1
        ) AS cancelled_by
        FROM vouchers v LEFT JOIN parties p ON p.id = v.party_id LEFT JOIN invoices i ON i.id = v.invoice_id
        WHERE (v.deleted_at IS NOT NULL OR v.status = 'cancelled') AND v.entry_date >= ? AND v.entry_date < ?
        ORDER BY v.entry_date, v.entry_seq;
        ''',
        _bounds(from, to),
      );
}

/// What is coming, for the first page.
extension Outlook on LedgerDatabase {
  /// Cash and bank over the next four weeks if bills, loans and regular costs are paid on their day.
  /// What is late counts as this week.
  List<ForecastStep> getForecast({int weeks = 4}) {
    final now = clock();
    final today = DateTime(now.year, now.month, now.day);
    final into = List.filled(weeks, 0), out = List.filled(weeks, 0);
    void add(DateTime due, Money m, {required bool incoming}) {
      final days = DateTime.utc(due.year, due.month, due.day).difference(DateTime.utc(today.year, today.month, today.day)).inDays;
      final week = days < 0 ? 0 : days ~/ 7;
      if (week >= weeks || !m.isPositive) return;
      (incoming ? into : out)[week] += m.paise;
    }

    for (final d in getDueAmounts()) {
      add(d.due, d.unpaid, incoming: d.owedToUs);
    }
    for (final l in getLoans()) {
      if (l.isClosed) continue;
      for (final i in Schedules.plan(l).take(3)) {
        add(i.due, i.total, incoming: !l.isTaken);
      }
    }
    for (final s in getSpreadCosts()) {
      if (s.kind == SpreadKind.accrued && !s.isDone) add(today, s.total, incoming: false);
    }
    final end = DateTime(today.year, today.month, today.day + weeks * 7);
    for (final r in getRecurringKhataRules()) {
      final cash = r.voucherType == VoucherType.cashIn || r.voucherType == VoucherType.cashOut;
      if (!r.isActive || !cash) continue;
      var next = r.nextRunDate;
      for (var i = 0; i < weeks * 7 && next.isBefore(end); i++) {
        if (r.endDate != null && next.isAfter(r.endDate!)) break;
        add(next, r.amount, incoming: r.voucherType == VoucherType.cashIn);
        next = DateHelpers.nextOccurrence(next, r.frequency, r.anchorDay);
      }
    }
    var left = getPaymentAccounts(includeArchived: true).fold(0, (t, a) => t + a.currentBalance.paise);
    return [
      for (var i = 0; i < weeks; i++)
        () {
          left += into[i] - out[i];
          final until = DateTime(today.year, today.month, today.day + i * 7 + 6);
          return ForecastStep(
            label: i == 0 ? 'Next 7 days' : 'To ${DateHelpers.compactDate.format(until)}',
            until: until,
            moneyIn: Money.paise(into[i]),
            moneyOut: Money.paise(out[i]),
            left: Money.paise(left),
          );
        }(),
    ];
  }

  List<BookAlert> getAlerts() {
    final now = clock();
    final today = DateTime(now.year, now.month, now.day);
    String day(DateTime d) => DateHelpers.compactDate.format(d);
    String count(int n, String one, String many) => n == 1 ? '1 $one' : '$n $many';
    final out = <BookAlert>[];
    final profile = getBusinessProfile();

    final asked = getPendingExpenses();
    if (asked.isNotEmpty) {
      out.add(BookAlert('approval', count(asked.length, 'expense waits for a yes', 'expenses wait for a yes'),
          asked.fold(Money.zero, (t, p) => t + p.amount).format()));
    }
    final due = getDueAmounts();
    Money late(bool ours) => due.where((d) => d.owedToUs == ours && d.due.isBefore(today)).fold(Money.zero, (t, d) => t + d.unpaid);
    if (late(true).isPositive) out.add(BookAlert('overdue', '${late(true).format()} is late to come in', 'Collect today', isUrgent: true));
    if (late(false).isPositive) out.add(BookAlert('to_pay', '${late(false).format()} is late to be paid', 'To suppliers', isUrgent: true));

    final msme = getMsmeBills().where((b) => b.daysLeft(now) <= 7).toList();
    if (msme.isNotEmpty) {
      final first = msme.first;
      out.add(BookAlert(
        'msme',
        count(msme.length, 'bill of a small supplier must be paid', 'bills of small suppliers must be paid'),
        '${first.partyName}: ${first.daysLeft(now) < 0 ? 'the last day was' : 'by'} ${day(first.lastDay)}',
        isUrgent: first.daysLeft(now) <= 2,
      ));
    }
    if (profile.gstEnabled) {
      for (final g in GstDates.upcoming(now, composition: profile.compositionScheme, quarterly: getBillSettings().filesQuarterly, stateCode: profile.stateCode)) {
        out.add(BookAlert('gst', '${g.name} by ${day(g.lastDay)}', g.about, isUrgent: g.daysLeft(now) <= 2));
      }
    }
    for (final l in getLoans()) {
      final next = l.nextDue;
      if (next == null || next.isAfter(DateTime(today.year, today.month, today.day + 7))) continue;
      out.add(BookAlert('loan', 'Instalment of ${l.name}', 'Due ${day(next)}', isUrgent: next.isBefore(today)));
    }
    for (final a in getPaymentAccounts()) {
      if (a.currentBalance < -a.overdraftLimit) {
        out.add(BookAlert('overdraft', '${a.name} is at ${a.currentBalance.format()}',
            a.overdraftLimit.isZero ? 'Below zero' : 'Over its limit of ${a.overdraftLimit.format()}', isUrgent: true));
      }
    }
    final over = getPartySummaries().where((p) => p.isOverCreditLimit).toList();
    if (over.isNotEmpty) {
      out.add(BookAlert('credit_limit', count(over.length, 'party is over its credit limit', 'parties are over their credit limit'),
          over.take(3).map((p) => p.party.name).join(', ')));
    }
    final low = getItems().where((s) => s.isLow).toList();
    if (low.isNotEmpty) {
      out.add(BookAlert('low_stock', count(low.length, 'item is running out', 'items are running out'),
          low.take(3).map((s) => s.item.name).join(', ')));
    }
    final work = getMonthEndWork();
    if (work.isNotEmpty) {
      out.add(BookAlert('month_end', count(work.length, 'month-end entry to make', 'month-end entries to make'), work.first.title));
    }
    return out;
  }
}
