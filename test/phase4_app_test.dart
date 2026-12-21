import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:smrt_ledger/core/constants/accounting_constants.dart';
import 'package:smrt_ledger/core/database/ledger_database.dart';
import 'package:smrt_ledger/core/models/item.dart';
import 'package:smrt_ledger/core/models/money.dart';
import 'package:smrt_ledger/core/models/report_table.dart';
import 'package:smrt_ledger/core/models/stock.dart';
import 'package:smrt_ledger/core/services/csv.dart';
import 'package:smrt_ledger/core/services/item_import.dart';
import 'package:smrt_ledger/core/services/label_pdf.dart';
import 'package:smrt_ledger/core/services/report_export.dart';
import 'package:smrt_ledger/core/services/xlsx.dart';
import 'package:smrt_ledger/core/state/ledger_controller.dart';

import 'support/app_harness.dart';

QtyMilli n(num q) => QtyMilli((q * 1000).round());
Money rs(num r) => Money.paise((r * 100).round());

void main() {
  setUp(useTempDocuments);

  group('prices on a bill', () {
    late LedgerController ctrl;
    late Item soap;
    setUp(() async {
      ctrl = await openTestApp(gstEnabled: true);
      final id = await ctrl.saveItem(Item(
        name: 'Soap',
        salePrice: rs(118),
        purchasePrice: rs(80),
        gstRate: const RateBps(1800),
        otherUnits: [ItemUnit(unit: 'BOX', holds: n(10), salePrice: rs(1100))],
      ));
      soap = ctrl.getItem(id)!;
    });

    Money rate({bool inclusive = false, bool gst = true, String? unit, String? party, bool sale = true}) => ctrl
        .lineFor(soap, forSale: sale, withGst: gst, taxInclusive: inclusive, unit: unit, partyId: party)
        .rate;

    test('GST is added or taken out only when the item and the bill differ', () async {
      expect(rate(), rs(118));
      expect(rate(inclusive: true), rs(139.24));
      await ctrl.saveBillSettings(ctrl.billSettings.copyWith(pricesIncludeTax: true));
      expect(rate(inclusive: true), rs(118));
      expect(rate(), rs(100));
      expect(rate(gst: false), rs(118), reason: 'without GST the price stays the price');
      expect(rate(sale: false), rs(80), reason: 'a purchase price has no GST in it');
    });

    test('a box has its own price, and a customer their price list', () async {
      expect(rate(unit: 'BOX'), rs(1100));
      final asha = await ctrl.saveParty(name: 'Asha');
      final list = await ctrl.savePriceList(const PriceList(id: '', name: 'Wholesale', adjust: RateBps(-1000)));
      await ctrl.setPriceListOf(asha, list);
      expect(rate(party: asha), rs(106.2));
      expect(rate(party: asha, unit: 'BOX'), rs(1062));
    });
  });

  test('staff see quantities, but not what goods cost or earn', () async {
    final ctrl = await openTestApp();
    final id = await ctrl.saveItem(
      Item(name: 'Tea', purchasePrice: rs(60)),
      opening: (date: DateTime(2026, 4, 1), lines: [StockLine(itemId: '', quantity: n(5), unitCost: rs(60))]),
    );
    await actAs(ctrl, ProfileRole.staff);
    expect(ctrl.stockOf(id)!.onHand, n(5));
    expect(ctrl.canSeeCosts, isFalse);
    expect(ctrl.getStockValue, throwsA(isA<PermissionDeniedException>()));
    expect(() => ctrl.getItemProfits(DateTime(2026), DateTime(2027)), throwsA(isA<PermissionDeniedException>()));
    expect(() => ctrl.getIdleStock(30), throwsA(isA<PermissionDeniedException>()));
    await expectLater(ctrl.deleteItem(id), throwsA(isA<PermissionDeniedException>()));
    await expectLater(ctrl.saveGodown(name: 'X'), throwsA(isA<PermissionDeniedException>()));
  });

  test('items and stock are in the file when it is opened again', () async {
    final ctrl = await openTestApp();
    final ref = ctrl.activeVaultRef!;
    await ctrl.saveItem(
      Item(name: 'Tea', otherUnits: [ItemUnit(unit: 'BOX', holds: n(12))]),
      image: base64Encode([1, 2, 3]),
      opening: (date: DateTime(2026, 4, 1), lines: [StockLine(itemId: '', quantity: n(5))]),
    );
    await ctrl.lockVault();
    await ctrl.unlockVault(ref, kTestPassword);
    final tea = ctrl.items.single;
    expect((tea.onHand, tea.item.hasImage, tea.item.units.last), (n(5), true, 'BOX'));
    expect(ctrl.getItemImage(tea.item.id), base64Encode([1, 2, 3]));
  });

  group('an item list', () {
    test('from another app is understood, wrong lines are named', () async {
      final ctrl = await openTestApp();
      final old = await ctrl.saveItem(Item(name: 'Tea', sku: 'T1', salePrice: rs(90), mrp: rs(120)));
      final rows = Csv.read(Uint8List.fromList(utf8.encode('''
Item Name;Item Code;Sale Price;Purchase Price;Tax Rate;Opening Stock;Unit;HSN Code
"Rice; long grain";R1;"1,250.50";Rs. 1100;5%;12 BAG;Bags;1006
Tea 250g;t1;₹ 100;;18;;;
;X;1;1;;;;
Sugar;S1;abc;;;;;
rice; long
Old thing;O1;10;8;12;3;pcs;
''')));
      final columns = ItemImport.guess(rows.first);
      expect(columns, {
        ItemColumn.name: 0, ItemColumn.sku: 1, ItemColumn.salePrice: 2, ItemColumn.purchasePrice: 3,
        ItemColumn.gst: 4, ItemColumn.stock: 5, ItemColumn.unit: 6, ItemColumn.hsn: 7, //
      });
      final rates = {for (final r in ctrl.gstRatesFor(DateTime.now())) r.bps};
      final plan = ItemImport.plan(
        rows.skip(1).toList(),
        columns,
        [for (final i in ctrl.items) i.item],
        isGstRate: (r) => rates.contains(r.bps),
      );
      expect([for (final r in plan) r.problem], [
        '', '', 'No name', 'Sale price "abc" is not an amount', '', '', //
      ]);
      expect(plan.last.warning, '12% is not a GST rate today');
      final done = await ctrl.importItems(plan, stockDate: DateTime(2026, 4, 1));
      expect((done.added, done.changed), (3, 1));
      final rice = ctrl.items.firstWhere((s) => s.item.sku == 'R1');
      expect((rice.item.name, rice.item.unit, rice.item.salePrice, rice.onHand),
          ('Rice; long grain', 'BAG', rs(1250.5), n(12)));
      final tea = ctrl.getItem(old)!;
      expect((tea.name, tea.salePrice, tea.mrp), ('Tea 250g', rs(100), rs(120)));
      expect(ctrl.getStockValue().firstWhere((r) => r.item.sku == 'R1').value, rs(13200));

      // The same list again changes prices, not the stock.
      await ctrl.importItems(
        ItemImport.plan(rows.skip(1).toList(), columns, [for (final i in ctrl.items) i.item], isGstRate: (_) => true),
        stockDate: DateTime(2026, 4, 1),
      );
      expect(ctrl.items.firstWhere((s) => s.item.sku == 'R1').onHand, n(12));
      expect(ctrl.items, hasLength(4));
    });

    test('all of it or none of it is saved', () async {
      final ctrl = await openTestApp();
      await expectLater(
        ctrl.importItems([
          const ItemImportRow(2, item: Item(name: 'A', barcode: '1')),
          const ItemImportRow(3, item: Item(name: 'B', barcode: '1')),
        ], stockDate: DateTime(2026, 4, 1)),
        throwsA(isA<FinancialIntegrityException>()),
      );
      expect(ctrl.items, isEmpty);
    });
  });

  group('reports as files', () {
    final table = ReportTable(
      title: 'Stock value',
      columns: const [
        ReportColumn('Item'),
        ReportColumn('Left', kind: ColumnKind.quantity),
        ReportColumn('Value', kind: ColumnKind.money),
        ReportColumn('Last sold', kind: ColumnKind.date),
      ],
      rows: [
        ['=HYPERLINK("http://x")', n(2.5), rs(-1234.5), DateTime(2026, 11, 3)],
        ['Tea, green', n(1), rs(10), null],
      ],
      totals: ['Total', null, rs(-1224.5), null],
    );

    test('CSV keeps numbers plain and cannot start a formula', () {
      final back = Csv.read(ReportExport.csv(table));
      expect(back[1], ["'=HYPERLINK(\"http://x\")", '2.5', '-1234.50', '2026-11-03']);
      expect(back[2].first, 'Tea, green');
      expect(back.last, ['Total', '', '-1224.50', '']);
    });

    test('Excel and PDF', () async {
      final sheet = Xlsx.read(ReportExport.excel(table)).values.single;
      expect(sheet[1].skip(1).take(2), ['2.5', '-1234.5']);
      final ctrl = await openTestApp();
      final pdf = await ReportExport.pdf(table, ctrl.profile);
      expect(utf8.decode(pdf.take(5).toList()), '%PDF-');
    });
  });

  test('own barcodes are valid, different, and printed on labels', () async {
    expect(LabelPdf.ownBarcode(1), '2000000000015');
    expect(LabelPdf.isEan13('4006381333931'), isTrue);
    expect(LabelPdf.isEan13('4006381333932'), isFalse);
    final ctrl = await openTestApp();
    final a = await ctrl.saveItem(const Item(name: 'A', barcode: '2000000000015'));
    final b = await ctrl.saveItem(const Item(name: 'B'));
    final c = await ctrl.saveItem(const Item(name: 'C'));
    await ctrl.makeBarcodes([a, b, c]);
    final codes = [for (final s in ctrl.items) s.item.barcode];
    expect(codes.toSet(), hasLength(3));
    expect(codes.every(LabelPdf.isEan13), isTrue);
    for (final paper in LabelPaper.values) {
      final pdf = await ctrl.labelPdf([for (final s in ctrl.items) (item: s.item, copies: 30)], paper: paper, skip: 3);
      expect(utf8.decode(pdf.take(5).toList()), '%PDF-');
    }
  });
}
