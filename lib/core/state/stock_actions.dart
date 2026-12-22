part of 'ledger_controller.dart';

/// Items, stock, counter sales. Anybody in the file may see items and quantities; what goods cost and
/// what they earn needs the permission to see profit.
extension StockActions on LedgerController {
  static const _costs = Access(profit: true, wholeBusiness: true);

  /// All items that are not archived, by name.
  List<ItemStock> get items => _itemsCache ??= _reader(const Access())?.getItems() ?? const [];

  /// What can be put on a bill: everything except items that only stand for their sizes.
  List<ItemStock> get sellableItems => [for (final s in items) if (!s.item.isGroup) s];

  List<ItemStock> itemsIn(String? godownId) =>
      godownId == null ? items : _reader(const Access())?.getItems(godownId: godownId) ?? const [];

  List<ItemStock> get archivedItems => [
        for (final s in _reader(const Access())?.getItems(includeArchived: true) ?? const <ItemStock>[])
          if (s.item.isArchived) s,
      ];

  ItemStock? stockOf(String itemId) =>
      items.where((s) => s.item.id == itemId).firstOrNull ??
      archivedItems.where((s) => s.item.id == itemId).firstOrNull;

  Item? getItem(String id) => stockOf(id)?.item;

  String getItemImage(String id) => _reader(const Access())?.getItemImage(id) ?? '';

  ({Item item, String unit, String? serial})? findItemByCode(String code) =>
      _reader(const Access())?.findItemByCode(code);

  /// Whether the file has items or stock at all, to keep it out of the way of those who do not use it.
  bool get usesItems => items.isNotEmpty;

  bool get canSeeCosts => canViewProfit && !activePermissions.isLimited;

  List<RecipePart> getRecipe(String itemId) => _reader(const Access())?.getRecipe(itemId) ?? const [];

  Future<String> saveItem(
    Item item, {
    String? image,
    List<RecipePart>? recipe,
    List<String> sizes = const [],
    ({DateTime date, List<StockLine> lines})? opening,
    Map<String, String>? ownFields,
  }) =>
      _commitMutation(
        (_) => Access(create: item.id.isEmpty, edit: item.id.isNotEmpty),
        (db) => db.runInTransaction(() {
          final id = db.saveItem(item, image: image, recipe: recipe);
          if (ownFields != null) db.setCustomValues(id, ownFields);
          if (sizes.isNotEmpty) db.addSizes(id, sizes);
          if (opening != null) {
            db.setOpeningStock(id, date: opening.date, lines: [
              for (final l in opening.lines)
                StockLine(
                  itemId: id,
                  quantity: l.quantity,
                  unitCost: l.unitCost,
                  batchNo: l.batchNo,
                  batchExpiry: l.batchExpiry,
                  serials: l.serials,
                ),
            ]);
          }
          return id;
        }),
      );

  Future<void> archiveItem(String id, {bool archived = true}) => _commitMutation(
        (_) => Access(delete: archived, edit: !archived),
        (db) => db.archiveItem(id, archived: archived),
      );

  Future<void> deleteItem(String id) =>
      _commitMutation((_) => const Access(delete: true), (db) => db.deleteItem(id));

  int get itemsOnBillsOnly => _reader(const Access())?.countItemsOnBillsOnly() ?? 0;

  Future<int> addItemsFromBills({required bool tracksStock}) => _commitMutation(
        (_) => const Access(create: true),
        (db) => db.addItemsFromBills(tracksStock: tracksStock),
      );

  /// Saves the good lines of an item list. Stock in the list counts as opening stock, and only for
  /// items that have no stock entries yet.
  Future<({int added, int changed})> importItems(List<ItemImportRow> rows, {required DateTime stockDate}) =>
      _commitMutation(
        (_) => const Access(create: true, edit: true),
        (db) => db.runInTransaction(() {
          var added = 0, changed = 0;
          for (final r in rows.where((r) => r.item != null)) {
            final id = db.saveItem(r.item!);
            r.isNew ? added++ : changed++;
            final item = db.getItem(id)!;
            if (r.stock != null &&
                item.tracksStock &&
                !item.tracksBatches &&
                !item.tracksSerials &&
                db.getStockMoves(id).isEmpty) {
              db.setOpeningStock(id, date: stockDate, lines: [
                StockLine(
                  itemId: id,
                  quantity: r.stock!,
                  unitCost: item.purchasePrice.isPositive ? item.purchasePrice : null,
                ),
              ]);
            }
          }
          return (added: added, changed: changed);
        }),
      );

