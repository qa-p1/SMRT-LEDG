part of 'ledger_database.dart';

typedef _Line = ({String accountId, String? partyId, int debitPaise, int creditPaise, String narration});

/// Bills, quotes, orders, challans, credit and debit notes (§4 Phase 3).
extension Billing on LedgerDatabase {
  // ---------------------------------------------------------------------------
  // GST: when it applies, and at which rates
  // ---------------------------------------------------------------------------

  /// Whether a document of [type] dated [day] shows GST. Bills from before GST was switched on have
  /// none. A composition dealer charges none, but still sees the GST on what they buy.
  bool gstAppliesTo(VoucherType type, DateTime day) {
    return _isRegisteredOn(day) && !(type.isSalesSide && getBusinessProfile().compositionScheme);
  }

  bool _isRegisteredOn(DateTime day) {
    final p = getBusinessProfile();
    final from = p.gstEffectiveDate;
    return p.gstEnabled && (from == null || !_dayOf(day).isBefore(_dayOf(from)));
  }

  static DateTime _dayOf(DateTime d) => DateTime(d.year, d.month, d.day);

  /// Where the supply counts as made, and whether that makes it interstate.
  ({String placeOfSupply, bool isInterstate}) supplyOf(BillDraft d) {
    final own = getBusinessProfile().stateCode;
    final rows = db.select('SELECT state_code, gstin FROM parties WHERE id = ?;', [d.partyId]);
    var theirs = rows.isEmpty ? '' : (rows.first['state_code'] as String?) ?? '';
    if (theirs.isEmpty && rows.isNotEmpty) {
      theirs = GstinValidator.extractStateCode((rows.first['gstin'] as String?) ?? '') ?? '';
    }
    if (d.type.isSalesSide) {
      if (d.supplyKind.isExport) return (placeOfSupply: '96', isInterstate: true);
      final pos = d.placeOfSupply.isNotEmpty ? d.placeOfSupply : (theirs.isNotEmpty ? theirs : own);
      return (placeOfSupply: pos, isInterstate: d.supplyKind.isSez || (own.isNotEmpty && pos != own));
    }
    return (placeOfSupply: own, isInterstate: theirs.isNotEmpty && own.isNotEmpty && theirs != own);
  }

  BillTotals totalsOf(BillDraft d) => BillTotals.of(
        d,
        gstApplied: gstAppliesTo(d.type, d.date),
        isInterstate: supplyOf(d).isInterstate,
      );

  List<GstRatePeriod> gstRatesFor(DateTime day) => gstRatesOn(day, [
        for (final r in db.select('SELECT * FROM gst_custom_rates;'))
          GstRatePeriod(
            r['rate_bps'] as int,
            DateTime.parse('${r['valid_from']}T00:00:00Z'),
            until: r['valid_until'] == null ? null : DateTime.parse('${r['valid_until']}T00:00:00Z'),
          ),
      ]);

  /// Adds a rate the app does not know yet. It counts from [from] on; older bills are not touched.
  void addGstRate(RateBps rate, {required DateTime from}) {
    if (rate.bps < 0 || rate.bps > 10000) throw ArgumentError('A GST rate is between 0% and 100%.');
    _runInTransaction(() {
      db.execute(
        'INSERT INTO gst_custom_rates (id, rate_bps, valid_from) VALUES (?, ?, ?);',
        [newUuid(), rate.bps, from.toIso8601String().substring(0, 10)],
      );
      recordAuditEvent(
        eventType: 'GST_RATE_ADDED',
        summary: 'Added GST rate ${rate.format()} from ${DateHelpers.shortDate.format(from)}',
      );
    });
  }

  // ---------------------------------------------------------------------------
  // Settings kept in the file
  // ---------------------------------------------------------------------------

  String? getSetting(String key) {
    final rows = db.select('SELECT value FROM app_settings WHERE key = ?;', [key]);
    return rows.isEmpty ? null : rows.first['value'] as String;
  }

  void setSetting(String key, String value) {
    final old = getSetting(key);
    if (old == value) return;
    _runInTransaction(() {
      db.execute('INSERT OR REPLACE INTO app_settings (key, value) VALUES (?, ?);', [key, value]);
      recordAuditEvent(
        eventType: 'SETTING_CHANGED',
        summary: 'Changed the setting "$key"',
        oldValues: {key: old},
        newValues: {key: value},
      );
    });
  }

  BillSettings getBillSettings() => BillSettings.decode(getSetting('billing'));

  void saveBillSettings(BillSettings s) {
    final problem = s.prefixProblem(getBusinessProfile());
    if (problem != null) throw FinancialIntegrityException(problem);
    setSetting('billing', s.encode());
  }

  /// The goods and services on earlier bills, each as it was billed last, most used first.
  List<BillLine> itemsUsedBefore({required bool forSale}) => [
        for (final r in db.select(
          '''
          SELECT it.*, COUNT(*) OVER (PARTITION BY lower(trim(it.item_name))) AS times,
            ROW_NUMBER() OVER (
              PARTITION BY lower(trim(it.item_name)) ORDER BY i.invoice_date DESC, i.created_at DESC
            ) AS newest
          FROM invoice_items it INNER JOIN invoices i ON i.id = it.invoice_id
          WHERE i.deleted_at IS NULL AND i.status != 'cancelled' AND it.is_charge = 0
            AND i.doc_type IN (${forSale ? _kSaleTypes : _kPurchaseTypes})
          ORDER BY newest, times DESC, it.item_name LIMIT 500;
          ''',
        ))
          if (r['newest'] == 1) BillLine.of(InvoiceLineItem.fromRow(r)),
      ];

  static const _kSaleTypes =
      "'sale_invoice', 'estimate', 'proforma', 'sales_order', 'delivery_challan'";
  static const _kPurchaseTypes = "'purchase_bill', 'purchase_order'";

  // ---------------------------------------------------------------------------
  // Saving a document
  // ---------------------------------------------------------------------------

