part of 'ledger_controller.dart';

/// Bills, payments, cheques and GST returns. Every change says who may make it, like all others.
extension BillingActions on LedgerController {
  // ---------------------------------------------------------------------------
  // Bills
  // ---------------------------------------------------------------------------

  BillSettings get billSettings => _reader(const Access())?.getBillSettings() ?? const BillSettings();

  Future<void> saveBillSettings(BillSettings s) =>
      _commitMutation(LedgerController._settings, (db) => db.saveBillSettings(s));

  /// Settings of the business and of its bills together, because number prefixes live in both.
  Future<void> saveBusinessAndBillSettings(BusinessProfile p, BillSettings s) => _commitMutation(
        LedgerController._settings,
        (db) => db.runInTransaction(() {
          final problem = s.prefixProblem(p);
          if (problem != null) throw FinancialIntegrityException(problem);
          db.setSetting('billing', s.encode());
          db.updateBusinessProfile(p);
        }),
      );

  /// The amounts of a bill while it is being typed.
  BillTotals billTotals(BillDraft d) => _reader(const Access())!.totalsOf(d);

  bool gstAppliesTo(VoucherType type, DateTime day) =>
      _reader(const Access())?.gstAppliesTo(type, day) ?? false;

  ({String placeOfSupply, bool isInterstate}) supplyOf(BillDraft d) => _reader(const Access())!.supplyOf(d);

  List<GstRatePeriod> gstRatesFor(DateTime day) => _reader(const Access())?.gstRatesFor(day) ?? const [];

  Future<void> addGstRate(RateBps rate, {required DateTime from}) =>
      _commitMutation(LedgerController._settings, (db) => db.addGstRate(rate, from: from));

  List<BillLine> itemsUsedBefore({required bool forSale}) =>
      _reader(const Access())?.itemsUsedBefore(forSale: forSale) ?? const [];

  Invoice? getInvoiceById(String invoiceId) {
    final db = _reader(const Access());
    final bill = db?.getInvoiceById(invoiceId);
    return bill == null ? null : db!.visibleBills([bill]).firstOrNull;
  }

  List<Invoice> findBills({
    Set<VoucherType>? types,
    String? partyId,
    DateTime? from,
    DateTime? to,
    String search = '',
  }) {
    final db = _reader(const Access());
    return db?.visibleBills(db.findBills(
          types: types,
          partyId: partyId,
          branchId: _activeBranchId,
          from: from,
          to: to,
          search: search,
        )) ??
        const [];
  }

  List<Invoice> getRelatedBills(String id) {
    final db = _reader(const Access());
    return db?.visibleBills(db.getRelatedBills(id)) ?? const [];
  }

  List<({LedgerEntry entry, Money amount})> getBillPayments(String billId) => [
        for (final p in _reader(const Access())?.getBillPayments(billId) ??
            const <({LedgerEntry entry, Money amount})>[])
          if (_ledgerDb!.canSeeEntry(p.entry)) p,
      ];

  /// Bills of a party that still need money, oldest first.
  List<Invoice> getUnpaidBills(String partyId, {required bool received}) => findBills(
        partyId: partyId,
        types: received
            ? const {VoucherType.saleInvoice, VoucherType.saleDebitNote}
            : const {VoucherType.purchaseBill},
      ).where((b) => !b.isDraft && !b.isCancelled && b.balanceDue.isPositive).toList().reversed.toList();

