part of 'ledger_database.dart';

/// Counter sales and the cash count of the day (§4 Phase 4, POS).
extension Counter on LedgerDatabase {
  /// The customer of bills where nobody asked for a name. Made the first time it is needed.
  String walkInPartyId() => _runInTransaction(() {
        final id = getSetting('walk_in_party');
        if (id != null && db.select('SELECT 1 FROM parties WHERE id = ?;', [id]).isNotEmpty) return id;
        final made = saveParty(name: 'Cash customer', stateCode: getBusinessProfile().stateCode);
        setSetting('walk_in_party', made);
        return made;
      });

  /// Saves a counter bill with its payments. [heldId] is the bill put aside earlier, if it was.
  String saveCounterSale(BillDraft d, List<Tender> tenders, {String? heldId, String? idempotencyKey}) =>
      _runInTransaction(() {
        if ((idempotencyKey ?? '').isNotEmpty) {
          final dup = db.select('SELECT id FROM invoices WHERE idempotency_key = ?;', [idempotencyKey]);
          if (dup.isNotEmpty) return dup.first['id'] as String;
        }
        final total = totalsOf(d).grandTotal;
        final paid = tenders.fold(Money.zero, (t, x) => t + x.amount);
        if (paid > total) throw const FinancialIntegrityException('That is more than the bill.');
        if (paid < total && d.partyId == getSetting('walk_in_party')) {
          throw const FinancialIntegrityException('Choose the customer to sell on credit.');
        }
        final id = saveBill(d, id: heldId, idempotencyKey: idempotencyKey);
        final number = getInvoiceById(id)!.invoiceNo;
        for (final t in tenders.where((t) => t.amount.isPositive)) {
          recordPayment(
            partyId: d.partyId,
            received: true,
            amount: t.amount,
            date: d.date,
            mode: t.mode,
            referenceNo: t.reference.trim().isEmpty ? number : t.reference.trim(),
            narration: 'Payment against $number',
            bills: {id: t.amount},
            recordedWithBill: id,
            branchId: d.branchId,
          );
        }
        return id;
      });

  /// Counter bills put aside to finish later, newest first.
  List<Invoice> getHeldBills() => [
        for (final b in findBills(types: {VoucherType.saleInvoice}))
          if (b.isCounterSale && b.isDraft) b,
      ];

  Money _accountBalance(String accountId) => Money.paise((db.select(
        'SELECT COALESCE(SUM(j.debit_paise - j.credit_paise), 0) AS n FROM journal_lines j '
        "INNER JOIN vouchers v ON v.id = j.voucher_id WHERE j.account_id = ? AND v.deleted_at IS NULL AND v.status != 'cancelled';",
        [accountId],
      ).first['n'] as num).toInt());

  CounterDay _counterDay(Map<String, Object?> r) {
    final summary = (jsonDecode(r['summary_json'] as String) as Map).cast<String, Object?>();
    final open = r['closed_at'] == null;
    final opened = r['opened_at'] as String;
    final live = !open
        ? null
        : db.select(
            '''
            SELECT COUNT(*) AS n, COALESCE(SUM(grand_total_paise), 0) AS total FROM invoices
            WHERE is_counter_sale = 1 AND doc_type = 'sale_invoice' AND status NOT IN ('draft', 'cancelled')
              AND deleted_at IS NULL AND updated_at >= ?;
            ''',
            [opened],
          ).first;
    final received = !open
        ? (summary['received'] as Map? ?? const {}).cast<String, int>()
        : {
            for (final p in db.select(
              '''
              SELECT v.payment_mode, SUM(v.amount_paise) AS total FROM vouchers v
              INNER JOIN invoices i ON i.id = v.invoice_id
              WHERE v.voucher_type = 'you_got' AND v.deleted_at IS NULL AND v.status != 'cancelled'
                AND i.is_counter_sale = 1 AND v.created_at >= ? GROUP BY v.payment_mode;
              ''',
              [opened],
            ))
              p['payment_mode'] as String: p['total'] as int,
          };
    final opening = Money.paise(r['opening_paise'] as int);
    return CounterDay(
      id: r['id'] as String,
      accountId: r['account_id'] as String,
      openedAt: DateTime.parse(opened),
      openedBy: r['opened_by'] as String,
      opening: opening,
      openingCount: decodeCashCount(r['opening_count_json'] as String),
      closedAt: DateTime.tryParse((r['closed_at'] as String?) ?? ''),
      closedBy: r['closed_by'] as String,
      closing: r['closing_paise'] == null ? null : Money.paise(r['closing_paise'] as int),
      closingCount: decodeCashCount(r['closing_count_json'] as String),
      expected: open
          ? opening + _accountBalance(r['account_id'] as String) - Money.paise(summary['bookAtOpening'] as int)
          : Money.paise(r['expected_paise'] as int),
      billCount: (live?['n'] ?? summary['bills']) as int? ?? 0,
      sales: Money.paise((live?['total'] ?? summary['sales']) as int? ?? 0),
      received: {for (final e in received.entries) PaymentMode.fromValue(e.key): Money.paise(e.value)},
      note: r['note'] as String,
    );
  }