  /// Saves a new document, or changes the one with [id], and returns its id.
  ///
  /// - A [draft] has no number and is not in the books until it is saved again without it.
  /// - An edit keeps the number, stores the old state in the history and posts the new amounts.
  /// - [paidNow] is money that changes hands with the bill. It is a payment of its own, linked to it.
  /// - [tax] overrides what the business and party details say, for files made by older versions.
  String saveBill(
    BillDraft d, {
    String? id,
    bool draft = false,
    Money paidNow = Money.zero,
    PaymentMode paidBy = PaymentMode.cash,
    String? accountId,
    String paymentReference = '',
    String? idempotencyKey,
    String editReason = '',
    String? customNumber,
    ({bool gstApplied, bool isInterstate, String placeOfSupply})? tax,
  }) {
    if (!d.type.isInvoice) throw ArgumentError('${d.type.label} is not a document.');
    if (d.lines.isEmpty) throw const FinancialIntegrityException('Add at least one item.');
    for (final l in d.lines) {
      if (l.name.trim().isEmpty) throw const FinancialIntegrityException('Every item needs a name.');
      if (l.quantity.milli <= 0) {
        throw FinancialIntegrityException('"${l.name.trim()}" needs a quantity above zero.');
      }
      if (l.rate.isNegative) {
        throw FinancialIntegrityException('"${l.name.trim()}" cannot have a rate below zero.');
      }
    }
    if ((idempotencyKey ?? '').isNotEmpty) {
      final dup = db.select('SELECT id FROM invoices WHERE idempotency_key = ?;', [idempotencyKey]);
      if (dup.isNotEmpty) return dup.first['id'] as String;
    }

    return _runInTransaction(() {
      _requireRow('parties', d.partyId, 'party');
      final old = id == null ? null : getInvoiceById(id);
      if (id != null) _assertBillEditable(old, d, draft: draft);
      final posts = !d.type.isNonPostingDoc && !draft;
      final items = {for (final l in d.lines) ?l.itemId: ?getItem(l.itemId ?? '')};
      if (items.values.where((i) => i.isGroup).firstOrNull case final group?) {
        throw FinancialIntegrityException('Choose which "${group.name}" it is.');
      }
      final movesStock =
          !draft && d.type.stockDirection != 0 && items.values.any((i) => i.tracksStock);
      if (posts || movesStock) _assertDateNotLocked(d.date);
      if ((posts && (old?.ledgerEntryId ?? '').isNotEmpty) || (old != null && _movesStock(old))) {
        _assertDateNotLocked(old!.invoiceDate);
      }

      final profile = getBusinessProfile();
      final supply = supplyOf(d);
      final pos = tax?.placeOfSupply ?? supply.placeOfSupply;
      final t = BillTotals.of(
        d,
        gstApplied: tax?.gstApplied ?? gstAppliesTo(d.type, d.date),
        isInterstate: tax?.isInterstate ?? supply.isInterstate,
      );
      if (posts && !t.grandTotal.isPositive) {
        throw FinancialIntegrityException('This ${d.type.label.toLowerCase()} comes to zero.');
      }
      if (posts && d.type.isReturnOrNote) _assertReturnFits(d, t, exceptId: id);

      final billId = id ?? newUuid();
      final fy = DateHelpers.financialYearForDate(d.date, startMonth: profile.fyStartMonth);
      final nowIso = clock().toIso8601String();
      final hasNumber = old != null && !old.isDraft;
      final typed = (customNumber ?? d.number).trim();
      final number = draft
          ? (old?.invoiceNo ?? 'DRAFT-${billId.substring(0, 6).toUpperCase()}')
          : hasNumber
              ? (d.type == VoucherType.purchaseBill && typed.isNotEmpty ? typed : old.invoiceNo)
              : (typed.isNotEmpty ? typed : _nextVoucherNumber(d.type, d.date));
      if (d.type == VoucherType.purchaseBill && !draft) {
        _assertSupplierBillIsNew(d.partyId, number, fy, exceptId: billId);
      }
      final voucherId = !posts ? null : ((old?.ledgerEntryId ?? '').isEmpty ? newUuid() : old!.ledgerEntryId!);
      if (posts && d.type.defaultIsDebitOnParty && d.type.isSalesSide) {
        final before = (old?.ledgerEntryId ?? '').isNotEmpty && old!.partyId == d.partyId
            ? old.grandTotal
            : Money.zero;
        _assertWithinCreditLimit(d.partyId, VoucherType.saleInvoice, t.grandTotal - before - paidNow);
      }
      if (old != null && _latestVersion('invoice', billId) == 0) {
        _recordBillVersion(billId, old.version, 'Before first tracked change');
      }

      final row = <String, Object?>{
        'invoice_no': number,
        'doc_type': d.type.value,
        'status': (draft ? InvoiceStatus.draft : InvoiceStatus.sent).value,
        'source_doc_id': d.sourceId,
        'party_id': d.partyId,
        'invoice_date': d.date.toIso8601String(),
        'due_date': d.dueDate?.toIso8601String(),
        'fy_label': fy,
        'place_of_supply_code': pos,
        'gst_applied': t.gstApplied ? 1 : 0,
        'is_interstate': t.isInterstate ? 1 : 0,
        'is_union_territory':
            !t.isInterstate && (findIndianStateByCode(profile.stateCode)?.usesUtgst ?? false) ? 1 : 0,
        'is_reverse_charge': d.isReverseCharge ? 1 : 0,
        'is_composition':
            d.type.isSalesSide && profile.compositionScheme && _isRegisteredOn(d.date) ? 1 : 0,
        'is_export_lut': d.supplyKind.isUnderLut ? 1 : 0,
        'is_tax_inclusive': d.isTaxInclusive ? 1 : 0,
        'supply_kind': d.supplyKind.value,
        'itc_status': (profile.compositionScheme ? ItcStatus.ineligible : d.itc).value,
        'subtotal_paise': t.subtotal.paise,
        'discount_bps': d.discountRate.bps,
        'discount_paise': t.discount.paise,
        'extra_charges_paise': 0,
        'extra_charges_tax_paise': 0,
        'taxable_paise': t.taxable.paise,
        'cgst_paise': t.cgst.paise,
        'sgst_paise': t.sgst.paise,
        'igst_paise': t.igst.paise,
        'cess_paise': t.cess.paise,
        'round_off_paise': t.roundOff.paise,
        'grand_total_paise': t.grandTotal.paise,
        'tcs_bps': d.tcsRate.bps,
        'tcs_paise': t.tcs.paise,
        'tds_bps': d.tdsRate.bps,
        'tds_paise': t.tds.paise,
        'tax_section': d.taxSection.trim(),
        'against_no': d.againstNo.trim(),
        'against_date': d.againstDate?.toIso8601String(),
        'reason': d.reason.trim(),
        'vehicle_no': d.vehicleNo.trim().toUpperCase(),
        'lr_no': d.lrNo.trim(),
        'transporter_name': d.transporter.trim(),
        'eway_bill_no': d.ewayBillNo.trim(),
        'irn': d.irn.trim(),
        'ack_no': d.ackNo.trim(),
        'einvoice_qr': d.einvoiceQr.trim(),
        'port_code': d.portCode.trim().toUpperCase(),
        'shipping_bill_no': d.shippingBillNo.trim(),
        'shipping_bill_date': d.shippingBillDate?.toIso8601String(),
        'shipping_address': d.shippingAddress.trim(),
        'custom_fields_json': jsonEncode({
          for (final e in d.customFields.entries)
            if (e.value.trim().isNotEmpty) e.key: e.value.trim(),
        }),
        'early_discount_bps': d.earlyDiscountRate.bps,
        'early_discount_days': d.earlyDiscountDays,
        'notes': d.notes.trim(),
        'ledger_entry_id': voucherId,
        'branch_id': (d.branchId ?? '').isEmpty ? null : d.branchId,
        'godown_id': d.godownId,
        'is_counter_sale': d.isCounterSale ? 1 : 0,
        'version': (old?.version ?? 0) + 1,
        'updated_at': nowIso,
        if (paidNow.isPositive) 'payment_mode': paidBy.value,
        if (old == null) ...{
          'id': billId,
          'idempotency_key': (idempotencyKey ?? '').isEmpty ? null : idempotencyKey,
          'created_at': nowIso,
        },
      };
      if (old == null) {
        _insertRow('invoices', row);
      } else {
        _updateRow('invoices', billId, row);
        db.execute('DELETE FROM invoice_items WHERE invoice_id = ?;', [billId]);
      }
      for (final (i, l) in t.lines.indexed) {
        _insertRow('invoice_items', {
          'id': newUuid(),
          'invoice_id': billId,
          'sort_order': i,
          'item_id': l.itemId,
          'item_name': l.itemName,
          'description': l.description,
          'hsn_sac': l.hsnSac,
          'quantity_milli': l.quantity.milli,
          'main_qty_milli': items[l.itemId]?.inMainUnit(l.quantity, l.unit).milli,
          'batch_no': l.batchNo,
          'batch_expiry': l.batchExpiry?.toIso8601String(),
          'serials': l.serials.join('\n'),
          'unit': l.unit,
          'unit_price_paise': l.unitPrice.paise,
          'discount_bps': l.discountRate.bps,
          'discount_flat_paise': l.discountFlat.paise,
          'bill_discount_paise': l.billDiscount.paise,
          'gst_rate_bps': l.gstRate.bps,
          'cess_rate_bps': l.cessRate.bps,
          'cess_per_unit_paise': l.cessPerUnit.paise,
          'tax_kind': l.taxKind.value,
          'is_charge': l.isCharge ? 1 : 0,
          'taxable_paise': l.taxableValue.paise,
          'cgst_paise': l.cgstAmount.paise,
          'sgst_paise': l.sgstAmount.paise,
          'igst_paise': l.igstAmount.paise,
          'cess_paise': l.cessAmount.paise,
          'line_total_paise': l.lineTotal.paise,
        });
      }

      _syncStockOfBill(billId);
      db.execute(
        '''
        UPDATE invoice_items SET batch_expiry = (
          SELECT b.expiry_date FROM item_batches b
          WHERE b.item_id = invoice_items.item_id AND b.batch_no = invoice_items.batch_no COLLATE NOCASE
        ) WHERE invoice_id = ? AND batch_no != '' AND batch_expiry IS NULL;
        ''',
        [billId],
      );
      if (voucherId != null) {
        _postBill(billId, voucherId, number, fy, d, t, reason: editReason);
        if (d.type == VoucherType.purchaseBill) _syncBillTds(billId, number, d, t);
        if (d.type.isReturnOrNote) _linkToBill(voucherId, d.sourceId, t.grandTotal);
        if (paidNow.isPositive) {
          if (d.type.isReturnOrNote) {
            throw ArgumentError('Record a refund as a payment.');
          }
          recordPayment(
            partyId: d.partyId,
            received: d.type.isSalesSide,
            amount: paidNow,
            date: d.date,
            mode: paidBy == PaymentMode.credit ? PaymentMode.cash : paidBy,
            accountId: accountId,
            referenceNo: paymentReference.isEmpty ? number : paymentReference,
            narration: 'Payment against $number',
            bills: {billId: paidNow > t.grandTotal ? t.grandTotal : paidNow},
            recordedWithBill: billId,
            branchId: d.branchId,
          );
        }
      }
      final version = (old?.version ?? 0) + 1;
      _recordBillVersion(
        billId,
        version,
        old == null ? 'Created' : (editReason.trim().isEmpty ? 'Edited' : editReason.trim()),
      );
      recordAuditEvent(
        eventType: old == null
            ? (draft ? 'DOCUMENT_DRAFTED' : 'INVOICE_CREATED')
            : (old.isDraft && !draft ? 'INVOICE_CREATED' : 'INVOICE_UPDATED'),
        summary: old == null || old.isDraft
            ? '${d.type.label} $number · ${t.grandTotal.format(symbol: profile.currencySymbol)}'
            : 'Edited ${d.type.label.toLowerCase()} $number: ${old.grandTotal.format()} → ${t.grandTotal.format()}',
        entityType: 'invoice',
        entityId: billId,
        oldValues: old == null ? null : {'grandTotalPaise': old.grandTotal.paise, 'partyId': old.partyId},
        newValues: {'grandTotalPaise': t.grandTotal.paise, 'partyId': d.partyId},
      );
      return billId;
    });
  }

