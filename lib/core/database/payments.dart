part of 'ledger_database.dart';

/// Payments over one or more bills, discounts, TDS, cheques and recurring bills (§4 Phase 3).
extension Payments on LedgerDatabase {
  /// Money received from a party, or paid to one.
  ///
  /// [bills] says how much goes to which bill. Without it the payment settles the oldest unpaid
  /// amounts first, and what is left over is an advance that the next bill uses up.
  ///
  /// [discount] is given (or got) on top, and [tds] is tax the payer keeps back: both count as paid,
  /// each as an entry of its own.
  ///
  /// A cheque dated after today is only noted in the cheque list. Returns the id of the payment, or
  /// null for such a cheque.
  String? recordPayment({
    required String partyId,
    required bool received,
    required Money amount,
    DateTime? date,
    PaymentMode mode = PaymentMode.cash,
    String? accountId,
    String referenceNo = '',
    String narration = '',
    Map<String, Money> bills = const {},
    Money discount = Money.zero,
    Money tds = Money.zero,
    String tdsSection = '',
    RateBps tdsRate = RateBps.zero,
    String chequeBank = '',
    DateTime? chequeDate,
    String? recordedWithBill,
    String? branchId,
    String? idempotencyKey,
  }) =>
      _runInTransaction(() {
        if (discount.isNegative || tds.isNegative || !amount.isPositive) {
          throw const FinancialIntegrityException('Enter an amount greater than zero.');
        }
        final wanted = {for (final e in bills.entries) if (e.value.isPositive) e.key: e.value};
        _assertBillsTake(partyId, received, wanted, amount + discount + tds);
        final when = date ?? clock();

        if (mode == PaymentMode.cheque && chequeDate != null && _isAfterToday(chequeDate)) {
          if (discount.isPositive || tds.isPositive) {
            throw const FinancialIntegrityException(
              'Add the discount or TDS when the cheque is deposited.',
            );
          }
          addCheque(
            partyId: partyId,
            received: received,
            amount: amount,
            chequeDate: chequeDate,
            chequeNo: referenceNo,
            bankName: chequeBank,
            accountId: accountId,
            bills: wanted,
            note: narration,
            branchId: branchId,
          );
          return null;
        }

        final already = (idempotencyKey ?? '').isEmpty
            ? const <Map<String, Object?>>[]
            : db.select('SELECT id FROM vouchers WHERE idempotency_key = ?;', [idempotencyKey]);
        if (already.isNotEmpty) return already.first['id'] as String;

        final id = addLedgerEntry(
          voucherType: received ? VoucherType.youGot : VoucherType.youGave,
          partyId: partyId,
          amount: amount,
          entryDate: when,
          accountId: accountId,
          branchId: branchId,
          paymentMode: mode,
          referenceNo: referenceNo,
          category: received ? 'Customer Settlement' : 'Supplier Payment',
          narration: narration,
          invoiceId: recordedWithBill,
          idempotencyKey: idempotencyKey,
          bypassCreditLimitBlock: true,
        );
        if (mode == PaymentMode.cheque) {
          db.execute(
            'UPDATE cheques SET bank_name = ?, cheque_date = ? WHERE voucher_id = ?;',
            [chequeBank.trim(), (chequeDate ?? when).toIso8601String(), id],
          );
        }

        // The money itself goes to the bills first, then the discount, then the TDS.
        final left = Map.of(wanted);
        Map<String, Money> take(Money available) {
          final got = <String, Money>{};
          var rest = available;
          for (final bill in left.keys.toList()) {
            if (!rest.isPositive) break;
            final part = left[bill]! < rest ? left[bill]! : rest;
            got[bill] = part;
            rest -= part;
            left[bill] = left[bill]! - part;
            if (left[bill]!.isZero) left.remove(bill);
          }
          return got;
        }

        _saveLinks(id, take(amount));
        if (discount.isPositive) {
          _addAdjustment(
            type: VoucherType.discount,
            partyId: partyId,
            weReceive: received,
            amount: discount,
            date: when,
            narration: received ? 'Discount given' : 'Discount received',
            bills: take(discount),
            billId: recordedWithBill,
            branchId: branchId,
          );
        }
        if (tds.isPositive) {
          _addAdjustment(
            type: VoucherType.tds,
            partyId: partyId,
            weReceive: received,
            amount: tds,
            date: when,
            narration: received ? 'TDS kept back by the customer' : 'TDS kept back from the supplier',
            bills: take(tds),
            billId: recordedWithBill,
            taxSection: tdsSection,
            taxRate: tdsRate,
            taxBase: amount + discount + tds,
            branchId: branchId,
          );
        }
        return id;
      });

