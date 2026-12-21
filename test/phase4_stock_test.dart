import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:smrt_ledger/core/constants/accounting_constants.dart';
import 'package:smrt_ledger/core/database/ledger_database.dart';
import 'package:smrt_ledger/core/models/bill_draft.dart';
import 'package:smrt_ledger/core/models/counter.dart';
import 'package:smrt_ledger/core/models/item.dart';
import 'package:smrt_ledger/core/models/money.dart';
import 'package:smrt_ledger/core/models/stock.dart';
import 'package:smrt_ledger/core/services/stock_costs.dart';
import 'package:smrt_ledger/core/storage/sqlite_engine.dart';

QtyMilli n(num q) => QtyMilli((q * 1000).round());
Money rs(num r) => Money.paise((r * 100).round());

/// Items, stock and what it costs (§4 Phase 4), on the real database.
void main() {
  late LedgerDatabase db;
  late String asha, mill, tea;
  final day = DateTime(2026, 11, 10);

  setUp(() async {
    final session = await SmrtSqliteEngine.openEmpty();
    addTearDown(session.disposeAndWipe);
    db = LedgerDatabase(session.db);
    db.initializeNewVault(businessName: 'Rao Traders', stateCode: '27', gstEnabled: true);
    asha = db.saveParty(name: 'Asha', stateCode: '27');
    mill = db.saveParty(name: 'Mill', partyType: PartyType.supplier, stateCode: '27');
    tea = db.saveItem(Item(
      name: 'Tea',
      sku: 'TEA1',
      barcode: '890123',
      salePrice: rs(100),
      purchasePrice: rs(60),
      gstRate: const RateBps(500),
      otherUnits: [ItemUnit(unit: 'BOX', holds: n(12), barcode: '890124')],
    ));
  });

  QtyMilli left(String item) => db.getItems(includeArchived: true).firstWhere((s) => s.item.id == item).onHand;

  BillDraft bill(
    VoucherType type,
    num qty,
    num rate, {
    String? item,
    String unit = 'PCS',
    DateTime? on,
    String no = '',
    String? source,
    String batch = '',
    DateTime? expiry,
    List<String> serials = const [],
    List<BillLine> more = const [],
    ItcStatus itc = ItcStatus.eligible,
    String? godown,
  }) =>
      BillDraft(
        type: type,
        partyId: type.isSalesSide ? asha : mill,
        date: on ?? day,
        number: no,
        sourceId: source,
        itc: itc,
        roundOff: false,
        godownId: godown,
        lines: [
          BillLine(
            itemId: item ?? tea,
            name: db.getItem(item ?? tea)!.name,
            quantity: n(qty),
            unit: unit,
            rate: rs(rate),
            gstRate: const RateBps(500),
            batchNo: batch,
            batchExpiry: expiry,
            serials: serials,
          ),
          ...more,
        ],
      );

  var supplierNo = 0;
  String buy(num qty, num rate, {String? item, DateTime? on, String batch = '', DateTime? expiry, List<String> serials = const []}) =>
      db.saveBill(bill(VoucherType.purchaseBill, qty, rate,
          item: item, on: on, no: 'S${++supplierNo}', batch: batch, expiry: expiry, serials: serials));
  String sell(num qty, num rate, {String? item, DateTime? on, String unit = 'PCS', String batch = '', List<String> serials = const []}) =>
      db.saveBill(bill(VoucherType.saleInvoice, qty, rate, item: item, on: on, unit: unit, batch: batch, serials: serials));

  void neverBelowZero() => db.updateBusinessProfile(db.getBusinessProfile().copyWith(allowNegativeStock: false));

  void booksBalance() {
    expect(db.getTrialBalance().isBalanced, isTrue);
    final bs = db.getBalanceSheet();
    expect(bs.totalAssets, bs.totalLiabilitiesAndEquity);
  }

  group('bills move stock', () {
    test('bought comes in, sold goes out, also in another unit', () {
      buy(24, 60);
      expect(left(tea), n(24));
      sell(1, 1200, unit: 'BOX');
      expect(left(tea), n(12));
      sell(2.5, 100);
      expect(left(tea), n(9.5));
    });

    test('changing, cancelling, deleting and restoring a bill keep the stock right', () {
      buy(20, 60);
      final id = sell(5, 100);
      db.saveBill(bill(VoucherType.saleInvoice, 8, 100), id: id);
      expect(left(tea), n(12));
      db.deleteLedgerEntry(db.getInvoiceById(id)!.ledgerEntryId!);
      expect(left(tea), n(20));
      db.restoreLedgerEntry(db.getInvoiceById(id)!.ledgerEntryId!);
      expect(left(tea), n(12));
      db.cancelInvoice(id, reason: 'x');
      expect(left(tea), n(20));
    });

    test('a purged bill leaves nothing behind', () {
      buy(20, 60);
      final id = sell(5, 100);
      final entry = db.getInvoiceById(id)!.ledgerEntryId!;
      db.deleteLedgerEntry(entry);
      db.purgeFromRecycleBin(entry);
      expect(left(tea), n(20));
    });

    test('quotes, orders, drafts, notes and services do not touch it', () {
      buy(20, 60);
      final id = sell(5, 100);
      db.saveBill(bill(VoucherType.estimate, 5, 100));
      db.saveBill(bill(VoucherType.purchaseOrder, 5, 100));
      db.saveBill(bill(VoucherType.saleInvoice, 5, 100), draft: true);
      db.saveBill(bill(VoucherType.creditNote, 1, 100, source: id));
      final service = db.saveItem(const Item(name: 'Repair', isService: true));
      sell(1, 500, item: service);
      expect(left(tea), n(15));
      expect(db.getStockMoves(service), isEmpty);
    });

    test('goods that come back go in again, and those sent back go out', () {
      final p = buy(20, 60);
      final s = sell(5, 100);
      db.saveBill(bill(VoucherType.salesReturn, 2, 100, source: s));
      expect(left(tea), n(17));
      db.saveBill(bill(VoucherType.purchaseReturn, 4, 60, source: p));
      expect(left(tea), n(13));
    });

    test('a challan sends the goods, and its bill does not send them twice', () {
      buy(20, 60);
      final challan = db.saveBill(bill(VoucherType.deliveryChallan, 6, 100));
      expect(left(tea), n(14));
      final part = db.saveBill(bill(VoucherType.saleInvoice, 4, 100, source: challan, on: DateTime(2026, 11, 20)));
      expect(left(tea), n(14), reason: '4 billed, 2 still on the challan');
      expect(db.getStockMoves(tea).last.day, day, reason: 'they left with the challan');
      db.cancelInvoice(part, reason: 'x');
      expect(left(tea), n(14));
      db.deleteUnpostedBill(challan);
      expect(left(tea), n(20));
    });

    test('a locked month also protects the stock', () {
      buy(20, 60);
      final challan = db.saveBill(bill(VoucherType.deliveryChallan, 6, 100));
      db.lockPeriodUntil(DateTime(2026, 11, 30));
      expect(() => db.deleteUnpostedBill(challan), throwsA(isA<PeriodLockedException>()));
      expect(() => db.saveBill(bill(VoucherType.deliveryChallan, 1, 100)), throwsA(isA<PeriodLockedException>()));
      expect(
        () => db.saveStockPaper(kind: StockPaperKind.adjustment, date: day, lines: [StockLine(itemId: tea, quantity: n(1))]),
        throwsA(isA<PeriodLockedException>()),
      );
    });
  });

  group('selling without stock', () {
    test('is allowed until it is switched off, and then nothing is saved', () {
      sell(3, 100);
      expect(left(tea), n(-3));
      neverBelowZero();
      buy(10, 60);
      expect(() => sell(8, 100), throwsA(predicate((e) => '$e'.contains('Not enough "Tea": 7 PCS there, 8 needed'))));
      expect(left(tea), n(7));
      expect(db.findBills(types: {VoucherType.saleInvoice}), hasLength(1));
    });

    test('also when a purchase is taken away', () {
      final p = buy(10, 60);
      sell(8, 100);
      neverBelowZero();
      expect(() => db.cancelInvoice(p, reason: 'x'), throwsA(isA<FinancialIntegrityException>()));
      expect(left(tea), n(2));
    });

    test('what is short already can still be put right step by step', () {
      sell(8, 100);
      neverBelowZero();
      buy(5, 60);
      expect(left(tea), n(-3));
    });
  });

  group('items', () {
    test('an item with stock or bills cannot be deleted, only archived when it is empty (spec §5)', () {
      buy(5, 60);
      expect(() => db.deleteItem(tea), throwsA(predicate((e) => '$e'.contains('Archive it instead'))));
      expect(() => db.archiveItem(tea), throwsA(predicate((e) => '$e'.contains('still 5 PCS'))));
      sell(5, 100);
      db.archiveItem(tea);
      expect(db.getItems(), isEmpty);
      db.archiveItem(tea, archived: false);
      expect(db.getItems(), hasLength(1));
      final unused = db.saveItem(const Item(name: 'Typo'));
      db.deleteItem(unused);
      expect(db.getItem(unused), isNull);
    });

    test('names, codes and barcodes belong to one item', () {
      expect(() => db.saveItem(const Item(name: 'tea')), throwsA(isA<FinancialIntegrityException>()));
      expect(() => db.saveItem(const Item(name: 'X', sku: 'tea1')), throwsA(isA<FinancialIntegrityException>()));
      expect(() => db.saveItem(const Item(name: 'X', barcode: '890124')), throwsA(isA<FinancialIntegrityException>()));
    });

    test('a code finds the item, its unit or its serial number', () {
      expect(db.findItemByCode('890123')!.unit, 'PCS');
      expect(db.findItemByCode('890124')!.unit, 'BOX');
      expect(db.findItemByCode('tea1')!.item.id, tea);
      final phone = db.saveItem(const Item(name: 'Phone', tracksSerials: true));
      buy(1, 9000, item: phone, serials: ['IMEI1']);
      expect(db.findItemByCode('IMEI1')!.serial, 'IMEI1');
      expect(db.findItemByCode('nothing'), isNull);
    });

    test('the way stock is counted cannot change under it', () {
      buy(24, 60);
      sell(1, 1200, unit: 'BOX');
      final item = db.getItem(tea)!;
      expect(
        () => db.saveItem(item.copyWith(otherUnits: [ItemUnit(unit: 'BOX', holds: n(10))])),
        throwsA(isA<FinancialIntegrityException>()),
      );
      expect(() => db.saveItem(item.copyWith(tracksStock: false)), throwsA(isA<FinancialIntegrityException>()));
      expect(
        () => db.saveItem(Item(id: tea, name: 'Tea', unit: 'KG', otherUnits: item.otherUnits)),
        throwsA(isA<FinancialIntegrityException>()),
      );
    });

    test('sizes share the details of their item, and only they can be sold', () {
      final shirt = db.saveItem(Item(name: 'Shirt', isGroup: true, salePrice: rs(400), gstRate: const RateBps(500)));
      db.addSizes(shirt, ['Red, M', 'Red, L', 'red, m']);
      final sizes = db.getItems().where((s) => s.item.groupId == shirt).toList();
      expect([for (final s in sizes) s.item.name], ['Shirt Red, L', 'Shirt Red, M']);
      expect(sizes.first.item.salePrice, rs(400));
      expect(() => sell(1, 400, item: shirt), throwsA(predicate((e) => '$e'.contains('Choose which "Shirt"'))));
      db.saveItem(db.getItem(shirt)!.copyWith(name: 'Polo', hsn: '6105'));
      expect(db.getItem(sizes.first.item.id)!.name, 'Polo Red, L');
      expect(db.getItem(sizes.first.item.id)!.hsn, '6105');
    });

    test('goods on old bills can become items', () {
      db.saveBill(BillDraft(type: VoucherType.saleInvoice, partyId: asha, date: day, lines: [
        BillLine(name: 'Rice', hsn: '1006', unit: 'KG', rate: rs(50), gstRate: const RateBps(500)),
      ]));
      expect(db.countItemsOnBillsOnly(), 1);
      expect(db.addItemsFromBills(tracksStock: true), 1);
      final rice = db.getItems().firstWhere((s) => s.item.name == 'Rice').item;
      expect((rice.salePrice, rice.unit, rice.hsn), (rs(50), 'KG', '1006'));
      expect(db.addItemsFromBills(tracksStock: true), 0);
    });

    test('without stock, old sales count for the new item in the reports', () {
      db.saveBill(BillDraft(type: VoucherType.saleInvoice, partyId: asha, date: day, lines: [
        BillLine(name: 'Rice', unit: 'KG', quantity: n(3), rate: rs(50)),
        BillLine(name: 'rice ', unit: 'BAG', rate: rs(900)),
      ]));
      db.addItemsFromBills(tracksStock: false);
      final sold = db.getItemProfits(day, day).where((r) => r.name.trim().toLowerCase() == 'rice');
      expect(sold.map((r) => r.sales), [rs(50 * 3)]);
      expect(db.getStockMoves(sold.single.itemId), isEmpty);
    });

    test('price lists: a percentage off, or a price of its own', () {
      final sugar = db.saveItem(Item(name: 'Sugar', salePrice: rs(50)));
      final list = db.savePriceList(PriceList(id: '', name: 'Wholesale', adjust: const RateBps(-1000), prices: {tea: rs(85)}));
      db.setPriceListOf(asha, list);
      final l = db.priceListOf(asha)!;
      expect(l.priceOf(db.getItem(tea)!), rs(85));
      expect(l.priceOf(db.getItem(sugar)!), rs(45));
      db.deletePriceList(list);
      expect(db.priceListOf(asha), isNull);
    });

    test('the last price for a party is remembered', () {
      buy(10, 60);
      sell(1, 95);
      sell(1, 90, on: DateTime(2026, 11, 12));
      expect(db.lastPriceFor(tea, asha, forSale: true)!.rate, rs(90));
      expect(db.lastPriceFor(tea, mill, forSale: true), isNull);
    });
  });

  group('places', () {
    test('goods move between godowns without changing their value', () {
      buy(10, 60);
      final shop = db.saveGodown(name: 'Shop');
      final before = db.getStockValue().single.value;
      db.saveStockPaper(
        kind: StockPaperKind.transfer,
        date: day,
        toGodownId: shop,
        lines: [StockLine(itemId: tea, quantity: n(4))],
      );
      expect(db.getStockByGodown(tea), {'main': n(6), shop: n(4)});
      expect(db.getStockValue().single.value, before);
      expect(db.getStockValue(godownId: shop).single.value, rs(240));
      expect(() => db.archiveGodown(shop), throwsA(isA<FinancialIntegrityException>()));
      expect(() => db.archiveGodown('main'), throwsA(isA<FinancialIntegrityException>()));
    });

    test('a bill takes goods from its own godown, and that one must have them', () {
      buy(10, 60);
      final shop = db.saveGodown(name: 'Shop');
      neverBelowZero();
      expect(
        () => db.saveBill(bill(VoucherType.saleInvoice, 1, 100, godown: shop)),
        throwsA(predicate((e) => '$e'.contains('in Shop'))),
      );
    });
  });

  group('batches and serial numbers', () {
    late String pills;
    setUp(() => pills = db.saveItem(Item(name: 'Pills', tracksBatches: true, purchasePrice: rs(10))));

    test('each batch has its own stock and expiry', () {
      buy(10, 10, item: pills, batch: 'A1', expiry: DateTime(2027, 6, 30));
      buy(10, 10, item: pills, batch: 'B2', expiry: DateTime(2027, 1, 31));
      expect([for (final b in db.getBatches(pills)) b.batchNo], ['B2', 'A1'], reason: 'the first to expire on top');
      sell(4, 20, item: pills, batch: 'b2');
      expect(db.getBatches(pills).first.onHand, n(6));
      expect(db.getExpiringBatches(DateTime(2027, 3)).single.$2.batchNo, 'B2');
      neverBelowZero();
      expect(() => sell(7, 20, item: pills, batch: 'B2'), throwsA(predicate((e) => '$e'.contains('of batch B2'))));
      expect(() => sell(1, 20, item: pills), throwsA(predicate((e) => '$e'.contains('Choose the batch'))));
      expect(
        () => buy(1, 10, item: pills, batch: 'A1', expiry: DateTime(2028)),
        throwsA(predicate((e) => '$e'.contains('one expiry date'))),
      );
    });

    test('taking stock away without naming a batch uses the one that expires first', () {
      buy(10, 10, item: pills, batch: 'A1', expiry: DateTime(2027, 6, 30));
      buy(10, 10, item: pills, batch: 'B2', expiry: DateTime(2027, 1, 31));
      db.saveStockPaper(
        kind: StockPaperKind.adjustment,
        date: day,
        reason: 'Damaged',
        lines: [StockLine(itemId: pills, quantity: n(-12))],
      );
      expect({for (final b in db.getBatches(pills, includeEmpty: true)) b.batchNo: b.onHand}, {'B2': n(0), 'A1': n(8)});
    });

    test('a serial number is in stock once', () {
      final phone = db.saveItem(const Item(name: 'Phone', tracksSerials: true));
      expect(() => buy(2, 9000, item: phone, serials: ['A']), throwsA(isA<FinancialIntegrityException>()));
      buy(2, 9000, item: phone, serials: ['A', 'B']);
      expect(() => buy(1, 9000, item: phone, serials: ['A']), throwsA(predicate((e) => '$e'.contains('in stock already'))));
      final s = sell(1, 12000, item: phone, serials: ['A']);
      expect(db.getSerialsInStock(phone), ['B']);
      neverBelowZero();
      expect(() => sell(1, 12000, item: phone, serials: ['A']), throwsA(isA<FinancialIntegrityException>()));
      db.saveBill(bill(VoucherType.salesReturn, 1, 12000, item: phone, source: s, serials: ['A']));
      expect(db.getSerialsInStock(phone), ['A', 'B']);
      expect(db.getSerialHistory(phone, 'A'), hasLength(3));
    });
  });

  group('stock papers', () {
    test('opening stock is set, set again and valued', () {
      db.setOpeningStock(tea, date: DateTime(2026, 4, 1), lines: [StockLine(itemId: tea, quantity: n(10), unitCost: rs(55))]);
      expect(db.getStockValue().single.value, rs(550));
      db.setOpeningStock(tea, date: DateTime(2026, 4, 1), lines: [StockLine(itemId: tea, quantity: n(12), unitCost: rs(50))]);
      expect(left(tea), n(12));
      expect(db.getStockValue().single.value, rs(600));
      final bs = db.getBalanceSheet();
      expect(bs.netProfitOrLoss, Money.zero, reason: 'what was there at the start is not profit');
      booksBalance();
    });

    test('a count books the difference', () {
      buy(10, 60);
      final id = db.saveStockPaper(kind: StockPaperKind.count, date: day, lines: [StockLine(itemId: tea, quantity: n(8))]);
      expect(left(tea), n(8));
      expect(db.getStockPapers(kind: StockPaperKind.count).single.lines.single.expected, n(10));
      db.cancelStockPaper(id);
      expect(left(tea), n(10));
      expect(db.getStockPapers().single.isCancelled, isTrue);
    });

    test('something made from parts costs what went into it', () {
      final sugar = db.saveItem(Item(name: 'Sugar', unit: 'KG', purchasePrice: rs(40)));
      final gift = db.saveItem(
        const Item(name: 'Gift box'),
        recipe: [(itemId: tea, quantity: n(2)), (itemId: sugar, quantity: n(0.5))],
      );
      expect(db.getRecipe(gift), hasLength(2));
      expect(
        () => db.saveItem(db.getItem(tea)!, recipe: [(itemId: gift, quantity: n(1))]),
        throwsA(predicate((e) => '$e'.contains('part of itself'))),
      );
      buy(10, 60);
      buy(5, 40, item: sugar);
      db.saveStockPaper(kind: StockPaperKind.production, date: day, extraCost: rs(30), lines: [
        StockLine(itemId: gift, quantity: n(3)),
        StockLine(itemId: tea, quantity: n(6)),
        StockLine(itemId: sugar, quantity: n(1.5)),
      ]);
      expect((left(gift), left(tea), left(sugar)), (n(3), n(4), n(3.5)));
      expect(db.getStockValue().firstWhere((r) => r.item.id == gift).value, rs(6 * 60 + 1.5 * 40 + 30));
    });
  });

  group('what stock costs', () {
    test('average and first in, first out', () {
      buy(10, 60, on: DateTime(2026, 11, 1));
      buy(10, 80, on: DateTime(2026, 11, 2));
      sell(12, 100, on: DateTime(2026, 11, 3));
      expect(db.getStockValue().single.value, rs(8 * 70));
      db.setStockValuation(StockValuation.fifo);
      expect(db.getStockValue().single.value, rs(8 * 80));
      final p = db.getItemProfits(DateTime(2026, 11), DateTime(2026, 11, 30)).single;
      expect((p.quantity, p.sales, p.cost), (n(12), rs(1200), rs(760)));
    });

    test('freight on a purchase and GST that cannot be claimed are part of the cost', () {
      final sugar = db.saveItem(const Item(name: 'Sugar'));
      db.saveBill(bill(VoucherType.purchaseBill, 10, 60, no: 'F1', itc: ItcStatus.blocked, more: [
        BillLine(itemId: sugar, name: 'Sugar', quantity: n(10), rate: rs(20), gstRate: const RateBps(500)),
        BillLine.charge('Freight', rs(80), gstRate: const RateBps(500)),
      ]));
      final value = {for (final r in db.getStockValue()) r.item.name: r.value};
      // 600 and 200 with 5% each, and 84 of freight shared 3 to 1.
      expect(value, {'Tea': rs(630 + 63), 'Sugar': rs(210 + 21)});
      booksBalance();
    });

    test('profit is sales less what the sold goods cost, in each period', () {
      db.setOpeningStock(tea, date: DateTime(2026, 4, 1), lines: [StockLine(itemId: tea, quantity: n(10), unitCost: rs(50))]);
      buy(10, 60, on: DateTime(2026, 5, 5));
      sell(5, 100, on: DateTime(2026, 5, 6));
      sell(5, 100, on: DateTime(2026, 6, 6));
      final may = db.getProfitAndLoss(startDate: DateTime(2026, 5), endDate: DateTime(2026, 5, 31));
      expect((may.openingStock, may.totalPurchases, may.closingStock), (rs(500), rs(600), rs(15 * 55)));
      expect(may.grossProfit, rs(500 - 5 * 55));
      final year = db.getProfitAndLoss(startDate: DateTime(2026, 4), endDate: DateTime(2027, 3, 31));
      expect(year.openingStock, rs(500));
      expect(year.grossProfit, rs(1000 - 10 * 55));
      booksBalance();
    });

    test('a purchase entered after the sale puts the cost right', () {
      sell(5, 100, on: DateTime(2026, 11, 3));
      expect(db.getProfitAndLoss().grossProfit, rs(500 - 300), reason: 'the usual purchase price until then');
      buy(5, 70, on: DateTime(2026, 11, 4));
      expect(db.getStockValue(), isEmpty);
      expect(db.getProfitAndLoss().grossProfit, rs(500 - 350));
      expect(db.getItemProfits(DateTime(2026, 11), DateTime(2026, 11, 30)).single.cost, rs(350));
      booksBalance();
    });

    test('nothing is lost: what came in is there, or was the cost of what went out', () {
      for (final method in StockValuation.values) {
        for (var seed = 0; seed < 200; seed++) {
          final r = Random(seed);
          final costs = StockCosts(method, usualCost: (_) => Money.paise(r.nextInt(5000)));
          var cameIn = 0;
          final moves = <StockMove>[];
          for (var i = 0; i < 60; i++) {
            final item = 'i${r.nextInt(3)}';
            final q = 1 + r.nextInt(5000);
            final d = DateTime(2026, 1, 1 + r.nextInt(20));
            if (r.nextInt(3) == 0) {
              final cost = r.nextInt(900000);
              cameIn += cost;
              moves.add(StockMove(id: '$i', itemId: item, godownId: 'g', day: d, kind: StockMoveKind.purchase,
                  quantity: QtyMilli(q), cost: Money.paise(cost)));
            } else {
              moves.add(StockMove(id: '$i', itemId: item, godownId: 'g', day: d, kind: StockMoveKind.sale,
                  quantity: QtyMilli(-q), billId: 'b$i'));
            }
          }
          costs.run(moves);
          final out = costs.goodsOut.fold(0, (t, c) => t + c.cost.paise);
          expect(costs.total.paise + out, cameIn, reason: '$method, seed $seed');
          var sum = 0;
          for (final id in costs.items) {
            final s = costs.stockOf(id);
            sum += s.value.paise;
            expect(s.quantity.milli,
                moves.where((m) => m.itemId == id).fold<int>(0, (t, m) => t + m.quantity.milli));
            expect(s.quantity.milli >= 0 ? s.value.paise >= 0 : s.value.paise <= 0, isTrue, reason: 'seed $seed');
          }
          expect(sum, costs.total.paise);
        }
      }
    });
  });

  group('counter sales', () {
    late String cash;
    late String walkIn;
    setUp(() {
      cash = db.getPaymentAccounts().firstWhere((a) => a.accountType == AccountType.cash).id;
      walkIn = db.walkInPartyId();
      buy(20, 60);
    });
    BillDraft counterBill(num qty, {String? party}) => BillDraft(
          type: VoucherType.saleInvoice,
          partyId: party ?? walkIn,
          date: DateTime.now(),
          isCounterSale: true,
          lines: [BillLine(itemId: tea, name: 'Tea', quantity: n(qty), rate: rs(100))],
        );

    test('part cash, part UPI, and nobody asked for a name', () {
      expect(db.walkInPartyId(), walkIn);
      final id = db.saveCounterSale(counterBill(3), [Tender(PaymentMode.cash, rs(100)), Tender(PaymentMode.upi, rs(200))]);
      expect(db.getInvoiceById(id)!.status, InvoiceStatus.paid);
      expect(db.getPartySummary(walkIn)!.netBalance, Money.zero);
      expect(left(tea), n(17));
      expect(() => db.saveCounterSale(counterBill(1), [Tender(PaymentMode.cash, rs(50))]),
          throwsA(predicate((e) => '$e'.contains('Choose the customer'))));
      expect(() => db.saveCounterSale(counterBill(1), [Tender(PaymentMode.cash, rs(150))]),
          throwsA(isA<FinancialIntegrityException>()));
      db.saveCounterSale(counterBill(1, party: asha), const []);
      expect(db.getPartySummary(asha)!.netBalance, rs(100));
      booksBalance();
    });

    test('a bill put aside touches nothing until it is finished', () {
      final held = db.saveBill(counterBill(3), draft: true);
      expect(left(tea), n(20));
      expect(db.getHeldBills().single.id, held);
      db.saveCounterSale(counterBill(2), [Tender(PaymentMode.cash, rs(200))], heldId: held);
      expect(db.getHeldBills(), isEmpty);
      expect(left(tea), n(18));
    });

    test('the day is counted open and closed, and a difference can be booked', () {
      db.openCounterDay(accountId: cash, opening: rs(500), count: {500: 1});
      expect(() => db.openCounterDay(accountId: cash, opening: rs(1)), throwsA(isA<FinancialIntegrityException>()));
      db.saveCounterSale(counterBill(3), [Tender(PaymentMode.cash, rs(100)), Tender(PaymentMode.upi, rs(200))]);
      db.addLedgerEntry(voucherType: VoucherType.cashOut, amount: rs(40), accountId: cash, category: 'Tea for staff');
      final day = db.getOpenCounterDay()!;
      expect((day.expected, day.billCount, day.sales), (rs(560), 1, rs(300)));
      expect(day.received, {PaymentMode.cash: rs(100), PaymentMode.upi: rs(200)});
      final before = db.getPaymentAccounts().firstWhere((a) => a.id == cash).currentBalance;
      db.closeCounterDay(counted: rs(550), count: {500: 1, 50: 1}, bookDifference: true);
      expect(db.getOpenCounterDay(), isNull);
      final closed = db.getCounterDays().single;
      expect((closed.expected, closed.closing, closed.difference, closed.sales), (rs(560), rs(550), -rs(10), rs(300)));
      expect(closed.closingCount, {500: 1, 50: 1});
      expect(db.getPaymentAccounts().firstWhere((a) => a.id == cash).currentBalance, before - rs(10));
      booksBalance();
    });
  });

  test('reports: stock summary and goods that do not sell', () {
    db.clock = () => DateTime(2026, 12, 21, 10);
    buy(10, 60, on: DateTime(2026, 5, 5));
    sell(3, 100, on: DateTime(2026, 6, 6));
    final s = db.getStockSummary(DateTime(2026, 6), DateTime(2026, 6, 30)).single;
    expect((s.opening, s.bought, s.sold, s.other, s.closing), (n(10), n(0), n(3), n(0), n(7)));
    expect(db.getIdleStock(90).single.value, rs(420));
    expect(db.getIdleStock(365), isEmpty);
  });
}