  void _assertBillEditable(Invoice? old, BillDraft d, {required bool draft}) {
    if (old == null || old.deletedAt != null) {
      throw const FinancialIntegrityException('This bill no longer exists or is in the Recycle Bin.');
    }
    if (old.isCancelled) {
      throw FinancialIntegrityException('${old.invoiceNo} is cancelled and cannot be edited.');
    }
    if (old.invoiceType != d.type) {
      throw const FinancialIntegrityException('A document cannot change into another kind. Make a new one from it.');
    }
    if (old.isDraft) return;
    if (draft) {
      throw FinancialIntegrityException('${old.invoiceNo} has its number already and cannot become a draft again.');
    }
    final start = getBusinessProfile().fyStartMonth;
    if (DateHelpers.financialYearForDate(d.date, startMonth: start) !=
        DateHelpers.financialYearForDate(old.invoiceDate, startMonth: start)) {
      throw FinancialIntegrityException(
        'The number ${old.invoiceNo} belongs to its financial year. Cancel it and make a new one for the other year.',
      );
    }
    if (old.irn.isNotEmpty && d.irn.trim().isNotEmpty) {
      throw FinancialIntegrityException(
        '${old.invoiceNo} is registered as an e-invoice, so it must stay as it is. Make a credit or debit note, or cancel the e-invoice on the portal and remove its number here first.',
      );
    }
  }