  /// Gives a barcode of our own to every item in [ids] that has none.
  Future<void> makeBarcodes(List<String> ids) => _commitMutation(
        (_) => const Access(edit: true),
        (db) => db.runInTransaction(() {
          var next = int.tryParse(db.getSetting('next_barcode') ?? '') ?? 1;
          for (final id in ids) {
            final item = db.getItem(id);
            if (item == null || item.barcode.isNotEmpty) continue;
            while (db.findItemByCode(LabelPdf.ownBarcode(next)) != null) {
              next++;
            }
            db.saveItem(item.copyWith(barcode: LabelPdf.ownBarcode(next++)));
          }
          db.setSetting('next_barcode', '$next');
        }),
      );

  // ---------------------------------------------------------------------------
  // Prices
  // ---------------------------------------------------------------------------

  List<PriceList> get priceLists => _reader(const Access())?.getPriceLists() ?? const [];

  PriceList? priceListOf(String? partyId) =>
      partyId == null || partyId.isEmpty ? null : _reader(const Access())?.priceListOf(partyId);

  Future<String> savePriceList(PriceList l) =>
      _commitMutation(LedgerController._settings, (db) => db.savePriceList(l));

  Future<void> deletePriceList(String id) =>
      _commitMutation(LedgerController._settings, (db) => db.deletePriceList(id));

  Future<void> setPriceListOf(String partyId, String? listId) => _commitMutation(
        (_) => Access(edit: true, partyIds: [partyId]),
        (db) => db.setPriceListOf(partyId, listId),
      );

  ({Money rate, String unit, DateTime date, bool isTaxInclusive})? lastPriceFor(
    String itemId,
    String partyId, {
    required bool forSale,
  }) =>
      _reader(const Access())?.lastPriceFor(itemId, partyId, forSale: forSale);

  /// An item as a line of a bill: its price for this party, in [unit], with or without GST as the bill
  /// needs it.
  BillLine lineFor(
    Item item, {
    required bool forSale,
    required bool withGst,
    required bool taxInclusive,
    String? unit,
    String? partyId,
    QtyMilli quantity = QtyMilli.one,
    List<String> serials = const [],
  }) {
    final u = unit ?? item.unit;
    final list = forSale ? priceListOf(partyId) : null;
    var rate = item.priceIn(u, !forSale ? item.purchasePrice : list?.priceOf(item) ?? item.salePrice);
    final priceHasTax = forSale && billSettings.pricesIncludeTax;
    if (withGst && item.taxKind == LineTaxKind.taxable && priceHasTax != taxInclusive) {
      final bps = item.gstRate.bps + item.cessRate.bps;
      rate = priceHasTax ? rate.extractTaxableFromInclusive(bps) : rate + rate.multiplyBps(bps);
    }
    return BillLine(
      itemId: item.id,
      name: item.name,
      description: item.description,
      hsn: item.hsn,
      quantity: quantity,
      unit: u,
      rate: rate,
      gstRate: withGst && item.taxKind == LineTaxKind.taxable ? item.gstRate : RateBps.zero,
      cessRate: withGst ? item.cessRate : RateBps.zero,
      cessPerUnit: withGst ? item.priceIn(u, item.cessPerUnit) : Money.zero,
      taxKind: withGst ? item.taxKind : LineTaxKind.taxable,
      serials: serials,
    );
  }

  // ---------------------------------------------------------------------------
  // Places, batches, movements
  // ---------------------------------------------------------------------------

  List<Godown> get godowns => _reader(const Access())?.getGodowns() ?? const [];
  List<Godown> get allGodowns => _reader(const Access())?.getGodowns(includeArchived: true) ?? const [];
  String godownName(String? id) => allGodowns.where((g) => g.id == id).firstOrNull?.name ?? '';

