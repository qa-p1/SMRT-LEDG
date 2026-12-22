import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:smrt_ledger/core/constants/accounting_constants.dart';
import 'package:smrt_ledger/core/crypto/smrt_vault_codec.dart';
import 'package:smrt_ledger/core/device/printer.dart';
import 'package:smrt_ledger/core/models/invoice.dart';
import 'package:smrt_ledger/core/models/item.dart';
import 'package:smrt_ledger/core/models/money.dart';
import 'package:smrt_ledger/core/models/stock.dart';
import 'package:smrt_ledger/core/state/ledger_controller.dart';
import 'package:smrt_ledger/core/utils/date_helpers.dart';
import 'package:smrt_ledger/main.dart';
import 'package:smrt_ledger/ui/screens/item_import_screen.dart';
import 'package:smrt_ledger/ui/screens/stock_reports_view.dart';
import 'package:smrt_ledger/ui/widgets/party_picker.dart';

import 'support/app_harness.dart';

/// Stock and the counter used the way a person uses them: every step is a tap or typing on the real app.
void main() {
  setUp(useTempDocuments);

  late LedgerController ctrl;
  late String asha, soap;
  Money rs(num r) => Money.paise((r * 100).round());
  QtyMilli n(num q) => QtyMilli((q * 1000).round());
  QtyMilli stock(String id) => ctrl.stockOf(id)!.onHand;
  Item named(String name) => ctrl.items.firstWhere((s) => s.item.name == name).item;
  List<Invoice> sales() => ctrl.findBills(types: {VoucherType.saleInvoice}).where((b) => !b.isDraft).toList();

  Future<void> openApp(WidgetTester tester, {Size size = const Size(390, 844), bool gst = false, bool withSoap = true}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final pictures = Printer.pictures;
    addTearDown(() => Printer.pictures = pictures);
    Printer.pictures = (_) async => [img.encodePng(img.Image(width: 60, height: 85))];
    ctrl = LedgerController();
    addTearDown(() => ctrl.lockVault(silent: true));
    await tester.pumpWidget(SmrtLedgerApp(controller: ctrl));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await ctrl.createNewVault(
        businessName: 'Rao Traders',
        password: kTestPassword,
        stateCode: '27',
        gstEnabled: gst,
        openingCash: rs(5000),
        kdfParams: Argon2Params.testFast,
      );
      asha = await ctrl.saveParty(name: 'Asha', stateCode: '27', creditDays: 10);
      if (withSoap) {
        soap = await ctrl.saveItem(
          Item(name: 'Soap', barcode: '4006381333931', salePrice: rs(40), purchasePrice: rs(25), reorderLevel: n(5), otherUnits: [
            ItemUnit(unit: 'BOX', holds: n(10), salePrice: rs(380)),
          ]),
          opening: (date: DateTime.now(), lines: [StockLine(itemId: '', quantity: n(20), unitCost: rs(25))]),
        );
      }
    });
    await tester.pumpAndSettle();
  }

  Finder field(String label) => find.widgetWithText(TextField, label).last;

  Future<void> tap(WidgetTester tester, Finder what) async {
    await tester.ensureVisible(what);
    await tester.pumpAndSettle();
    await tester.tap(what);
    await tester.pumpAndSettle();
  }

  Future<void> tapText(WidgetTester tester, String text) => tap(tester, find.text(text).last);

  Future<void> waitFor(WidgetTester tester, bool Function() done) async {
    var quiet = 0;
    await pumpUntil(tester, () {
      quiet = done() && ctrl.saveStatus == VaultSaveStatus.saved ? quiet + 1 : 0;
      return quiet > 10;
    });
    await tester.pumpAndSettle();
  }

  Future<void> tapAndWait(WidgetTester tester, Finder what, bool Function() done) async {
    await tester.ensureVisible(what);
    await tester.pumpAndSettle();
    await tester.tap(what);
    await waitFor(tester, done);
  }

  Future<void> type(WidgetTester tester, String label, String text) async {
    await tester.ensureVisible(field(label));
    await tester.pumpAndSettle();
    await tester.enterText(field(label), text);
    await tester.pumpAndSettle();
  }

  /// From the "More" list on a phone, or the list at the side.
  Future<void> open(WidgetTester tester, String section) async {
    if (tester.view.physicalSize.width < 720) await tapText(tester, 'More');
    await tapText(tester, section);
  }

  Future<void> tool(WidgetTester tester, String name) async {
    await tap(tester, find.byTooltip('Stock tools'));
    await tapText(tester, name);
  }

  Finder saveButton([String text = 'Save']) => find.widgetWithText(FilledButton, text).last;

  testWidgets('a new item, sold on a bill', (tester) async {
    await openApp(tester, withSoap: false);
    await open(tester, 'Items and stock');
    await tap(tester, find.widgetWithText(FloatingActionButton, 'Item'));
    await type(tester, 'Name *', 'Rice');
    await type(tester, 'Sale price', '60');
    await type(tester, 'Purchase price', '45');
    await type(tester, 'In stock now', '10');
    await tapAndWait(tester, saveButton(), () => ctrl.items.length == 1);
    final rice = named('Rice');
    expect((rice.salePrice, stock(rice.id)), (rs(60), n(10)));
    expect(find.text('Rice'), findsOneWidget);

    await tapText(tester, 'Bills');
    await tap(tester, find.widgetWithText(FloatingActionButton, 'Bill'));
    await tapText(tester, 'Sale bill');
    await tap(tester, find.byType(PartyPickerField));
    await tapText(tester, 'Asha');
    await tapText(tester, 'Item');
    await type(tester, 'Item or service *', 'ri');
    await tapText(tester, 'Rice');
    expect(tester.widget<TextField>(field('Rate *')).controller!.text, '60');
    expect(find.text('10 PCS there'), findsOneWidget);
    await type(tester, 'Quantity', '12');
    expect(find.text('Only 10 PCS there'), findsOneWidget);
    await type(tester, 'Quantity', '4');
    await tapText(tester, 'Done');
    await tapAndWait(tester, saveButton(), () => sales().length == 1);
    expect(stock(rice.id), n(6));
    expect(sales().single.grandTotal, rs(240));
  });

  testWidgets('batches come in on a purchase and go out on a sale', (tester) async {
    await openApp(tester, withSoap: false);
    late String milk;
    await tester.runAsync(() async {
      milk = await ctrl.saveItem(Item(name: 'Milk powder', tracksBatches: true, salePrice: rs(100), purchasePrice: rs(80)));
      await ctrl.saveParty(name: 'Dairy', partyType: PartyType.supplier, stateCode: '27');
    });
    await tester.pumpAndSettle();
    Future<void> bill(String kind, String party) async {
      await tapText(tester, 'Bills');
      await tap(tester, find.widgetWithText(FloatingActionButton, 'Bill'));
      await tapText(tester, kind);
      await tap(tester, find.byType(PartyPickerField));
      await tapText(tester, party);
      await tapText(tester, 'Item');
      await type(tester, 'Item or service *', 'milk');
      await tapText(tester, 'Milk powder');
    }

    await bill('Purchase bill', 'Dairy');
    await type(tester, 'Number on their bill *', 'D-77');
    await type(tester, 'Quantity', '5');
    await tapText(tester, 'Done');
    expect(find.text('Enter the batch.'), findsWidgets);
    await type(tester, 'Batch number *', 'M1');
    await tapText(tester, 'Done');
    await tapAndWait(tester, saveButton(), () => ctrl.getBatches(milk).isNotEmpty);
    expect(ctrl.getBatches(milk).single.onHand, n(5));

    await bill('Sale bill', 'Asha');
    await tapText(tester, 'Done');
    expect(find.textContaining('batch M1'), findsOneWidget);
    await tapAndWait(tester, saveButton(), () => sales().isNotEmpty);
    expect(ctrl.getBatches(milk).single.onHand, n(4));
  });

  testWidgets('taking away, counting and cancelling', (tester) async {
    await openApp(tester);
    await open(tester, 'Items and stock');
    await tapText(tester, 'Soap');
    await tapText(tester, 'Add or take away');
    await tapText(tester, 'Damaged');
    await tapText(tester, 'Save');
    expect(find.text('Enter how many PCS of Soap.'), findsOneWidget);
    await type(tester, 'How many', '3');
    await tapAndWait(tester, saveButton(), () => stock(soap) == n(17));
    expect(find.text('17 PCS'), findsWidgets);

    await tap(tester, find.byTooltip('More').last);
    await tapText(tester, 'Count it');
    await type(tester, 'Counted', '15');
    expect(find.text('2 PCS missing'), findsOneWidget);
    await tapAndWait(tester, saveButton(), () => stock(soap) == n(15));
    await tap(tester, find.byTooltip('Close').last);

    await tool(tester, 'Stock papers');
    expect(find.text('Soap: counted 15 PCS, expected 17'), findsOneWidget);
    final count = ctrl.getStockPapers().firstWhere((p) => p.kind == StockPaperKind.count);
    await tap(tester, find.byTooltip('Cancel ${count.docNo}'));
    await tapAndWait(tester, saveButton('Cancel it'), () => stock(soap) == n(17));
  });

  testWidgets('making goods from parts, and moving them to a second godown', (tester) async {
    await openApp(tester);
    late String set;
    await tester.runAsync(() async {
      set = await ctrl.saveItem(
        Item(name: 'Gift set', salePrice: rs(150), recipeExtraCost: rs(5)),
        recipe: [(itemId: soap, quantity: n(3))],
      );
    });
    await tester.pumpAndSettle();
    await open(tester, 'Items and stock');
    await tapText(tester, 'Gift set');
    await tapText(tester, 'Make some');
    await tester.enterText(field('How many').hitTestable().first, '0');
    await tester.enterText(find.widgetWithText(TextField, 'How many').first, '4');
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(find.widgetWithText(TextField, 'How many').last).controller!.text, '12');
    await tapAndWait(tester, saveButton(), () => stock(set) == n(4));
    expect(stock(soap), n(8));
    expect(ctrl.getStockValue().firstWhere((r) => r.item.id == set).value, rs(4 * 80));
    await tap(tester, find.byTooltip('Close').last);

    await tool(tester, 'Godowns and shops');
    await tapText(tester, 'Add a place');
    await type(tester, 'Name *', 'Back room');
    await tapAndWait(tester, saveButton(), () => ctrl.godowns.length == 2);
    await tap(tester, find.byTooltip('Close').last);

    await tool(tester, 'Move to another godown');
    await tapText(tester, 'Add an item');
    await tapText(tester, 'Soap');
    await type(tester, 'How many', '6');
    await tapAndWait(tester, saveButton(), () => ctrl.getStockByGodown(soap).length == 2);
    expect(ctrl.getStockByGodown(soap).values.toSet(), {n(2), n(6)});
    expect(stock(soap), n(8));
  });

  testWidgets('a list from a file becomes items', (tester) async {
    final pick = ItemImportScreen.pick;
    addTearDown(() => ItemImportScreen.pick = pick);
    ItemImportScreen.pick = () async => Uint8List.fromList(utf8.encode(
          'Item name,Selling price,Stock\nSoap,45,99\nTea,120,8\nCoffee,abc,1\n',
        ));
    await openApp(tester);
    await open(tester, 'Items and stock');
    await tool(tester, 'Import a list');
    await tapText(tester, 'Choose a file');
    expect(find.textContaining('Line 4'), findsOneWidget);
    await tapAndWait(tester, saveButton('Add 1, change 1'), () => ctrl.items.length == 2);
    expect(named('Soap').salePrice, rs(45));
    expect(stock(soap), n(20), reason: 'stock that moved already is not overwritten');
    expect(stock(named('Tea').id), n(8));
  });

  testWidgets('a customer with a price list pays its prices', (tester) async {
    await openApp(tester);
    await open(tester, 'Items and stock');
    await tool(tester, 'Price lists');
    await tapText(tester, 'Add');
    await type(tester, 'Name *', 'Wholesale');
    await type(tester, 'All prices', '10');
    await tapAndWait(tester, saveButton(), () => ctrl.priceLists.length == 1);
    await tester.runAsync(() => ctrl.setPriceListOf(asha, ctrl.priceLists.single.id));
    await tester.pumpAndSettle();
    await tap(tester, find.byTooltip('Close').last);

    await open(tester, 'Counter');
    await tapText(tester, 'Soap');
    expect(find.text('₹40.00'), findsWidgets);
    await tapText(tester, '1 item · see the bill');
    await tapText(tester, 'Cash customer');
    await tapText(tester, 'Asha');
    expect(find.textContaining('× ₹36.00'), findsOneWidget);
  });

  testWidgets('a counter sale by touch: cash with change, then on the khata', (tester) async {
    await openApp(tester);
    await open(tester, 'Counter');
    await tapText(tester, 'Soap');
    await tapText(tester, 'Soap');
    expect(find.text('1 item · see the bill'), findsOneWidget);
    await tapText(tester, 'Take payment');
    await type(tester, 'Cash given', '50');
    expect(find.text('Still missing'), findsOneWidget);
    await tapText(tester, '₹100.00');
    expect(find.text('₹20.00'), findsOneWidget);
    await tapAndWait(tester, saveButton('Save the sale'), () => sales().length == 1 && find.text('Next customer').evaluate().isNotEmpty);
    expect(find.text('Give back'), findsOneWidget);
    expect((sales().single.grandTotal, sales().single.balanceDue), (rs(80), Money.zero));
    expect(stock(soap), n(18));
    await tapText(tester, 'Next customer');

    await tapText(tester, 'Soap');
    await tapText(tester, 'Take payment');
    await tapText(tester, 'Later');
    expect(tester.widget<FilledButton>(saveButton('Save the sale')).onPressed, isNull, reason: 'nobody to owe it');
    await tap(tester, find.byTooltip('Close').last);
    await tapText(tester, '1 item · see the bill');
    await tapText(tester, 'Cash customer');
    await tapText(tester, 'Asha');
    await tapText(tester, 'Take payment');
    await tapText(tester, 'Split');
    await type(tester, 'UPI', '15');
    expect(find.text('Goes on the khata'), findsOneWidget);
    await tapAndWait(tester, saveButton('Save the sale'), () => sales().length == 2 && find.text('Next customer').evaluate().isNotEmpty);
    expect(ctrl.getPartySummary(asha)!.netBalance, rs(25));
  });

  testWidgets('a counter sale with only the keyboard', (tester) async {
    await openApp(tester, size: const Size(1280, 800));
    await open(tester, 'Counter');
    Future<void> press(LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
    }

    Future<void> enter(String text) async {
      final search = find.widgetWithText(TextField, 'Name, code or barcode. 3*soap adds three.');
      expect(tester.widget<TextField>(search).focusNode!.hasFocus, isTrue);
      await tester.enterText(search, text);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
    }

    await enter('3*so');
    await enter('4006381333931');
    expect(find.textContaining('4 PCS × ₹40.00'), findsOneWidget);
    await press(LogicalKeyboardKey.minus);
    expect(find.textContaining('3 PCS × ₹40.00'), findsOneWidget);
    await enter('nothing like this');
    expect(find.text('Nothing matches "nothing like this".'), findsOneWidget);
    await enter('');

    await press(LogicalKeyboardKey.f8);
    await waitFor(tester, () => ctrl.heldBills.length == 1);
    expect(sales(), isEmpty);
    expect(stock(soap), n(20), reason: 'a bill put aside takes nothing out');
    await press(LogicalKeyboardKey.f8);
    await tapAndWait(tester, find.widgetWithText(ListTile, 'Cash customer').last, () => true);
    expect(find.textContaining('3 PCS × ₹40.00'), findsOneWidget);

    await press(LogicalKeyboardKey.f9);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await waitFor(tester, () => sales().length == 1);
    expect(ctrl.heldBills, isEmpty);
    expect(sales().single.grandTotal, rs(120));
    await press(LogicalKeyboardKey.enter);
    expect(find.text('Next customer'), findsNothing);
    expect(find.textContaining('Nothing on the bill yet.'), findsOneWidget);
  });

  testWidgets('a bill that is not finished survives locking', (tester) async {
    await openApp(tester);
    await open(tester, 'Counter');
    await tapText(tester, 'Soap');
    await tester.runAsync(() async {
      final file = ctrl.activeVaultRef!;
      await ctrl.lockVault();
      await ctrl.unlockVault(file, kTestPassword);
    });
    await tester.pumpAndSettle();
    expect(ctrl.heldBills.single.grandTotal, rs(40));
  });

  testWidgets('a piece with a serial number', (tester) async {
    await openApp(tester);
    late String phone;
    await tester.runAsync(() async {
      phone = await ctrl.saveItem(
        Item(name: 'Phone', tracksSerials: true, salePrice: rs(9000)),
        opening: (date: DateTime.now(), lines: [StockLine(itemId: '', quantity: n(2), serials: const ['A1', 'B2'])]),
      );
    });
    await tester.pumpAndSettle();
    await open(tester, 'Counter');
    await tapText(tester, 'Phone');
    await tapText(tester, 'Done');
    expect(find.text('Enter a serial number for each piece.'), findsWidgets);
    await tap(tester, find.byTooltip('Numbers that are here'));
    await tapText(tester, 'B2');
    await tapText(tester, 'Done');
    await tapText(tester, 'Take payment');
    await tapAndWait(tester, saveButton('Save the sale'), () => sales().length == 1 && find.text('Next customer').evaluate().isNotEmpty);
    expect(ctrl.getSerialsInStock(phone), ['A1']);
    expect(sales().single.id, isNotEmpty);
    expect(ctrl.getInvoiceById(sales().single.id)!.items.single.serials, ['B2']);
  });

  testWidgets('opening and closing the day', (tester) async {
    await openApp(tester);
    await open(tester, 'Counter');
    await tap(tester, find.byTooltip('Open the day'));
    await type(tester, '₹500', '2');
    await tapAndWait(tester, saveButton('Open the day'), () => ctrl.openCounterDay != null);
    await tapText(tester, 'Soap');
    await tapText(tester, 'Take payment');
    await tapAndWait(tester, saveButton('Save the sale'), () => sales().length == 1 && find.text('Next customer').evaluate().isNotEmpty);
    await tapText(tester, 'Next customer');
    await tap(tester, find.byTooltip('Close the day'));
    expect(find.text('₹1,040.00'), findsOneWidget);
    await type(tester, '₹500', '2');
    await type(tester, '₹10', '3');
    expect(find.text('Missing'), findsOneWidget);
    await tapAndWait(tester, saveButton('Close the day'), () => ctrl.openCounterDay == null);
    final day = ctrl.getCounterDays().single;
    expect((day.difference, day.billCount), (-rs(10), 1));
    final short = ctrl.recentEntries.first;
    expect((short.category, short.amount), ('Cash short', rs(10)));
  });

  testWidgets('prices with GST inside, as most shops write them', (tester) async {
    await openApp(tester, gst: true);
    await tester.runAsync(() async {
      await ctrl.saveBillSettings(ctrl.billSettings.copyWith(pricesIncludeTax: true));
      await ctrl.saveItem(named('Soap').copyWith(gstRate: const RateBps(500), hsn: '3401'));
    });
    await tester.pumpAndSettle();
    await open(tester, 'Counter');
    await tapText(tester, 'Soap');
    await tapText(tester, 'Take payment');
    await tapAndWait(tester, saveButton('Save the sale'), () => sales().length == 1 && find.text('Next customer').evaluate().isNotEmpty);
    final bill = ctrl.getInvoiceById(sales().single.id)!;
    expect(bill.grandTotal, rs(40));
    expect(bill.items.single.taxableValue + bill.items.single.totalTax, rs(40));
    expect(bill.items.single.totalTax, rs(1.90));
  });

  testWidgets('stock reports show what happened and can be exported', (tester) async {
    await openApp(tester);
    await open(tester, 'Counter');
    await tapText(tester, 'Soap');
    await tapText(tester, 'Take payment');
    await tapAndWait(tester, saveButton('Save the sale'), () => sales().length == 1 && find.text('Next customer').evaluate().isNotEmpty);
    await tapText(tester, 'Next customer');
    await open(tester, 'Reports');
    await tapText(tester, 'Profit by item');
    expect(find.text('₹15.00'), findsWidgets);
    expect(find.text('37.5%'), findsWidgets);
    await tap(tester, find.byIcon(LucideIcons.download).last);
    expect(find.text('Save or send as Excel'), findsOneWidget);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    await tap(tester, find.byTooltip('Close').last);
    await tapText(tester, 'What it is worth');
    expect(find.text('₹475.00'), findsWidgets);
    final ledger = stockLedger(ctrl, named('Soap'));
    expect([for (final r in ledger.rows) r.last], [n(20), n(19)]);
    await tapText(tester, 'Soap');
    expect(find.textContaining('Sold'), findsWidgets);
    expect(find.textContaining(DateHelpers.shortDate.format(DateTime.now())), findsWidgets);
  });

  testWidgets('a staff member who may not see costs', (tester) async {
    await openApp(tester);
    await tester.runAsync(() => actAs(ctrl, ProfileRole.staff));
    await tester.pumpAndSettle();
    await open(tester, 'Items and stock');
    await tapText(tester, 'Soap');
    expect(ctrl.canSeeCosts, isFalse);
    expect(find.text('Purchase price'), findsNothing);
    expect(find.text('Sale price'), findsOneWidget);
  });
}