  void _assertSupplierBillIsNew(String partyId, String number, String fy, {required String exceptId}) {
    final same = db.select(
      "SELECT 1 FROM invoices WHERE doc_type = 'purchase_bill' AND party_id = ? AND invoice_no = ? AND fy_label = ? AND id != ?;",
      [partyId, number, fy, exceptId],
    );
    if (same.isNotEmpty) {
      throw FinancialIntegrityException('Bill $number from this supplier is already entered.');
    }
  }

  /// All credit notes and returns on one bill together cannot be more than the bill.
  void _assertReturnFits(BillDraft d, BillTotals t, {String? exceptId}) {
    final source = d.sourceId == null ? null : getInvoiceById(d.sourceId!);
    if (source == null) return;
    if (source.partyId != d.partyId) {
      throw FinancialIntegrityException('${source.invoiceNo} belongs to another party.');
    }
    if (source.isCancelled || source.deletedAt != null) {
      throw FinancialIntegrityException('${source.invoiceNo} is cancelled, so there is nothing to return.');
    }
    final before = Money.paise((db.select(
      '''
      SELECT COALESCE(SUM(grand_total_paise), 0) AS t FROM invoices
      WHERE source_doc_id = ? AND id != ? AND deleted_at IS NULL AND status NOT IN ('cancelled', 'draft')
        AND doc_type IN ('sales_return', 'credit_note', 'purchase_return', 'debit_note');
      ''',
      [source.id, exceptId ?? ''],
    ).first['t'] as num).toInt());
    if (before + t.grandTotal > source.grandTotal) {
      throw FinancialIntegrityException(
        before.isZero
            ? 'This is more than ${source.invoiceNo}, which was ${source.grandTotal.format()}.'
            : '${source.invoiceNo} was ${source.grandTotal.format()} and ${before.format()} of it is already returned.',
      );
    }
  }

  void _postBill(
    String billId,
    String voucherId,
    String number,
    String fy,
    BillDraft d,
    BillTotals t, {
    required String reason,
  }) {
    final old = db.select('SELECT * FROM vouchers WHERE id = ?;', [voucherId]);
    final entry = old.isEmpty ? null : LedgerEntry.fromRow(old.first);
    if (entry != null) {
      _ensureBaselineVoucherVersion(entry);
      _touchVoucherParties(voucherId);
      db.execute('DELETE FROM journal_lines WHERE voucher_id = ?;', [voucherId]);
    }
    final debit = d.type.defaultIsDebitOnParty;
    final first = d.lines.first.name.trim();
    final nowIso = clock().toIso8601String();
    final row = <String, Object?>{
      'voucher_no': number,
      'voucher_type': d.type.value,
      'fy_label': fy,
      'entry_date': d.date.toIso8601String(),
      'due_date': d.dueDate?.toIso8601String(),
      'party_id': d.partyId,
      'debit_paise': debit ? t.grandTotal.paise : 0,
      'credit_paise': debit ? 0 : t.grandTotal.paise,
      'amount_paise': t.grandTotal.paise,
      'taxable_paise': t.taxable.paise,
      'cgst_paise': t.cgst.paise,
      'sgst_paise': t.sgst.paise,
      'igst_paise': t.igst.paise,
      'cess_paise': t.cess.paise,
      'is_interstate': t.isInterstate ? 1 : 0,
      'gst_applied': t.gstApplied ? 1 : 0,
      'payment_mode': PaymentMode.credit.value,
      'reference_no': number,
      'category': d.type.isSalesSide ? 'Sales & Services' : 'Goods & Inventory',
      'narration': d.notes.trim().isNotEmpty
          ? d.notes.trim()
          : d.lines.length == 1
              ? first
              : '$first + ${d.lines.length - 1} more',
      'invoice_id': billId,
      'branch_id': (d.branchId ?? '').isEmpty ? null : d.branchId,
      'version': (entry?.version ?? 0) + 1,
      'updated_at': nowIso,
      if (entry == null) ...{
        'id': voucherId,
        'entry_seq': _nextEntrySeq(),
        'status': 'active',
        'created_by_profile_id': _activeProfileId,
        'created_at': nowIso,
      },
    };
    entry == null ? _insertRow('vouchers', row) : _updateRow('vouchers', voucherId, row);
    _postBalancedJournalLines(voucherId, _billLines(d, t));
    _recordVoucherVersion(voucherId, row['version']! as int, reason.trim().isEmpty ? 'Bill saved' : reason.trim());
  }