  Future<String> saveGodown({String? id, required String name, String address = '', bool isDefault = false}) =>
      _commitMutation(
        LedgerController._settings,
        (db) => db.saveGodown(id: id, name: name, address: address, isDefault: isDefault),
      );

  Future<void> archiveGodown(String id, {bool archived = true}) =>
      _commitMutation(LedgerController._settings, (db) => db.archiveGodown(id, archived: archived));

  Map<String, QtyMilli> getStockByGodown(String itemId) =>
      _reader(const Access())?.getStockByGodown(itemId) ?? const {};

  List<ItemBatch> getBatches(String itemId, {String? godownId, bool includeEmpty = false}) =>
      _reader(const Access())?.getBatches(itemId, godownId: godownId, includeEmpty: includeEmpty) ?? const [];

  List<(Item, ItemBatch)> getExpiringBatches(DateTime until) =>
      _reader(const Access())?.getExpiringBatches(until) ?? const [];

  List<String> getSerialsInStock(String itemId, {String? godownId}) =>
      _reader(const Access())?.getSerialsInStock(itemId, godownId: godownId) ?? const [];

  List<StockMove> getStockMoves(String itemId) => _reader(const Access())?.getStockMoves(itemId) ?? const [];

  List<StockPaper> getStockPapers({String? itemId}) =>
      _reader(const Access())?.getStockPapers(itemId: itemId, limit: 300) ?? const [];

  Future<String> saveStockPaper({
    required StockPaperKind kind,
    required DateTime date,
    required List<StockLine> lines,
    String? godownId,
    String? toGodownId,
    String reason = '',
    Money extraCost = Money.zero,
  }) =>
      _commitMutation(
        (_) => const Access(create: true),
        (db) => db.saveStockPaper(
          kind: kind,
          date: date,
          lines: lines,
          godownId: godownId,
          toGodownId: toGodownId,
          reason: reason,
          extraCost: extraCost,
        ),
      );

  Future<void> cancelStockPaper(String id) =>
      _commitMutation((_) => const Access(delete: true), (db) => db.cancelStockPaper(id));

  StockValuation get stockValuation => _reader(const Access())?.stockValuation ?? StockValuation.average;

  Future<void> saveStockSettings({required StockValuation valuation, required bool sellWithoutStock}) =>
      _commitMutation(
        LedgerController._settings,
        (db) => db.runInTransaction(() {
          db.setStockValuation(valuation);
          final p = db.getBusinessProfile();
          if (p.allowNegativeStock != sellWithoutStock) {
            db.updateBusinessProfile(p.copyWith(allowNegativeStock: sellWithoutStock));
          }
        }),
      );

  // ---------------------------------------------------------------------------
  // Reports
  // ---------------------------------------------------------------------------

  List<StockValueRow> getStockValue({DateTime? asOf, String? godownId}) =>
      _reader(_costs)?.getStockValue(asOf: asOf, godownId: godownId) ?? const [];

  List<StockSummaryRow> getStockSummary(DateTime from, DateTime to, {String? godownId}) =>
      _reader(const Access())?.getStockSummary(from, to, godownId: godownId) ?? const [];

  List<ItemProfitRow> getItemProfits(DateTime from, DateTime to) =>
      _reader(_costs)?.getItemProfits(from, to) ?? const [];

  List<IdleStockRow> getIdleStock(int days) => _reader(_costs)?.getIdleStock(days) ?? const [];

  /// Saves or shares any report as PDF, Excel or CSV.
  Future<String?> exportReport(ReportTable t, ReportFormat format) async {
    _reader(const Access(export: true));
    final bytes = switch (format) {
      ReportFormat.pdf => await ReportExport.pdf(t, profile),
      ReportFormat.excel => ReportExport.excel(t),
      ReportFormat.csv => ReportExport.csv(t),
    };
    return _export(
      fileName: '${t.title.replaceAll(RegExp(r'[^a-zA-Z0-9]+'), '_')}.${format.extension}',
      bytes: bytes,
      mimeType: format.mimeType,
      subject: '${profile.businessName} — ${t.title}',
    );
  }