  Future<String> saveBill(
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
  }) =>
      _commitMutation(
        (db) => Access(
          create: id == null,
          edit: id != null,
          partyIds: [d.partyId],
          branchId: db.branchForNewEntry(d.branchId ?? (id == null ? _activeBranchId : null)),
          voucherType: d.type,
          invoiceId: id,
        ),
        (db) => db.saveBill(
          d.inBranch(db.branchForNewEntry(d.branchId ?? (id == null ? _activeBranchId : null))),
          id: id,
          draft: draft,
          paidNow: paidNow,
          paidBy: paidBy,
          accountId: accountId,
          paymentReference: paymentReference,
          idempotencyKey: idempotencyKey,
          editReason: editReason,
          customNumber: customNumber,
        ),
      );

  Future<void> cancelInvoice(String invoiceId, {required String reason, bool keepPayments = false}) =>
      _commitMutation(
        (_) => Access(delete: true, invoiceId: invoiceId),
        (db) => db.cancelInvoice(invoiceId, reason: reason, keepPayments: keepPayments),
      );

  /// To the Recycle Bin.
  Future<void> deleteBill(String id) => _commitMutation(
        (_) => Access(delete: true, invoiceId: id),
        (db) => db.deleteUnpostedBill(id),
      );

  Future<void> restoreBill(String id) => _commitMutation(
        (_) => Access(delete: true, invoiceId: id),
        (db) => db.restoreUnpostedBill(id),
      );

  /// Quotes, orders, challans and drafts in the Recycle Bin. Bills are there as entries.
  List<Invoice> get deletedQuotes {
    final db = _reader(const Access());
    return db?.visibleBills(db.getDeletedUnpostedBills()) ?? const [];
  }

  // ---------------------------------------------------------------------------
  // Payments and cheques
  // ---------------------------------------------------------------------------

  /// Null for a cheque dated in the future: that one is only noted in the cheque list.
  Future<String?> recordPayment({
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
    String? branchId,
    String? idempotencyKey,
  }) =>
      _commitMutation(
        (db) => Access(
          create: true,
          partyIds: [partyId],
          branchId: db.branchForNewEntry(branchId ?? _activeBranchId),
          voucherType: received ? VoucherType.youGot : VoucherType.youGave,
        ),
        (db) => db.recordPayment(
          partyId: partyId,
          received: received,
          amount: amount,
          date: date,
          mode: mode,
          accountId: accountId,
          referenceNo: referenceNo,
          narration: narration,
          bills: bills,
          discount: discount,
          tds: tds,
          tdsSection: tdsSection,
          tdsRate: tdsRate,
          chequeBank: chequeBank,
          chequeDate: chequeDate,
          branchId: db.branchForNewEntry(branchId ?? _activeBranchId),
          idempotencyKey: idempotencyKey,
        ),
      );

  List<Cheque> getCheques() => [
        for (final c in _reader(const Access())?.getCheques() ?? const <Cheque>[])
          if (activePermissions.allowsParty(c.partyId) &&
              (activePermissions.restrictedBranchIds.isEmpty ||
                  activePermissions.restrictedBranchIds.contains(c.branchId)))
            c,
      ];

  Access _chequeAccess(Cheque c, {bool create = false, bool edit = false}) => Access(
        create: create,
        edit: edit,
        partyIds: [c.partyId],
        branchId: c.branchId,
        voucherType: c.isReceived ? VoucherType.youGot : VoucherType.youGave,
      );

  Future<void> depositCheque(Cheque c, {DateTime? date, String? accountId}) => _commitMutation(
        (_) => _chequeAccess(c, create: true),
        (db) => db.depositCheque(c.id, date: date, accountId: accountId),
      );

  Future<void> clearCheque(Cheque c, {DateTime? date}) =>
      _commitMutation((_) => _chequeAccess(c, edit: true), (db) => db.clearCheque(c.id, date: date));

  Future<void> returnCheque(
    Cheque c, {
    DateTime? date,
    String reason = '',
    Money bankCharge = Money.zero,
    Money partyCharge = Money.zero,
  }) =>
      _commitMutation(
        (_) => _chequeAccess(c, edit: true),
        (db) => db.returnCheque(
          c.id,
          date: date,
          reason: reason,
          bankCharge: bankCharge,
          partyCharge: partyCharge,
        ),
      );

  Future<void> cancelCheque(Cheque c) =>
      _commitMutation((_) => _chequeAccess(c, edit: true), (db) => db.cancelCheque(c.id));

  // ---------------------------------------------------------------------------
  // Recurring bills
  // ---------------------------------------------------------------------------

  List<RecurringBill> get recurringBills => [
        for (final r in _reader(const Access())?.getRecurringBills() ?? const <RecurringBill>[])
          if (_seesRecurring(r)) r,
      ];

  bool _seesRecurring(RecurringBill r) {
    final p = activePermissions;
    return p.allowsParty(r.partyId) &&
        (p.restrictedBranchIds.isEmpty || p.restrictedBranchIds.contains(r.draft['branchId'])) &&
        (p.restrictedVoucherTypes.isEmpty || p.restrictedVoucherTypes.contains(r.draft['type']));
  }

  Access _recurringAccess(LedgerDatabase db, String id, {bool delete = false}) {
    final r = db.getRecurringBills().where((r) => r.id == id).firstOrNull;
    return Access(
      edit: !delete,
      delete: delete,
      partyIds: [?r?.partyId],
      branchId: r?.draft['branchId'] as String?,
    );
  }

  Future<String> saveRecurringBill({
    String? id,
    required String title,
    required BillDraft bill,
    required String frequency,
    required DateTime nextRunDate,
    DateTime? endDate,
    int dueDays = 0,
    bool isActive = true,
  }) =>
      _commitMutation(
        (db) {
          if (id != null) db.authorize(_recurringAccess(db, id));
          return Access(
            create: id == null,
            edit: id != null,
            partyIds: [bill.partyId],
            branchId: db.branchForNewEntry(bill.branchId ?? _activeBranchId),
            voucherType: bill.type,
          );
        },
        (db) => db.saveRecurringBill(
          id: id,
          title: title,
          bill: bill.inBranch(db.branchForNewEntry(bill.branchId ?? _activeBranchId)),
          frequency: frequency,
          nextRunDate: nextRunDate,
          endDate: endDate,
          dueDays: dueDays,
          isActive: isActive,
        ),
      );

  Future<void> deleteRecurringBill(String id) => _commitMutation(
        (db) => _recurringAccess(db, id, delete: true),
        (db) => db.deleteRecurringBill(id),
      );

  Future<({List<String> made, List<({RecurringBill rule, String reason})> failed})>
      makeDueRecurringBills() => _commitMutation(
            (_) => const Access(create: true),
            (db) => db.makeDueRecurringBills(where: _seesRecurring),
          );

  // ---------------------------------------------------------------------------
  // On paper
  // ---------------------------------------------------------------------------

  Money? _balanceToPrint(BillSettings s, String? partyId) =>
      s.showPartyBalance && partyId != null && canViewBalances ? getPartySummary(partyId)?.netBalance : null;

  /// The document as a PDF. [paper] is for one time; without it the paper from the settings is used.
  Future<Uint8List> billPdf(String id, {BillPaper? paper}) async {
    final db = _reader(Access(export: true, invoiceId: id));
    final bill = getInvoiceById(id);
    if (db == null || bill == null) throw const FinancialIntegrityException('That bill no longer exists.');
    final settings = db.getBillSettings().copyWith(paper: paper);
    final source = bill.sourceDocId == null ? null : getInvoiceById(bill.sourceDocId!);
    return BillPdf.bill(BillPrintData(
      business: profile,
      settings: settings,
      bill: bill,
      party: getPartySummary(bill.partyId)?.party,
      against: source == null
          ? null
          : '${source.invoiceNo}, ${DateHelpers.shortDate.format(source.invoiceDate)}',
      partyBalance: bill.isSale ? _balanceToPrint(settings, bill.partyId) : null,
      branchAddress: _branchAddress(bill.branchId),
      partyFields: [for (final (f, v) in customTexts(RecordKind.party, bill.partyId)) if (f.isOnPaper) '${f.name}: $v'],
    ));
  }

  String? _branchAddress(String? id) {
    final address = allBranches.where((b) => b.id == id).firstOrNull?.address.trim() ?? '';
    return address.isEmpty ? null : address;
  }

  Future<Uint8List> receiptPdf(String entryId, {BillPaper? paper}) async {
    final db = _reader(Access(export: true, voucherId: entryId));
    final entry = db?.getEntryById(entryId);
    if (db == null || entry == null) throw const FinancialIntegrityException('That entry no longer exists.');
    final settings = db.getBillSettings().copyWith(paper: paper);
    return BillPdf.receipt(ReceiptPrintData(
      business: profile,
      settings: settings,
      entry: entry,
      party: entry.partyId == null ? null : getPartySummary(entry.partyId!)?.party,
      bills: db.getBillsPaidBy(entryId),
      partyBalance: _balanceToPrint(settings, entry.partyId),
    ));
  }

  static String _fileName(String number) => '${number.replaceAll(RegExp(r'[^a-zA-Z0-9]+'), '_')}.pdf';

  Future<String?> exportInvoicePdf(String invoiceId, {BillPaper? paper}) async {
    final bytes = await billPdf(invoiceId, paper: paper);
    final bill = getInvoiceById(invoiceId)!;
    return _export(
      fileName: _fileName(bill.invoiceNo),
      bytes: bytes,
      mimeType: 'application/pdf',
      subject: '${bill.invoiceNo} — ${profile.businessName}',
      text: bill.isSale && !bill.isCancelled
          ? '${bill.invoiceType.label} ${bill.invoiceNo} for ${bill.grandTotal.format(symbol: profile.currencySymbol, indianGrouping: profile.indianNumbering)} from ${profile.businessName}'
          : null,
    );
  }

  Future<String?> exportReceiptPdf(String entryId) async {
    final bytes = await receiptPdf(entryId);
    final entry = _ledgerDb!.getEntryById(entryId)!;
    return _export(
      fileName: _fileName(entry.voucherNo),
      bytes: bytes,
      mimeType: 'application/pdf',
      subject: '${entry.voucherNo} — ${profile.businessName}',
    );
  }

  /// Opens the print window. Null when the user closed it.
  Future<String?> printBill(String id, {BillPaper? paper}) async {
    final bytes = await billPdf(id, paper: paper);
    final no = getInvoiceById(id)!.invoiceNo;
    return _print(bytes, no, paper ?? billSettings.paper);
  }

  Future<String?> printReceipt(String entryId, {BillPaper? paper}) async =>
      _print(await receiptPdf(entryId, paper: paper), _ledgerDb!.getEntryById(entryId)!.voucherNo,
          paper ?? billSettings.paper);

  Future<String?> _print(Uint8List bytes, String number, BillPaper paper) async {
    final done = await Printer.show(bytes, name: number, format: BillPdf.formatOf(paper));
    if (!done) return null;
    _ledgerDb?.recordAuditEvent(eventType: 'PRINTED', summary: 'Printed $number');
    await _save();
    return 'Sent $number to the printer.';
  }

  /// A made-up bill on the chosen paper, to look at before the settings are saved.
  Future<Uint8List> sampleBillPdf(BusinessProfile p, BillSettings s) {
    final gst = p.gstEnabled && !p.compositionScheme;
    final day = DateTime.now();
    final draft = BillDraft(
      type: VoucherType.saleInvoice,
      partyId: '',
      date: day,
      lines: [
        BillLine(
          name: 'Basmati rice', hsn: '1006', unit: 'KG', gstRate: const RateBps(500),
          quantity: const QtyMilli(25000), rate: const Money.rupees(92), //
        ),
        BillLine(
          name: 'Steel container', description: '10 litre', hsn: '7323', unit: 'PCS',
          gstRate: const RateBps(500), quantity: const QtyMilli(2000), rate: const Money.rupees(640),
          discountRate: const RateBps(500), //
        ),
        const BillLine.charge('Delivery', Money.rupees(150), gstRate: RateBps(1800)),
      ],
    );
    final t = BillTotals.of(draft, gstApplied: gst, isInterstate: false);
    return BillPdf.bill(BillPrintData(
      business: p,
      settings: s,
      partyBalance: s.showPartyBalance ? t.grandTotal : null,
      bill: Invoice(
        id: '',
        invoiceNo: '${p.invoicePrefix}/${DateHelpers.shortFyTag(p.financialYear)}/0001',
        invoiceType: VoucherType.saleInvoice,
        partyId: '',
        partyName: 'Sample customer',
        invoiceDate: day,
        dueDate: day.add(const Duration(days: 15)),
        placeOfSupplyCode: p.stateCode,
        gstApplied: gst,
        isInterstate: false,
        isComposition: p.gstEnabled && p.compositionScheme,
        subtotal: t.subtotal,
        discountAmount: t.discount,
        taxableAmount: t.taxable,
        cgstTotal: t.cgst,
        sgstTotal: t.sgst,
        igstTotal: t.igst,
        cessTotal: t.cess,
        roundOff: t.roundOff,
        grandTotal: t.grandTotal,
        customFields: {for (final f in s.customFields) f: '…'},
        items: t.lines,
        createdAt: day,
      ),
    ));
  }

  // ---------------------------------------------------------------------------
  // GST returns, TDS and TCS
  // ---------------------------------------------------------------------------

  static const _returns = Access(balances: true, wholeBusiness: true);

  GstData getGstData(DateTime from, DateTime to) => _reader(_returns)!.getGstData(from, to);

  List<TaxAtSourceRow> getTaxAtSource(DateTime from, DateTime to) =>
      _reader(_returns)!.getTaxAtSource(from, to);

  List<Gstr2bLine> getGstr2b(String period) => _reader(_returns)!.getGstr2b(period);

  /// Reads a GSTR-2B file. Returns the month it is for, as MMYYYY.
  Future<String> importGstr2b(Uint8List bytes, {required String fallbackPeriod}) async {
    final file = Gstr2bFile.parse(bytes);
    final own = profile.gstin;
    if (file.gstin.isNotEmpty && own.isNotEmpty && file.gstin.toUpperCase() != own.toUpperCase()) {
      throw FinancialIntegrityException('This file is for ${file.gstin}, not for $own.');
    }
    final period = file.period.isEmpty ? fallbackPeriod : file.period;
    await _commitMutation(
      (_) => const Access(create: true, wholeBusiness: true),
      (db) => db.saveGstr2b(period, file.lines),
    );
    return period;
  }

  /// Saves or shares a return. [json] is the file the portal takes.
  Future<String?> exportReturn(String name, Uint8List bytes, {bool json = false}) {
    _reader(const Access(export: true, balances: true, wholeBusiness: true));
    return _export(
      fileName: '$name.${json ? 'json' : 'xlsx'}',
      bytes: bytes,
      mimeType: json
          ? 'application/json'
          : 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      subject: '${profile.businessName} — $name',
    );
  }
}