  bool _isAfterToday(DateTime d) => Billing._dayOf(d).isAfter(Billing._dayOf(clock()));

  /// The named bills must belong to the party, be on the right side, and not be paid twice.
  void _assertBillsTake(String partyId, bool received, Map<String, Money> bills, Money available) {
    if (bills.isEmpty) return;
    var total = Money.zero;
    for (final e in bills.entries) {
      final bill = getInvoiceById(e.key);
      if (bill == null || bill.partyId != partyId || bill.isCancelled || bill.deletedAt != null) {
        throw const FinancialIntegrityException('One of the bills no longer exists.');
      }
      if (bill.isSale != received) {
        throw FinancialIntegrityException(
          '${bill.invoiceNo} is a ${bill.invoiceType.label.toLowerCase()}, so this payment cannot settle it.',
        );
      }
      final open = _notNamedYet(bill.id);
      if (e.value > open) {
        throw FinancialIntegrityException(
          'Only ${open.format()} of ${bill.invoiceNo} is unpaid, not ${e.value.format()}.',
        );
      }
      total += e.value;
    }
    if (total > available) {
      throw FinancialIntegrityException(
        'The bills add up to ${total.format()}, but only ${available.format()} is being paid.',
      );
    }
  }

  /// How much of a bill no payment, return or discount names yet. A payment made without naming a bill
  /// may cover it too, but that one moves on to the next bill when somebody pays this one by name.
  Money _notNamedYet(String billId) => Money.paise((db.select(
        '''
        SELECT i.grand_total_paise - COALESCE((
          SELECT SUM(l.amount_paise) FROM payment_links l INNER JOIN vouchers v ON v.id = l.voucher_id
          WHERE l.invoice_id = i.id AND v.deleted_at IS NULL AND v.status != 'cancelled' AND $kNotUndone
        ), 0) AS rest
        FROM invoices i WHERE i.id = ?;
        ''',
        [billId],
      ).first['rest'] as num).toInt());

  void _saveLinks(String voucherId, Map<String, Money> bills) {
    for (final e in bills.entries) {
      db.execute(
        'INSERT INTO payment_links (id, voucher_id, invoice_id, amount_paise) VALUES (?, ?, ?, ?);',
        [newUuid(), voucherId, e.key, e.value.paise],
      );
    }
  }

  /// After a payment got smaller, its share of the last bills goes first.
  void _trimLinks(String voucherId, Money amount) {
    var rest = amount.paise;
    for (final l in db.select(
      'SELECT id, amount_paise FROM payment_links WHERE voucher_id = ? ORDER BY rowid;',
      [voucherId],
    )) {
      final keep = min(rest, l['amount_paise'] as int);
      rest -= keep;
      if (keep == 0) {
        db.execute('DELETE FROM payment_links WHERE id = ?;', [l['id']]);
      } else {
        db.execute('UPDATE payment_links SET amount_paise = ? WHERE id = ?;', [keep, l['id']]);
      }
    }
  }

