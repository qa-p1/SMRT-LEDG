import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:smrt_ledger/core/constants/accounting_constants.dart';
import 'package:smrt_ledger/core/crypto/smrt_vault_codec.dart';
import 'package:smrt_ledger/core/database/ledger_database.dart';
import 'package:smrt_ledger/core/device/bill_reader.dart';
import 'package:smrt_ledger/core/device/photos.dart';
import 'package:smrt_ledger/core/models/bill_draft.dart';
import 'package:smrt_ledger/core/models/books.dart';
import 'package:smrt_ledger/core/models/ledger_entry.dart';
import 'package:smrt_ledger/core/models/money.dart';
import 'package:smrt_ledger/core/services/bill_text.dart';
import 'package:smrt_ledger/core/state/ledger_controller.dart';
import 'package:smrt_ledger/core/utils/date_helpers.dart';
import 'package:smrt_ledger/main.dart';
import 'package:smrt_ledger/ui/screens/bank_screen.dart';
import 'package:smrt_ledger/ui/widgets/party_picker.dart';

import 'support/app_harness.dart';

/// The accounts and the reports used the way a person uses them.
void main() {
  setUp(useTempDocuments);

  late LedgerController ctrl;
  late String asha;
  Money rs(num r) => Money.paise((r * 100).round());
  Money balance(String code) => ctrl.chartOfAccounts.firstWhere((a) => a.code == code).currentBalance;
  List<LedgerEntry> entries(VoucherType t) => ctrl.queryEntries().where((e) => e.voucherType == t).toList();

  Future<void> openApp(WidgetTester tester, {Size size = const Size(390, 844), bool gst = false}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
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
        openingCash: rs(50000),
        kdfParams: Argon2Params.testFast,
      );
      asha = await ctrl.saveParty(name: 'Asha', stateCode: '27', creditDays: 10, areaRoute: 'Station Road');
    });
    await tester.pumpAndSettle();
  }

  Finder field(String label) => find.widgetWithText(TextField, label).last;
  Finder saveButton([String text = 'Save']) => find.widgetWithText(FilledButton, text).last;

  Future<void> tap(WidgetTester tester, Finder what) async {
    await tester.ensureVisible(what);
    await tester.pumpAndSettle();
    await tester.tap(what);
    await tester.pumpAndSettle();
  }

  Future<void> tapText(WidgetTester tester, String text) => tap(tester, find.text(text).last);

  Future<void> tapAndWait(WidgetTester tester, Finder what, bool Function() done) async {
    await tester.ensureVisible(what);
    await tester.pumpAndSettle();
    await tester.tap(what);
    var quiet = 0;
    await pumpUntil(tester, () {
      quiet = done() && ctrl.saveStatus == VaultSaveStatus.saved ? quiet + 1 : 0;
      return quiet > 10;
    });
    await tester.pumpAndSettle();
  }

  Future<void> type(WidgetTester tester, String label, String text) async {
    await tester.ensureVisible(field(label));
    await tester.pumpAndSettle();
    await tester.enterText(field(label), text);
    await tester.pumpAndSettle();
  }

  Future<void> choose(WidgetTester tester, String label, String option, {int at = 0}) async {
    final all = find.byWidgetPredicate((w) => w is InputDecorator && w.decoration.labelText == label);
    await tap(tester, all.at(at));
    // Long lists build only what can be seen.
    final menu = find.byType(Scrollable).last;
    final item = find.descendant(of: menu, matching: find.text(option));
    if (item.evaluate().isEmpty) {
      await tester.scrollUntilVisible(item, 200, scrollable: menu);
      await tester.pumpAndSettle();
    }
    await tap(tester, item);
  }

  /// From the "More" list on a phone.
  Future<void> open(WidgetTester tester, String section) async {
    await tapText(tester, 'More');
    await tapText(tester, section);
  }

  Future<void> close(WidgetTester tester) => tap(tester, find.byTooltip('Close').last);

  testWidgets('an asset is bought, written off and sold', (tester) async {
    await openApp(tester);
    await open(tester, 'Accounts');
    await tapText(tester, 'Assets');
    await tapText(tester, 'Add an asset');
    await type(tester, 'Name *', 'Billing computer');
    await tapText(tester, 'Computers');
    await type(tester, 'Cost *', '40000');
    await tapAndWait(tester, saveButton(), () => ctrl.assets.length == 1);
    expect(find.text('Billing computer'), findsOneWidget);
    expect(ctrl.accounts.first.currentBalance, rs(10000));

    await tapText(tester, 'Billing computer');
    await tapText(tester, 'Sold or thrown away');
    await type(tester, 'You got', '35000');
    await tapAndWait(tester, saveButton(), () => ctrl.assets.single.isSold);
    expect(ctrl.accounts.first.currentBalance, rs(45000));
    expect(ctrl.assets.single.bookValue, Money.zero);
    expect(find.text('Undo the sale'), findsOneWidget);
    await tapAndWait(tester, find.text('Undo the sale'), () => !ctrl.assets.single.isSold);
    expect(ctrl.accounts.first.currentBalance, rs(10000));

    // Removed, and brought back with its entries.
    await tap(tester, find.byTooltip('Remove').last);
    await tapAndWait(tester, saveButton('Remove'), () => ctrl.assets.isEmpty);
    expect(ctrl.accounts.first.currentBalance, rs(50000));
    await tapText(tester, 'Removed (1)');
    await tapAndWait(tester, find.text('Bring back'), () => ctrl.assets.length == 1);
    expect(ctrl.accounts.first.currentBalance, rs(10000));
  });

  testWidgets('a loan is taken and an instalment paid', (tester) async {
    await openApp(tester);
    await open(tester, 'Accounts');
    await tapText(tester, 'Loans');
    await tap(tester, find.byTooltip('Add a loan'));
    await type(tester, 'From whom *', 'HDFC van loan');
    await type(tester, 'Amount *', '120000');
    await type(tester, 'Interest per year', '12');
    await type(tester, 'Months *', '12');
    // 1,20,000 at 1% a month over 12 months.
    expect(tester.widget<TextField>(field('Instalment')).controller!.text, startsWith('1066'));
    await tapAndWait(tester, saveButton(), () => ctrl.loans.length == 1);
    expect(ctrl.accounts.first.currentBalance, rs(170000));

    await tapText(tester, 'HDFC van loan');
    await tapText(tester, 'Pay the instalment');
    expect(tester.widget<TextField>(field('Interest')).controller!.text, '1200.00');
    await tapAndWait(tester, find.descendant(of: find.byType(BottomSheet), matching: find.byType(FilledButton)).last,
        () => ctrl.loans.single.paidCount == 1);
    final l = ctrl.loans.single;
    expect(l.interestSoFar, rs(1200));
    expect(ctrl.accounts.first.currentBalance, rs(170000) - l.emi);
    expect(l.outstanding, rs(120000) - (l.emi - rs(1200)));
    expect(balance(SystemAccountCodes.interestPaid).abs(), rs(1200));
  });

  testWidgets('insurance paid for a year is spread over the months', (tester) async {
    await openApp(tester);
    await open(tester, 'Accounts');
    await tapText(tester, 'Month end');
    await tapText(tester, 'Add one');
    await type(tester, 'For what *', 'Shop insurance');
    await type(tester, 'Amount *', '12000');
    final now = DateTime.now();
    await choose(tester, 'First month', DateHelpers.monthYear.format(DateTime(now.year, now.month - 2)));
    await tapAndWait(tester, saveButton(), () => ctrl.spreadCosts.length == 1);
    expect(balance(SystemAccountCodes.prepaidExpenses), rs(12000));
    // The months that are over are to be posted, not the one that is running.
    final due = ctrl.monthEndWork.length;
    expect(due, greaterThanOrEqualTo(2));
    await tapAndWait(tester, find.text('Make $due entries'), () => ctrl.monthEndWork.isEmpty);
    expect(balance(SystemAccountCodes.prepaidExpenses), rs(12000 - 1000 * due));
    expect(find.text('To post now'), findsNothing);
  });

  testWidgets('a journal entry with its own lines, changed later', (tester) async {
    await openApp(tester);
    await open(tester, 'Accounts');
    await tapText(tester, 'Journal entries');
    await tapText(tester, 'New entry');
    await choose(tester, 'Account', '5101 Rent & Utilities');
    await tester.enterText(find.widgetWithText(TextField, 'Debit').first, '900');
    await tester.pumpAndSettle();
    expect(find.text('₹900.00 missing on the credit side'), findsOneWidget);
    expect(tester.widget<FilledButton>(saveButton()).onPressed, isNull);
    await choose(tester, 'Account', '1100 Sundry Debtors', at: 1);
    await tap(tester, find.byType(PartyPickerField));
    await tapText(tester, 'Asha');
    await type(tester, 'Credit', '900');
    await type(tester, 'What it is about', 'Rent set off');
    await tapAndWait(tester, saveButton(), () => entries(VoucherType.journal).length == 1);
    expect(ctrl.getPartySummary(asha)!.netBalance, rs(-900));

    await tap(tester, find.textContaining('Rent set off'));
    await tapText(tester, 'Edit');
    await tester.enterText(find.widgetWithText(TextField, 'Debit').first, '1000');
    await type(tester, 'Credit', '1000');
    await tapAndWait(tester, saveButton(), () => ctrl.getPartySummary(asha)!.netBalance == rs(-1000));
    expect(entries(VoucherType.journal), hasLength(1));
  });

  testWidgets('staff ask for an expense, and the owner says yes', (tester) async {
    await openApp(tester);
    await open(tester, 'Accounts');
    await tapText(tester, 'Approvals');
    expect(find.text('Staff can enter every expense themselves.'), findsOneWidget);
    await tapText(tester, 'Change');
    await tapText(tester, 'Staff ask before they enter an expense');
    await type(tester, 'Above', '500');
    await tapAndWait(tester, saveButton(), () => ctrl.askAbove == rs(500));
    await close(tester);
    await tester.runAsync(() => actAs(ctrl, ProfileRole.staff));
    await tester.pumpAndSettle();

    await tapText(tester, 'Overview');
    await tap(tester, find.widgetWithText(FloatingActionButton, 'Entry'));
    await tapText(tester, 'Cash out');
    await type(tester, '0.00', '800');
    await tapAndWait(tester, saveButton('Ask for a yes'), () => ctrl.pendingExpenses().length == 1);
    expect(entries(VoucherType.cashOut), isEmpty);
    // Below the limit it is entered as always.
    await tap(tester, find.widgetWithText(FloatingActionButton, 'Entry'));
    await tapText(tester, 'Cash out');
    await type(tester, '0.00', '100');
    await tapAndWait(tester, saveButton(), () => entries(VoucherType.cashOut).length == 1);
    await open(tester, 'Approvals');
    expect(find.text('₹800.00'), findsOneWidget);
    expect(find.text('Approve'), findsNothing);
    await close(tester);

    await tester.runAsync(() => actAsOwner(ctrl));
    await tester.pumpAndSettle();
    await tapText(tester, 'Overview');
    await tapText(tester, '1 expense waits for a yes');
    await tapAndWait(tester, saveButton('Approve'), () => entries(VoucherType.cashOut).length == 2);
    expect(find.text('Nothing is waiting'), findsOneWidget);
    expect(find.text('Booked'), findsOneWidget);
    expect(ctrl.accounts.first.currentBalance, rs(50000 - 900));
  });

  testWidgets('a bank statement is imported, matched and entered', (tester) async {
    await openApp(tester);
    final today = DateTime.now();
    String day(int ago) => DateHelpers.isoDate.format(today.subtract(Duration(days: ago)));
    late String bank;
    await tester.runAsync(() async {
      bank = await ctrl.savePaymentAccount(name: 'HDFC Bank', accountType: AccountType.bank);
      await ctrl.addLedgerEntry(
        voucherType: VoucherType.youGot, partyId: asha, amount: rs(2500), accountId: bank, paymentMode: PaymentMode.upi,
        entryDate: today.subtract(const Duration(days: 2)), //
      );
    });
    await tester.pumpAndSettle();
    final old = BankScreen.pick;
    addTearDown(() => BankScreen.pick = old);
    BankScreen.pick = () async => Uint8List.fromList(utf8.encode('Statement of account\n'
        'Date,Narration,Chq/Ref No,Withdrawal,Deposit,Balance\n'
        '${day(2)},UPI-ASHA-asha@okaxis,433210,,"2,500.00","2,500.00"\n'
        '${day(1)},SMS CHARGES DEC,,17.70,,"2,482.30"\n'
        '${day(0)},UPI-ASHA-asha@okaxis,433911,,"1,000.00","3,482.30"\n'));
    await open(tester, 'Accounts');
    await tapText(tester, 'Bank statements');
    await choose(tester, 'Account', 'HDFC Bank');
    await tapText(tester, 'Import a statement');
    expect(find.text('Check the statement'), findsOneWidget);
    await tapAndWait(tester, saveButton('Import 3 lines'), () => ctrl.bankLines(bank).any((l) => l.isMatched));
    expect(ctrl.bankLines(bank).where((l) => l.isMatched), hasLength(1));

    await tapText(tester, 'SMS CHARGES DEC');
    await tapText(tester, 'Suggest this again for lines like it');
    await tapAndWait(tester, saveButton('Enter ₹17.70'), () => ctrl.bankLines(bank).where((l) => l.isMatched).length == 2);
    expect(balance(SystemAccountCodes.bankCharges), rs(17.70));
    expect(ctrl.bankRules.single.category, 'Bank Charges');

    await tapText(tester, 'UPI-ASHA-asha@okaxis');
    await tapText(tester, 'From a party');
    await tap(tester, find.byType(PartyPickerField));
    await tapText(tester, 'Asha');
    await tapAndWait(tester, saveButton('Enter ₹1,000.00'), () => ctrl.bankLines(bank).every((l) => l.isMatched));
    expect(ctrl.getPartySummary(asha)!.netBalance, rs(-3500));
    expect(find.text('All done'), findsOneWidget);
    expect(ctrl.bankPosition(bank, today)!.difference, Money.zero);

    // The same file again adds nothing.
    await tapText(tester, 'Import a statement');
    await tapText(tester, 'Import 3 lines');
    await pumpUntil(tester, () => find.textContaining('were here already').evaluate().isNotEmpty);
    expect(ctrl.bankLines(bank), hasLength(3));
  });

  testWidgets('an own report is built, saved, and opened from the list', (tester) async {
    await openApp(tester);
    await tester.runAsync(() async {
      final ravi = await ctrl.saveParty(name: 'Ravi Stores', areaRoute: 'Market Yard');
      for (final (p, amount) in [(asha, 300), (ravi, 700), (asha, 200)]) {
        await ctrl.saveBill(BillDraft(
          type: VoucherType.saleInvoice, partyId: p, date: DateTime.now(),
          lines: [BillLine(name: 'Rice', rate: rs(amount))], //
        ));
      }
    });
    await tester.pumpAndSettle();
    await open(tester, 'Reports');
    await tapText(tester, 'New report');
    await type(tester, 'Name', 'Sales by road');
    await choose(tester, 'Group by', 'Area or route');
    await tapAndWait(tester, saveButton(), () => ctrl.savedReports.length == 1);
    expect(find.text('Station Road'), findsOneWidget);
    expect(find.text('₹500.00'), findsWidgets);
    expect(find.text('₹700.00'), findsWidgets);
    // A line opens what is behind it.
    await tapText(tester, 'Station Road');
    expect(find.text('Sales by road: Station Road'), findsOneWidget);
    expect(find.text('₹200.00'), findsWidgets);
    expect(find.text('₹700.00').hitTestable(), findsNothing);
    await tap(tester, find.textContaining('INV').last);
    expect(find.text('Rice'), findsOneWidget);
    await close(tester);
    await close(tester);
    await close(tester);
    expect(find.text('My reports'), findsOneWidget);
    await tapText(tester, 'Sales by road');
    await tap(tester, find.byTooltip('Change this report'));
    await tapText(tester, 'Delete');
    await tapAndWait(tester, saveButton('Delete'), () => ctrl.savedReports.isEmpty);
    expect(find.text('My reports'), findsNothing);
  });

  testWidgets('profit and loss next to the year before, and a statement that opens an entry', (tester) async {
    await openApp(tester);
    await tester.runAsync(() async {
      final now = DateTime.now();
      await ctrl.addLedgerEntry(voucherType: VoucherType.cashOut, amount: rs(640), category: 'Rent & Utilities', narration: 'December rent');
      await ctrl.addLedgerEntry(
        voucherType: VoucherType.cashOut, amount: rs(510), category: 'Rent & Utilities',
        entryDate: DateTime(now.year - 1, now.month, now.day), //
      );
    });
    await tester.pumpAndSettle();
    await open(tester, 'Reports');
    await tapText(tester, 'Profit and loss');
    expect(find.text('₹640.00'), findsWidgets);
    expect(find.text('₹510.00'), findsNothing);
    await choose(tester, 'Next to', 'The year before');
    expect(find.text('₹510.00'), findsWidgets);
    await tap(tester, find.byIcon(LucideIcons.download).last);
    expect(find.text('Save or send as Excel'), findsOneWidget);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    await close(tester);
    await tapText(tester, 'Cash book and bank book');
    await tapText(tester, 'Rent & Utilities · December rent');
    expect(find.text('December rent'), findsWidgets);
  });

  testWidgets('cost centre and tags on an entry', (tester) async {
    await openApp(tester);
    await open(tester, 'Accounts');
    await tapText(tester, 'Cost centres');
    await tapText(tester, 'Add one');
    await tester.enterText(find.byType(TextField).last, 'Site work');
    await tester.pumpAndSettle();
    await tapAndWait(tester, saveButton(), () => ctrl.costCentres.length == 1);
    await close(tester);
    await tapText(tester, 'Overview');
    await tap(tester, find.widgetWithText(FloatingActionButton, 'Entry'));
    await tapText(tester, 'Cash out');
    await type(tester, '0.00', '250');
    await tapText(tester, 'More options');
    await choose(tester, 'Cost centre', 'Site work');
    await type(tester, 'Tags', 'Diwali');
    await tapAndWait(tester, saveButton(), () => entries(VoucherType.cashOut).length == 1);
    final e = entries(VoucherType.cashOut).single;
    expect((e.costCentreId, e.tags), (ctrl.costCentres.single.id, 'Diwali'));
  });

  testWidgets('a photo of a bill fills in the expense', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final (pick, pieces) = (Photos.pick, BillReader.pieces);
    try {
      await openApp(tester);
      Photos.pick = (_) async => img.encodePng(img.Image(width: 60, height: 80));
      final day = DateTime.now().subtract(const Duration(days: 3));
      BillReader.pieces = (_) async => [
            for (final (i, (a, b)) in [
              ('Durga Stationery', ''), ('Bill No: 118', DateHelpers.isoDate.format(day)), ('Pens', '90.00'), ('Total', '₹340.00'),
            ].indexed) ...[
              TextPiece(a, left: 0.1, top: i * 0.1, right: 0.4, bottom: i * 0.1 + 0.05),
              TextPiece(b, left: 0.6, top: i * 0.1 + 0.01, right: 0.9, bottom: i * 0.1 + 0.06),
            ],
          ];
      await tapText(tester, 'Overview');
      await tap(tester, find.widgetWithText(FloatingActionButton, 'Entry'));
      await tapText(tester, 'Cash out');
      await tapText(tester, 'Photo');
      await tester.tap(find.text('Take a photo'));
      await pumpUntil(tester, () => find.text('On the photo').evaluate().isNotEmpty);
      await tester.pumpAndSettle();
      // Nothing is filled in until it is confirmed.
      expect(tester.widget<TextField>(field('0.00')).controller!.text, isEmpty);
      await tapText(tester, 'Use');
      await tapAndWait(tester, saveButton(), () => entries(VoucherType.cashOut).length == 1);
      final e = entries(VoucherType.cashOut).single;
      expect((e.amount, e.referenceNo, e.narration), (rs(340), '118', 'Durga Stationery'));
      expect(DateHelpers.isoDate.format(e.entryDate), DateHelpers.isoDate.format(day));
      expect(e.attachmentCount, 1);
    } finally {
      debugDefaultTargetPlatformOverride = null;
      Photos.pick = pick;
      BillReader.pieces = pieces;
    }
  });

  testWidgets('the cashbook shows every entry that moved money', (tester) async {
    await openApp(tester);
    await tester.runAsync(() async {
      final cash = ctrl.accounts.first.id;
      final bank = await ctrl.savePaymentAccount(name: 'HDFC Bank', accountType: AccountType.bank);
      final code = {for (final a in ctrl.chartOfAccounts) a.code: a.id};
      await ctrl.saveOwnLines(type: VoucherType.journal, date: DateTime.now(), narration: 'Two costs at once', lines: [
        EntryLine(accountId: code[SystemAccountCodes.rentAndUtilities]!, debit: rs(700)),
        EntryLine(accountId: code[SystemAccountCodes.bankCharges]!, debit: rs(50)),
        EntryLine(accountId: cash, credit: rs(750)),
      ]);
      await ctrl.addLedgerEntry(voucherType: VoucherType.contra, amount: rs(4000), accountId: cash, toAccountId: bank);
      await ctrl.addLedgerEntry(voucherType: VoucherType.youGave, partyId: asha, amount: rs(999), paymentMode: PaymentMode.credit);
    });
    await tester.pumpAndSettle();
    await tapText(tester, 'Cashbook');
    expect(find.text('Cashbook Entries (2)'), findsOneWidget);
    expect(find.text('-₹750.00'), findsWidgets);
    await tester.drag(find.text('All Accounts'), const Offset(-500, 0));
    await tester.pumpAndSettle();
    await tapText(tester, 'HDFC Bank');
    expect(find.text('Cashbook Entries (1)'), findsOneWidget);
    expect(find.text('+₹4,000.00'), findsOneWidget);
  });

  test('goods bought and sold for cash without a bill are in the gross profit', () async {
    final c = await openTestApp(openingCash: rs(5000));
    await c.addLedgerEntry(voucherType: VoucherType.cashIn, amount: rs(900), category: 'Sales & Services');
    await c.addLedgerEntry(voucherType: VoucherType.cashOut, amount: rs(600), category: 'Goods & Inventory');
    await c.addLedgerEntry(voucherType: VoucherType.cashOut, amount: rs(100), category: 'Rent & Utilities');
    await c.addLedgerEntry(voucherType: VoucherType.cashIn, amount: rs(40), category: 'General');
    final p = c.getProfitTable([(from: DateTime(2000), to: DateTime.now())])!;
    Object? line(String name) => p.rows.firstWhere((r) => '${r.first}'.trim() == name).last;
    expect(line('Gross profit'), rs(300));
    expect((p.totals ?? p.rows.last).last, rs(240));
  });

  test('a repeating expense is no way around asking', () async {
    final c = await openTestApp(openingCash: rs(5000));
    await c.setAskAbove(rs(500));
    await actAs(c, ProfileRole.staff);
    Future<String> rule(num amount) => c.saveRecurringKhataRule(
          title: 'Tea', voucherType: VoucherType.cashOut, amount: rs(amount), nextRunDate: DateTime.now(), paymentMode: PaymentMode.cash, //
        );
    await expectLater(rule(501), throwsA(isA<PermissionDeniedException>()));
    await rule(500);
    expect(c.recurringRules, hasLength(1));
  });

  testWidgets('people without the right to balances see no accounts', (tester) async {
    await openApp(tester);
    await tester.runAsync(() => actAs(ctrl, ProfileRole.staff));
    await tester.pumpAndSettle();
    expect(ctrl.canUseBooks, isFalse);
    await tapText(tester, 'More');
    expect(find.text('Accounts'), findsNothing);
    await tapText(tester, 'Reports');
    expect(find.text('Profit and loss'), findsNothing);
    expect(find.text('Balance sheet'), findsNothing);
    expect(ctrl.assets, isEmpty);
    expect(ctrl.loans, isEmpty);
  });
}