  /// The double entry of a bill. A return or note is the same entry the other way round.
  List<_Line> _billLines(BillDraft d, BillTotals t) {
    final back = d.type.isReturnOrNote;
    final lines = <_Line>[];
    void add(String accountId, Money amount, {required bool debit, String? partyId, String note = ''}) {
      if (amount.isZero) return;
      final isDebit = (debit != back) != amount.isNegative;
      lines.add((
        accountId: accountId,
        partyId: partyId,
        debitPaise: isDebit ? amount.abs().paise : 0,
        creditPaise: isDebit ? 0 : amount.abs().paise,
        narration: note,
      ));
    }

    String account(String code) => _systemAccountId(code);
    final party = _partyControlAccountId(d.partyId);
    final charged = !d.isReverseCharge;
    if (d.type.isSalesSide) {
      add(party, t.grandTotal, debit: true, partyId: d.partyId, note: d.type.label);
      add(account(back ? SystemAccountCodes.salesReturn : SystemAccountCodes.sales), t.taxable,
          debit: false, note: 'Value of goods');
      if (charged) {
        add(account(SystemAccountCodes.outputCgst), t.cgst, debit: false, note: 'Output CGST');
        add(account(SystemAccountCodes.outputSgst), t.sgst, debit: false, note: 'Output SGST');
        add(account(SystemAccountCodes.outputIgst), t.igst, debit: false, note: 'Output IGST');
        add(account(SystemAccountCodes.outputCess), t.cess, debit: false, note: 'Output Cess');
      }
      add(account(SystemAccountCodes.tcsPayable), t.tcs, debit: false, note: 'TCS collected');
      add(
        account(t.roundOff.isNegative ? SystemAccountCodes.roundOffExpense : SystemAccountCodes.roundOffIncome),
        t.roundOff,
        debit: false,
        note: 'Round-off',
      );
    } else {
      final claim = d.itc == ItcStatus.eligible && !getBusinessProfile().compositionScheme;
      add(account(back ? SystemAccountCodes.purchaseReturn : SystemAccountCodes.purchases),
          claim ? t.taxable : t.taxable + t.tax,
          debit: true, note: claim ? 'Value of goods' : 'Goods with GST that cannot be claimed');
      if (claim) {
        add(account(SystemAccountCodes.inputCgst), t.cgst, debit: true, note: 'Input CGST');
        add(account(SystemAccountCodes.inputSgst), t.sgst, debit: true, note: 'Input SGST');
        add(account(SystemAccountCodes.inputIgst), t.igst, debit: true, note: 'Input IGST');
        add(account(SystemAccountCodes.inputCess), t.cess, debit: true, note: 'Input Cess');
      }
      if (!charged) {
        add(account(SystemAccountCodes.reverseChargePayable), t.tax, debit: false, note: 'GST we pay ourselves');
      }
      add(account(SystemAccountCodes.tcsReceivable), t.tcs, debit: true, note: 'TCS paid');
      add(
        account(t.roundOff.isNegative ? SystemAccountCodes.roundOffIncome : SystemAccountCodes.roundOffExpense),
        t.roundOff,
        debit: true,
        note: 'Round-off',
      );
      add(party, t.grandTotal, debit: false, partyId: d.partyId, note: d.type.label);
    }
    return lines;
  }

  /// Tax we keep back on a supplier's bill. It is an entry of its own that pays part of the bill.
  void _syncBillTds(String billId, String number, BillDraft d, BillTotals t) {
    final live = db
        .select(
          "SELECT * FROM vouchers WHERE invoice_id = ? AND voucher_type = 'tds' AND deleted_at IS NULL AND status != 'cancelled';",
          [billId],
        )
        .map(LedgerEntry.fromRow)
        .toList();
    if (live.length == 1 && live.single.amount == t.tds && live.single.partyId == d.partyId) return;
    for (final v in live) {
      _cancelVoucher(v, reason: 'TDS changed with bill $number');
    }
    if (!t.tds.isPositive) return;
    _addAdjustment(
      type: VoucherType.tds,
      partyId: d.partyId,
      weReceive: false,
      amount: t.tds,
      date: d.date,
      narration: 'TDS on $number',
      bills: {billId: t.tds},
      billId: billId,
      taxSection: d.taxSection,
      taxRate: d.tdsRate,
      taxBase: t.taxable,
      branchId: d.branchId,
    );
  }

  void _linkToBill(String voucherId, String? billId, Money amount) {
    db.execute('DELETE FROM payment_links WHERE voucher_id = ?;', [voucherId]);
    if (billId == null) return;
    db.execute(
      'INSERT INTO payment_links (id, voucher_id, invoice_id, amount_paise) VALUES (?, ?, ?, ?);',
      [newUuid(), voucherId, billId, amount.paise],
    );
  }

  void _recordBillVersion(String billId, int version, String reason) => _recordEntityVersion(
        entityType: 'invoice',
        entityId: billId,
        version: version,
        snapshot: {
          ..._requireRow('invoices', billId, 'bill'),
          'items': [
            for (final r in db.select(
              'SELECT * FROM invoice_items WHERE invoice_id = ? ORDER BY sort_order;',
              [billId],
            ))
              Map<String, Object?>.of(r),
          ],
        },
        reason: reason,
      );

  void _insertRow(String table, Map<String, Object?> row) => db.execute(
        'INSERT INTO $table (${row.keys.join(', ')}) VALUES (${List.filled(row.length, '?').join(', ')});',
        row.values.toList(),
      );

  void _updateRow(String table, String id, Map<String, Object?> row) => db.execute(
        'UPDATE $table SET ${row.keys.map((k) => '$k = ?').join(', ')} WHERE id = ?;',
        [...row.values, id],
      );

  // ---------------------------------------------------------------------------
  // Finding documents
  // ---------------------------------------------------------------------------