  /// A discount or TDS: settles part of what is owed without money moving.
  String _addAdjustment({
    required VoucherType type,
    required String partyId,
    required bool weReceive,
    required Money amount,
    required DateTime date,
    required String narration,
    Map<String, Money> bills = const {},
    String? billId,
    String taxSection = '',
    RateBps taxRate = RateBps.zero,
    Money taxBase = Money.zero,
    String? branchId,
  }) {
    final account = _systemAccountId(switch ((type, weReceive)) {
      (VoucherType.tds, true) => SystemAccountCodes.tdsReceivable,
      (VoucherType.tds, false) => SystemAccountCodes.tdsPayable,
      (_, true) => SystemAccountCodes.discountAllowed,
      (_, false) => SystemAccountCodes.discountReceived,
    });
    final none = Money.zero;
    final id = addLedgerEntry(
      voucherType: type,
      partyId: partyId,
      amount: amount,
      isDebitOverride: !weReceive,
      entryDate: date,
      paymentMode: PaymentMode.credit,
      category: type.label,
      narration: narration,
      invoiceId: billId,
      branchId: branchId,
      bypassCreditLimitBlock: true,
      customJournalLines: [
        (
          accountId: account,
          partyId: null,
          debit: weReceive ? amount : none,
          credit: weReceive ? none : amount,
          narration: narration,
        ),
        (
          accountId: _partyControlAccountId(partyId),
          partyId: partyId,
          debit: weReceive ? none : amount,
          credit: weReceive ? amount : none,
          narration: narration,
        ),
      ],
    );
    _updateRow('vouchers', id, {
      'tax_section': taxSection.trim(),
      'tax_rate_bps': taxRate.bps,
      'tax_base_paise': taxBase.paise,
    });
    _saveLinks(id, bills);
    return id;
  }

  // ---------------------------------------------------------------------------
  // Cheques
  // ---------------------------------------------------------------------------

  List<Cheque> getCheques({bool? received, Set<ChequeStatus>? status}) => [
        for (final r in db.select(
          '''
          SELECT c.*, p.name AS party_name FROM cheques c
          INNER JOIN parties p ON p.id = c.party_id
          LEFT JOIN vouchers v ON v.id = c.voucher_id
          WHERE (c.voucher_id IS NULL OR (v.deleted_at IS NULL AND v.status != 'cancelled'))
            ${received == null ? '' : 'AND c.is_received = ${received ? 1 : 0}'}
            ${status == null ? '' : 'AND c.status IN (${status.map((s) => "'${s.value}'").join(', ')})'}
          ORDER BY c.cheque_date, c.created_at;
          ''',
        ))
          Cheque.fromRow(r),
      ];

  Cheque _cheque(String id) {
    final found = getCheques().where((c) => c.id == id).firstOrNull;
    if (found == null) throw const FinancialIntegrityException('That cheque no longer exists.');
    return found;
  }

  /// Notes a cheque that is not deposited yet. Nothing is in the books until [depositCheque].
  String addCheque({
    required String partyId,
    required bool received,
    required Money amount,
    required DateTime chequeDate,
    String chequeNo = '',
    String bankName = '',
    String? accountId,
    Map<String, Money> bills = const {},
    String note = '',
    String? branchId,
  }) =>
      _runInTransaction(() {
        if (!amount.isPositive) throw const FinancialIntegrityException('Enter an amount greater than zero.');
        final id = newUuid();
        final now = clock().toIso8601String();
        _insertRow('cheques', {
          'id': id,
          'is_received': received ? 1 : 0,
          'party_id': partyId,
          'cheque_no': chequeNo.trim(),
          'bank_name': bankName.trim(),
          'amount_paise': amount.paise,
          'cheque_date': chequeDate.toIso8601String(),
          'status': ChequeStatus.inHand.value,
          'status_date': now,
          'account_id': accountId,
          'links_json': Cheque.billsToJson(bills),
          'note': note.trim(),
          'branch_id': branchId,
          'created_at': now,
        });
        _auditCheque(id, 'CHEQUE_ADDED', '${received ? 'Received' : 'Gave'} a cheque for ${amount.format()}');
        return id;
      });

  /// The cheque goes to the bank (or, for one we gave, is presented): now the payment counts.
  void depositCheque(String id, {DateTime? date, String? accountId}) => _runInTransaction(() {
        final c = _cheque(id);
        if (c.status != ChequeStatus.inHand) {
          throw FinancialIntegrityException('This cheque is already ${c.statusLabel.toLowerCase()}.');
        }
        final when = date ?? clock();
        // A bill it was meant for may have been paid some other way since.
        final bills = <String, Money>{};
        for (final e in c.bills.entries) {
          final bill = getInvoiceById(e.key);
          if (bill == null || bill.isCancelled || bill.deletedAt != null) continue;
          final open = _notNamedYet(e.key);
          final part = e.value < open ? e.value : open;
          if (part.isPositive) bills[e.key] = part;
        }
        final voucherId = recordPayment(
          partyId: c.partyId,
          received: c.isReceived,
          amount: c.amount,
          date: when,
          mode: PaymentMode.cheque,
          accountId: accountId ?? c.accountId,
          referenceNo: c.chequeNo,
          narration: c.note.isEmpty ? 'Cheque ${c.chequeNo}'.trim() : c.note,
          bills: bills,
          branchId: c.branchId,
        )!;
        // The payment made its own line in the list. This cheque takes its place.
        db.execute('DELETE FROM cheques WHERE voucher_id = ?;', [voucherId]);
        final used = LedgerEntry.fromRow(_requireRow('vouchers', voucherId, 'entry')).accountId;
        _setCheque(id, ChequeStatus.deposited, when, {'voucher_id': voucherId, 'account_id': used});
      });