  CounterDay? getOpenCounterDay() => db
      .select('SELECT * FROM counter_days WHERE closed_at IS NULL ORDER BY opened_at DESC LIMIT 1;')
      .map(_counterDay)
      .firstOrNull;

  List<CounterDay> getCounterDays({int limit = 60}) =>
      [for (final r in db.select('SELECT * FROM counter_days ORDER BY opened_at DESC LIMIT ?;', [limit])) _counterDay(r)];

  String openCounterDay({required String accountId, required Money opening, CashCount count = const {}}) =>
      _runInTransaction(() {
        if (getOpenCounterDay() != null) {
          throw const FinancialIntegrityException('The day is open already. Close it first.');
        }
        final id = newUuid();
        _insertRow('counter_days', {
          'id': id,
          'account_id': accountId,
          'opened_at': clock().toIso8601String(),
          'opened_by': _activeProfileName,
          'opening_paise': opening.paise,
          'opening_count_json': encodeCashCount(count),
          'summary_json': jsonEncode({'bookAtOpening': _accountBalance(accountId).paise}),
        });
        recordAuditEvent(eventType: 'COUNTER_OPENED', summary: 'Opened the day with ${opening.format()} in the drawer');
        return id;
      });

  /// Closes the day. With [bookDifference], what is missing (or too much) becomes an expense (or
  /// income), so that the cash in the books is the cash in the drawer again.
  void closeCounterDay({
    required Money counted,
    CashCount count = const {},
    bool bookDifference = false,
    String note = '',
  }) =>
      _runInTransaction(() {
        final day = getOpenCounterDay();
        if (day == null) throw const FinancialIntegrityException('The day is not open.');
        final difference = counted - day.expected;
        String? voucher;
        if (bookDifference && !difference.isZero) {
          voucher = addLedgerEntry(
            voucherType: difference.isNegative ? VoucherType.cashOut : VoucherType.cashIn,
            amount: difference.abs(),
            accountId: day.accountId,
            category: difference.isNegative ? 'Cash short' : 'Cash over',
            narration: 'Counted ${counted.format()}, expected ${day.expected.format()}',
          );
        }
        _updateRow('counter_days', day.id, {
          'closed_at': clock().toIso8601String(),
          'closed_by': _activeProfileName,
          'closing_paise': counted.paise,
          'closing_count_json': encodeCashCount(count),
          'expected_paise': day.expected.paise,
          'difference_voucher_id': voucher,
          'summary_json': jsonEncode({
            'bills': day.billCount,
            'sales': day.sales.paise,
            'received': {for (final e in day.received.entries) e.key.value: e.value.paise},
          }),
          'note': note.trim(),
        });
        recordAuditEvent(
          eventType: 'COUNTER_CLOSED',
          summary: 'Closed the day: counted ${counted.format()}, expected ${day.expected.format()}',
        );
      });
}