  /// Documents without their lines, newest first.
  List<Invoice> findBills({
    Set<VoucherType>? types,
    String? partyId,
    String? branchId,
    DateTime? from,
    DateTime? to,
    String search = '',
    bool includeCancelled = true,
    bool includeDrafts = true,
    int? limit,
  }) {
    final where = <String>['i.deleted_at IS NULL'];
    final args = <Object?>[];
    void need(String clause, List<Object?> values) {
      where.add(clause);
      args.addAll(values);
    }

    if (types != null) {
      need('i.doc_type IN (${List.filled(types.length, '?').join(', ')})', [for (final t in types) t.value]);
    }
    if (partyId != null) need('i.party_id = ?', [partyId]);
    if (branchId != null) need('i.branch_id = ?', [branchId]);
    if (from != null) need('i.invoice_date >= ?', [_dayOf(from).toIso8601String()]);
    if (to != null) need('i.invoice_date < ?', [DateTime(to.year, to.month, to.day + 1).toIso8601String()]);
    if (!includeCancelled) need("i.status != 'cancelled'", []);
    if (!includeDrafts) need("i.status != 'draft'", []);
    final q = search.trim();
    if (q.isNotEmpty) {
      final like = '%${q.replaceAll('%', '')}%';
      final amount = Money.tryParse(q);
      need(
        '(i.invoice_no LIKE ? OR p.name LIKE ? OR i.notes LIKE ? OR i.grand_total_paise = ? OR EXISTS '
        '(SELECT 1 FROM invoice_items it WHERE it.invoice_id = i.id AND it.item_name LIKE ?))',
        [like, like, like, amount?.paise ?? -1, like],
      );
    }
    return [
      for (final r in db.select(
        '''
        SELECT i.*, p.name AS party_name, p.gstin AS party_gstin
        FROM invoices i LEFT JOIN parties p ON p.id = i.party_id
        WHERE ${where.join(' AND ')}
        ORDER BY i.invoice_date DESC, i.created_at DESC ${limit == null ? '' : 'LIMIT $limit'};
        ''',
        args,
      ))
        Invoice.fromRow(r),
    ];
  }

  /// What [id] was made from and what was made from it: the order of a bill, its credit notes.
  List<Invoice> getRelatedBills(String id) => [
        for (final r in db.select(
          '''
          SELECT i.*, p.name AS party_name, p.gstin AS party_gstin
          FROM invoices i LEFT JOIN parties p ON p.id = i.party_id
          WHERE i.deleted_at IS NULL
            AND (i.source_doc_id = ?1 OR i.id = (SELECT source_doc_id FROM invoices WHERE id = ?1))
          ORDER BY i.invoice_date, i.created_at;
          ''',
          [id],
        ))
          Invoice.fromRow(r),
      ];

  /// The payments, returns, discounts and TDS that count towards a bill, oldest first. Payments made
  /// without naming a bill settle the oldest ones by themselves and are not listed here.
  List<({LedgerEntry entry, Money amount})> getBillPayments(String billId) => [
        for (final r in db.select(
          '''
          SELECT v.*, l.amount_paise AS link_paise, p.name AS party_name, a.name AS account_name
          FROM payment_links l INNER JOIN vouchers v ON v.id = l.voucher_id
          LEFT JOIN parties p ON p.id = v.party_id LEFT JOIN accounts a ON a.id = v.account_id
          WHERE l.invoice_id = ? AND v.deleted_at IS NULL AND v.status != 'cancelled'
            AND NOT EXISTS (
              SELECT 1 FROM vouchers r
              WHERE r.reverses_id = v.id AND r.deleted_at IS NULL AND r.status != 'cancelled'
            )
          ORDER BY v.entry_date, v.entry_seq;
          ''',
          [billId],
        ))
          (entry: LedgerEntry.fromRow(r), amount: Money.paise(r['link_paise'] as int)),
      ];

  LedgerEntry? getEntryById(String id) => db
      .select(
        'SELECT v.*, p.name AS party_name, a.name AS account_name FROM vouchers v '
        'LEFT JOIN parties p ON p.id = v.party_id LEFT JOIN accounts a ON a.id = v.account_id WHERE v.id = ?;',
        [id],
      )
      .map(LedgerEntry.fromRow)
      .firstOrNull;

  /// The bills a payment was made for, with how much went to each.
  List<(String billNo, Money amount)> getBillsPaidBy(String entryId) => [
        for (final r in db.select(
          'SELECT i.invoice_no, l.amount_paise FROM payment_links l INNER JOIN invoices i ON i.id = l.invoice_id '
          'WHERE l.voucher_id = ? ORDER BY i.invoice_date, i.created_at;',
          [entryId],
        ))
          (r['invoice_no'] as String, Money.paise(r['amount_paise'] as int)),
      ];