  void clearCheque(String id, {DateTime? date}) => _runInTransaction(() {
        final c = _cheque(id);
        if (c.status != ChequeStatus.deposited) {
          throw const FinancialIntegrityException('Only a deposited cheque can be cleared.');
        }
        _setCheque(id, ChequeStatus.cleared, date ?? clock());
      });

  /// The bank sent the cheque back. The payment stays in the history and an opposite entry undoes it,
  /// so the bills it had paid are unpaid again. [bankCharge] is what our bank took; [partyCharge] is
  /// added to what the party owes.
  void returnCheque(
    String id, {
    DateTime? date,
    String reason = '',
    Money bankCharge = Money.zero,
    Money partyCharge = Money.zero,
  }) =>
      _runInTransaction(() {
        final c = _cheque(id);
        if (c.status != ChequeStatus.deposited && c.status != ChequeStatus.cleared) {
          throw const FinancialIntegrityException('Only a deposited cheque can come back.');
        }
        final when = date ?? clock();
        final payment = LedgerEntry.fromRow(_requireRow('vouchers', c.voucherId!, 'entry'));
        final why = reason.trim().isEmpty ? '' : ': ${reason.trim()}';
        final label = c.chequeNo.isEmpty ? 'Cheque' : 'Cheque ${c.chequeNo}';
        final undo = addLedgerEntry(
          voucherType: VoucherType.chequeReturn,
          partyId: c.partyId,
          amount: payment.amount,
          isDebitOverride: !payment.isDebit,
          entryDate: when,
          accountId: payment.accountId,
          paymentMode: PaymentMode.bankTransfer,
          referenceNo: c.chequeNo,
          category: 'Cheque returned',
          narration: '$label returned$why',
          branchId: c.branchId,
          bypassCreditLimitBlock: true,
          customJournalLines: [
            for (final l in getJournalLinesForVoucher(payment.id))
              (
                accountId: l.accountId,
                partyId: l.partyId,
                debit: l.credit,
                credit: l.debit,
                narration: '$label returned',
              ),
          ],
        );
        _updateRow('vouchers', undo, {'reverses_id': payment.id});
        if (bankCharge.isPositive) {
          addLedgerEntry(
            voucherType: VoucherType.cashOut,
            amount: bankCharge,
            entryDate: when,
            accountId: payment.accountId,
            paymentMode: PaymentMode.bankTransfer,
            category: 'Bank Charges',
            narration: 'Bank charge, ${label.toLowerCase()} returned',
            branchId: c.branchId,
          );
        }
        if (partyCharge.isPositive && c.isReceived) {
          addLedgerEntry(
            voucherType: VoucherType.journal,
            partyId: c.partyId,
            amount: partyCharge,
            isDebitOverride: true,
            entryDate: when,
            paymentMode: PaymentMode.credit,
            category: 'Cheque return charge',
            narration: 'Charge for ${label.toLowerCase()} returned',
            branchId: c.branchId,
            bypassCreditLimitBlock: true,
            customJournalLines: [
              (
                accountId: _partyControlAccountId(c.partyId),
                partyId: c.partyId,
                debit: partyCharge,
                credit: Money.zero,
                narration: 'Cheque return charge',
              ),
              (
                accountId: _systemAccountId(SystemAccountCodes.directIncome),
                partyId: null,
                debit: Money.zero,
                credit: partyCharge,
                narration: 'Cheque return charge',
              ),
            ],
          );
        }
        _setCheque(id, ChequeStatus.returned, when, {if (why.isNotEmpty) 'note': '${c.note}$why'.trim()});
      });