  Future<String?> printReport(ReportTable t) async {
    _reader(const Access(export: true));
    return _print(await ReportExport.pdf(t, profile), t.title, BillPaper.a4);
  }

  // ---------------------------------------------------------------------------
  // Labels
  // ---------------------------------------------------------------------------

  Future<Uint8List> labelPdf(List<({Item item, int copies})> wanted, {required LabelPaper paper, bool prices = true, int skip = 0}) =>
      LabelPdf.labels(
        wanted,
        paper: paper,
        business: profile.businessName,
        price: (i) {
          final p = i.mrp.isPositive ? i.mrp : i.salePrice;
          return !prices || p.isZero ? '' : '${i.mrp.isPositive ? 'MRP ' : ''}${p.format(symbol: profile.currencySymbol)}';
        },
        skip: skip,
      );

  /// Opens the print window. Null when the user closed it.
  Future<String?> printLabels(List<({Item item, int copies})> wanted, {required LabelPaper paper, bool prices = true, int skip = 0}) async {
    final bytes = await labelPdf(wanted, paper: paper, prices: prices, skip: skip);
    return await Printer.show(bytes, name: 'Labels', format: paper.format) ? 'Sent the labels to the printer.' : null;
  }

  // ---------------------------------------------------------------------------
  // Counter sales
  // ---------------------------------------------------------------------------

  String? get walkInPartyId => _reader(const Access())?.getSetting('walk_in_party');

  Future<void> prepareCounter() async {
    if (walkInPartyId == null) {
      await _commitMutation((_) => const Access(create: true), (db) => db.walkInPartyId());
    }
  }

  Future<String> saveCounterSale(
    BillDraft d,
    List<Tender> tenders, {
    String? heldId,
    String? idempotencyKey,
  }) =>
      _commitMutation(
        (db) => Access(
          create: true,
          partyIds: [d.partyId],
          branchId: db.branchForNewEntry(d.branchId ?? _activeBranchId),
          voucherType: d.type,
          invoiceId: heldId,
        ),
        (db) => db.saveCounterSale(
          d.inBranch(db.branchForNewEntry(d.branchId ?? _activeBranchId)),
          tenders,
          heldId: heldId,
          idempotencyKey: idempotencyKey,
        ),
      );

  /// Puts a counter bill aside. Who may sell may also do this, again and again with the same bill.
  Future<String> holdCounterBill(BillDraft d, {String? heldId}) => _commitMutation(
        (db) => Access(
          create: true,
          partyIds: [d.partyId],
          branchId: db.branchForNewEntry(d.branchId ?? _activeBranchId),
          voucherType: d.type,
          invoiceId: heldId,
        ),
        (db) => db.saveBill(d.inBranch(db.branchForNewEntry(d.branchId ?? _activeBranchId)), id: heldId, draft: true),
      );

  List<Invoice> get heldBills {
    final db = _reader(const Access());
    return db?.visibleBills(db.getHeldBills()) ?? const [];
  }

  static const _drawer = Access(balances: true);

  CounterDay? get openCounterDay => _reader(const Access())?.getOpenCounterDay();
  List<CounterDay> getCounterDays() => _reader(_drawer)?.getCounterDays() ?? const [];

  Future<void> startCounterDay({required String accountId, required Money opening, CashCount count = const {}}) =>
      _commitMutation(
        (_) => const Access(create: true),
        (db) => db.openCounterDay(accountId: accountId, opening: opening, count: count),
      );

  Future<void> closeCounterDay({
    required Money counted,
    CashCount count = const {},
    bool bookDifference = false,
    String note = '',
  }) =>
      _commitMutation(
        (_) => const Access(create: true),
        (db) => db.closeCounterDay(counted: counted, count: count, bookDifference: bookDifference, note: note),
      );
}

enum ReportFormat {
  pdf('PDF', 'pdf', 'application/pdf'),
  excel('Excel', 'xlsx', 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet'),
  csv('CSV', 'csv', 'text/csv');

  final String label;
  final String extension;
  final String mimeType;
  const ReportFormat(this.label, this.extension, this.mimeType);
}