  /// Everything the GST returns from [from] to [to] need.
  GstData getGstData(DateTime from, DateTime to) {
    final start = _dayOf(from).toIso8601String();
    final end = DateTime(to.year, to.month, to.day + 1).toIso8601String();
    const posted = "i.status != 'draft' AND i.doc_type IN ('sale_invoice', 'sale_debit_note', "
        "'credit_note', 'sales_return', 'purchase_bill', 'purchase_return', 'debit_note')";
    const period = 'i.invoice_date >= ? AND i.invoice_date < ?';
    final items = <String, List<InvoiceLineItem>>{};
    for (final r in db.select(
      'SELECT it.* FROM invoice_items it INNER JOIN invoices i ON i.id = it.invoice_id '
      'WHERE $posted AND $period ORDER BY it.sort_order;',
      [start, end],
    )) {
      (items[r['invoice_id'] as String] ??= []).add(InvoiceLineItem.fromRow(r));
    }
    final documents = [
      for (final r in db.select(
        '''
        SELECT i.*, p.name AS party_name, p.gstin AS party_gstin
        FROM invoices i LEFT JOIN parties p ON p.id = i.party_id
        WHERE $posted AND $period ORDER BY i.invoice_date, i.created_at;
        ''',
        [start, end],
      ))
        Invoice.fromRow(r, items: items[r['id']] ?? const []),
    ];
    final sources = {for (final d in documents) if (d.invoiceType.isReturnOrNote) ?d.sourceDocId};
    return GstData(
      business: getBusinessProfile(),
      from: from,
      to: to,
      documents: documents,
      sources: {for (final id in sources) id: ?getInvoiceById(id)},
      entriesWithoutBill: [
        for (final r in db.select(
          '''
          SELECT v.*, p.name AS party_name FROM vouchers v LEFT JOIN parties p ON p.id = v.party_id
          WHERE v.gst_applied = 1 AND v.invoice_id IS NULL AND v.deleted_at IS NULL AND v.status != 'cancelled'
            AND v.cgst_paise + v.sgst_paise + v.igst_paise > 0
            AND (v.voucher_type IN ('cash_in', 'cash_out')
              OR (v.voucher_type IN ('you_gave', 'you_got') AND v.account_id IS NULL))
            AND v.entry_date >= ? AND v.entry_date < ?
          ORDER BY v.entry_date, v.entry_seq;
          ''',
          [start, end],
        ))
          LedgerEntry.fromRow(r),
      ],
      parties: {
        for (final r in db.select('SELECT id, gstin, state_code FROM parties;'))
          r['id'] as String: (gstin: r['gstin'] as String, state: r['state_code'] as String),
      },
    );
  }

  /// Keeps the lines of a GSTR-2B file, in place of an earlier one for the same month.
  void saveGstr2b(String period, List<Gstr2bLine> lines) => _runInTransaction(() {
        db.execute('DELETE FROM gstr2b_lines WHERE period = ?;', [period]);
        for (final l in lines) {
          _insertRow('gstr2b_lines', {
            'id': newUuid(),
            'period': period,
            'kind': l.isCreditNote ? 'credit_note' : 'invoice',
            'supplier_gstin': l.supplierGstin,
            'supplier_name': l.supplierName,
            'doc_no': l.docNo,
            'doc_date': l.docDate.toIso8601String(),
            'total_paise': l.total.paise,
            'taxable_paise': l.taxable.paise,
            'cgst_paise': l.cgst.paise,
            'sgst_paise': l.sgst.paise,
            'igst_paise': l.igst.paise,
            'cess_paise': l.cess.paise,
            'itc_available': l.itcAvailable ? 1 : 0,
            'reverse_charge': l.reverseCharge ? 1 : 0,
          });
        }
        recordAuditEvent(
          eventType: 'GSTR2B_IMPORTED',
          summary: 'Imported ${lines.length} supplier bills from GSTR-2B for $period',
        );
      });

  List<Gstr2bLine> getGstr2b(String period) => [
        for (final r in db.select(
          'SELECT * FROM gstr2b_lines WHERE period = ? ORDER BY supplier_name, doc_date;',
          [period],
        ))
          Gstr2bLine(
            supplierGstin: r['supplier_gstin'] as String,
            supplierName: r['supplier_name'] as String,
            docNo: r['doc_no'] as String,
            docDate: DateTime.parse(r['doc_date'] as String),
            isCreditNote: r['kind'] == 'credit_note',
            total: Money.paise(r['total_paise'] as int),
            taxable: Money.paise(r['taxable_paise'] as int),
            cgst: Money.paise(r['cgst_paise'] as int),
            sgst: Money.paise(r['sgst_paise'] as int),
            igst: Money.paise(r['igst_paise'] as int),
            cess: Money.paise(r['cess_paise'] as int),
            itcAvailable: r['itc_available'] == 1,
            reverseCharge: r['reverse_charge'] == 1,
          ),
      ];

  /// TDS and TCS of a period: kept back from us, kept back by us, collected and paid.
  List<TaxAtSourceRow> getTaxAtSource(DateTime from, DateTime to) {
    final start = _dayOf(from).toIso8601String();
    final end = DateTime(to.year, to.month, to.day + 1).toIso8601String();
    return [
      for (final r in db.select(
        '''
        SELECT p.name, p.pan, p.gstin, v.voucher_no AS doc, v.entry_date AS day, v.tax_section AS section,
          v.tax_rate_bps AS rate, v.tax_base_paise AS base, v.amount_paise AS tax,
          CASE WHEN v.credit_paise > 0 THEN 'tds_receivable' ELSE 'tds_payable' END AS kind
        FROM vouchers v INNER JOIN parties p ON p.id = v.party_id
        WHERE v.voucher_type = 'tds' AND v.deleted_at IS NULL AND v.status != 'cancelled'
          AND v.entry_date >= ?1 AND v.entry_date < ?2
        UNION ALL
        SELECT p.name, p.pan, p.gstin, i.invoice_no, i.invoice_date, i.tax_section, i.tcs_bps,
          i.grand_total_paise - i.tcs_paise - i.round_off_paise,
          CASE WHEN i.doc_type IN ('sales_return', 'credit_note', 'purchase_return', 'debit_note')
            THEN -i.tcs_paise ELSE i.tcs_paise END,
          CASE WHEN i.doc_type IN ('sale_invoice', 'sale_debit_note', 'sales_return', 'credit_note')
            THEN 'tcs_payable' ELSE 'tcs_receivable' END
        FROM invoices i INNER JOIN parties p ON p.id = i.party_id
        WHERE i.tcs_paise > 0 AND i.ledger_entry_id IS NOT NULL AND i.deleted_at IS NULL
          AND i.status != 'cancelled' AND i.invoice_date >= ?1 AND i.invoice_date < ?2
        ORDER BY day;
        ''',
        [start, end],
      ))
        TaxAtSourceRow(
          kind: r['kind'] as String,
          partyName: r['name'] as String,
          pan: (r['pan'] as String).isNotEmpty
              ? r['pan'] as String
              : GstinValidator.extractPan(r['gstin'] as String) ?? '',
          document: r['doc'] as String,
          date: DateTime.parse(r['day'] as String),
          section: r['section'] as String,
          rate: RateBps(r['rate'] as int),
          base: Money.paise(r['base'] as int),
          tax: Money.paise(r['tax'] as int),
        ),
    ];
  }