  /// A cheque given back or torn up before it was deposited.
  void cancelCheque(String id) => _runInTransaction(() {
        if (_cheque(id).status != ChequeStatus.inHand) {
          throw const FinancialIntegrityException('Only a cheque that is not deposited can be cancelled.');
        }
        _setCheque(id, ChequeStatus.cancelled, clock());
      });

  void _setCheque(String id, ChequeStatus status, DateTime on, [Map<String, Object?> more = const {}]) {
    final before = _cheque(id);
    _updateRow('cheques', id, {'status': status.value, 'status_date': on.toIso8601String(), ...more});
    _auditCheque(
      id,
      'CHEQUE_${status.name.toUpperCase()}',
      'Cheque ${before.chequeNo} from ${before.partyName}, ${before.amount.format()}: '
          '${before.statusLabel} → ${status.label}',
    );
  }

  void _auditCheque(String id, String event, String summary) =>
      recordAuditEvent(eventType: event, summary: summary, entityType: 'cheque', entityId: id);

  /// Keeps the cheque list in step with a payment made by cheque straight from the entry form.
  void _syncChequeOf(String voucherId) {
    final v = LedgerEntry.fromRow(_requireRow('vouchers', voucherId, 'entry'));
    final isPayment = v.voucherType == VoucherType.youGot || v.voucherType == VoucherType.youGave;
    if (!isPayment) return;
    final known = db.select('SELECT id, status FROM cheques WHERE voucher_id = ?;', [voucherId]);
    final wanted = v.paymentMode == PaymentMode.cheque &&
        v.partyId != null &&
        v.accountId != null &&
        getSplitPaymentParts(voucherId).isEmpty;
    if (!wanted) {
      db.execute('DELETE FROM cheques WHERE voucher_id = ?;', [voucherId]);
      return;
    }
    if (known.isNotEmpty) {
      _updateRow('cheques', known.first['id'] as String, {
        'amount_paise': v.amount.paise,
        'cheque_no': v.referenceNo,
        'account_id': v.accountId,
      });
      return;
    }
    _insertRow('cheques', {
      'id': newUuid(),
      'is_received': v.voucherType == VoucherType.youGot ? 1 : 0,
      'party_id': v.partyId,
      'voucher_id': voucherId,
      'cheque_no': v.referenceNo,
      'amount_paise': v.amount.paise,
      'cheque_date': v.entryDate.toIso8601String(),
      'status': ChequeStatus.deposited.value,
      'status_date': v.entryDate.toIso8601String(),
      'account_id': v.accountId,
      'branch_id': v.branchId,
      'created_at': clock().toIso8601String(),
    });
  }

  bool _isUndone(String voucherId) => db.select(
        "SELECT 1 FROM vouchers WHERE reverses_id = ? AND deleted_at IS NULL AND status != 'cancelled';",
        [voucherId],
      ).isNotEmpty;

  /// Deleting the "cheque returned" entry means the cheque was good after all, and the other way round.
  void _afterReturnEntryMoved(String voucherId, {required bool isLive}) {
    final undone = db.select('SELECT reverses_id FROM vouchers WHERE id = ?;', [voucherId]).firstOrNull;
    final original = undone?['reverses_id'] as String?;
    if (original == null) return;
    db.execute(
      'UPDATE cheques SET status = ? WHERE voucher_id = ?;',
      [(isLive ? ChequeStatus.returned : ChequeStatus.deposited).value, original],
    );
  }

  // ---------------------------------------------------------------------------
  // Recurring bills
  // ---------------------------------------------------------------------------

  List<RecurringBill> getRecurringBills({bool activeOnly = false}) => [
        for (final r in db.select('''
          SELECT r.*, p.name AS party_name FROM recurring_bills r
          INNER JOIN parties p ON p.id = r.party_id
          ${activeOnly ? 'WHERE r.is_active = 1' : ''}
          ORDER BY r.is_active DESC, r.next_run_date, r.title;
        '''))
          RecurringBill.fromRow(r),
      ];