  // ---------------------------------------------------------------------------
  // Taking documents back
  // ---------------------------------------------------------------------------

  /// Quotes, orders, challans and drafts are not in the books. They go to the Recycle Bin themselves.
  void deleteUnpostedBill(String id, {String reason = ''}) => _runInTransaction(() {
        final bill = getInvoiceById(id);
        if (bill == null || bill.deletedAt != null) return;
        if ((bill.ledgerEntryId ?? '').isNotEmpty) {
          deleteLedgerEntry(bill.ledgerEntryId!, reason: reason.isEmpty ? 'Moved to Recycle Bin' : reason);
          return;
        }
        if (_movesStock(bill)) _assertDateNotLocked(bill.invoiceDate);
        _updateRow('invoices', id, {
          'deleted_at': clock().toIso8601String(),
          'deleted_by': _activeProfileName,
          'delete_reason': reason,
        });
        _syncStockOfBill(id);
        recordAuditEvent(
          eventType: 'DOCUMENT_DELETED',
          summary: 'Moved ${bill.invoiceType.label.toLowerCase()} ${bill.invoiceNo} to the Recycle Bin',
          entityType: 'invoice',
          entityId: id,
        );
      });

  List<Invoice> getDeletedUnpostedBills() => [
        for (final r in db.select('''
          SELECT i.*, p.name AS party_name, p.gstin AS party_gstin
          FROM invoices i LEFT JOIN parties p ON p.id = i.party_id
          WHERE i.deleted_at IS NOT NULL AND COALESCE(i.ledger_entry_id, '') = ''
          ORDER BY i.deleted_at DESC;
        '''))
          Invoice.fromRow(r),
      ];

  void restoreUnpostedBill(String id) => _runInTransaction(() {
        final bill = getInvoiceById(id);
        if (bill == null || bill.deletedAt == null) return;
        _updateRow('invoices', id, {'deleted_at': null, 'deleted_by': null, 'delete_reason': null});
        _syncStockOfBill(id);
        if (_movesStock(bill)) _assertDateNotLocked(bill.invoiceDate);
        recordAuditEvent(
          eventType: 'DOCUMENT_RESTORED',
          summary: 'Restored ${bill.invoiceType.label.toLowerCase()} ${bill.invoiceNo}',
          entityType: 'invoice',
          entityId: id,
        );
      });

  // ---------------------------------------------------------------------------
  // Paid or not
  // ---------------------------------------------------------------------------

  void _touchVoucherParties(String voucherId) {
    for (final r in db.select(
      'SELECT DISTINCT party_id FROM journal_lines WHERE voucher_id = ? AND party_id IS NOT NULL;',
      [voucherId],
    )) {
      _touchedParties.add(r['party_id'] as String);
    }
  }

  /// Brings the paid amount and status of a party's bills in step with [getOpenItems], the one place
  /// that decides what is unpaid. Runs by itself at the end of every change to the party's entries,
  /// so an advance settles a new bill, and a returned cheque opens the bill again.
  void _refreshPartyBills(String partyId) {
    final bills = db.select(
      '''
      SELECT id, ledger_entry_id, grand_total_paise, paid_paise, status FROM invoices
      WHERE party_id = ? AND ledger_entry_id IS NOT NULL AND deleted_at IS NULL AND status != 'cancelled'
        AND doc_type IN ('sale_invoice', 'purchase_bill', 'sale_debit_note');
      ''',
      [partyId],
    );
    if (bills.isEmpty) return;
    final unpaid = {for (final i in getOpenItems(partyId)) i.voucherId: i.unpaid.paise};
    for (final b in bills) {
      final total = b['grand_total_paise'] as int;
      final paid = total - (unpaid[b['ledger_entry_id']] ?? 0);
      final status = (paid >= total
              ? InvoiceStatus.paid
              : paid > 0
                  ? InvoiceStatus.partlyPaid
                  : InvoiceStatus.sent)
          .value;
      if (paid == b['paid_paise'] && status == b['status']) continue;
      db.execute('UPDATE invoices SET paid_paise = ?, status = ? WHERE id = ?;', [paid, status, b['id']]);
    }
  }

  /// Once after an upgrade from an older file: bills get the paid amount the rest of the app shows, and
  /// payments by cheque get their place in the cheque list. A cheque is good for three months, so older
  /// ones count as cleared.
  void finishUpgradeToV4() => _runInTransaction(() {
        // Older versions wrote down the day the file was made as the start of GST, but did not use it.
        db.execute(
          'UPDATE business_profile SET gst_effective_date = NULL '
          'WHERE substr(gst_effective_date, 1, 10) <= substr(created_at, 1, 10);',
        );
        for (final r in db.select('SELECT DISTINCT party_id FROM invoices;')) {
          _touchedParties.add(r['party_id'] as String);
        }
        final now = clock();
        final threeMonthsAgo = DateTime(now.year, now.month - 3, now.day).toIso8601String();
        for (final r in db.select("SELECT id, entry_date FROM vouchers WHERE payment_mode = 'cheque';")) {
          _syncChequeOf(r['id'] as String);
          if ((r['entry_date'] as String).compareTo(threeMonthsAgo) < 0) {
            db.execute("UPDATE cheques SET status = 'cleared' WHERE voucher_id = ?;", [r['id']]);
          }
        }
      });

  /// A bill cannot go while a credit note or return on it is still in the books.
  void _assertNoReturns(String billId) {
    final notes = db.select(
      """
      SELECT invoice_no FROM invoices
      WHERE source_doc_id = ? AND deleted_at IS NULL AND status NOT IN ('cancelled', 'draft')
        AND doc_type IN ('sales_return', 'credit_note', 'purchase_return', 'debit_note');
      """,
      [billId],
    );
    if (notes.isEmpty) return;
    throw FinancialIntegrityException(
      '${notes.map((r) => r['invoice_no']).join(', ')} is made on this bill. Cancel that first.',
    );
  }
}