  String saveRecurringBill({
    String? id,
    required String title,
    required BillDraft bill,
    required String frequency,
    required DateTime nextRunDate,
    DateTime? endDate,
    int dueDays = 0,
    bool isActive = true,
  }) =>
      _runInTransaction(() {
        if (title.trim().isEmpty) throw const FinancialIntegrityException('Give the recurring bill a name.');
        if (bill.lines.isEmpty) throw const FinancialIntegrityException('Add at least one item.');
        final old = id == null ? null : getRecurringBills().where((r) => r.id == id).firstOrNull;
        final day = Billing._dayOf(nextRunDate);
        final row = <String, Object?>{
          'title': title.trim(),
          'party_id': bill.partyId,
          'draft_json': jsonEncode(bill.toJson()),
          'frequency': frequency,
          'next_run_date': day.toIso8601String(),
          'anchor_day': old != null && old.nextRunDate == day ? old.anchorDay : day.day,
          'end_date': endDate == null ? null : Billing._dayOf(endDate).toIso8601String(),
          'due_days': dueDays,
          'is_active': isActive ? 1 : 0,
        };
        final rid = id ?? newUuid();
        old == null
            ? _insertRow('recurring_bills', {'id': rid, ...row, 'created_at': clock().toIso8601String()})
            : _updateRow('recurring_bills', rid, row);
        recordAuditEvent(
          eventType: old == null ? 'RECURRING_BILL_CREATED' : 'RECURRING_BILL_EDITED',
          summary: 'Recurring bill "${title.trim()}", $frequency',
          entityType: 'recurring_bill',
          entityId: rid,
        );
        return rid;
      });

  void deleteRecurringBill(String id) => _runInTransaction(() {
        final row = _requireRow('recurring_bills', id, 'recurring bill');
        db.execute('DELETE FROM recurring_bills WHERE id = ?;', [id]);
        recordAuditEvent(
          eventType: 'RECURRING_BILL_DELETED',
          summary: 'Removed the recurring bill "${row['title']}". Bills it made stay.',
          entityType: 'recurring_bill',
          entityId: id,
        );
      });

  void _assertRatesStillApply(RecurringBill r, DateTime day) {
    final bill = BillDraft.fromJson(r.draft, date: day);
    if (!gstAppliesTo(bill.type, day)) return;
    final known = {for (final g in gstRatesFor(day)) g.bps};
    for (final l in bill.lines) {
      if (l.gstRate.bps > 0 && !known.contains(l.gstRate.bps)) {
        throw FinancialIntegrityException(
          '${l.gstRate.format()} is not a GST rate on ${DateHelpers.shortDate.format(day)}. Open the recurring bill and choose the new rate for "${l.name}".',
        );
      }
    }
  }

  /// Makes every bill that is due by [asOf], also ones missed while the app was closed, each with its
  /// own date. All bills of one rule are made, or none.
  ({List<String> made, List<({RecurringBill rule, String reason})> failed}) makeDueRecurringBills({
    DateTime? asOf,
    bool Function(RecurringBill)? where,
  }) {
    final cutoff = Billing._dayOf(asOf ?? clock());
    final made = <String>[];
    final failed = <({RecurringBill rule, String reason})>[];
    for (final r in getRecurringBills(activeOnly: true)) {
      if (r.nextRunDate.isAfter(cutoff) || !(where?.call(r) ?? true)) continue;
      final ids = <String>[];
      try {
        _runInTransaction(() {
          var next = r.nextRunDate;
          bool ended() => r.endDate != null && next.isAfter(r.endDate!);
          while (!next.isAfter(cutoff) && !ended()) {
            _assertRatesStillApply(r, next);
            ids.add(saveBill(
              BillDraft.fromJson(
                r.draft,
                date: next,
                dueDate: r.dueDays > 0 ? DateTime(next.year, next.month, next.day + r.dueDays) : null,
              ),
              idempotencyKey: 'recurring-bill:${r.id}:${next.toIso8601String().substring(0, 10)}',
            ));
            next = DateHelpers.nextOccurrence(next, r.frequency, r.anchorDay);
          }
          _updateRow('recurring_bills', r.id, {
            'next_run_date': next.toIso8601String(),
            'is_active': ended() ? 0 : 1,
          });
        });
        made.addAll(ids);
      } catch (e) {
        failed.add((rule: r, reason: '$e'));
      }
    }
    return (made: made, failed: failed);
  }
}
