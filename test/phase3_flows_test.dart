import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:smrt_ledger/core/constants/accounting_constants.dart';
import 'package:smrt_ledger/core/crypto/smrt_vault_codec.dart';
import 'package:smrt_ledger/core/device/printer.dart';
import 'package:smrt_ledger/core/models/bill_draft.dart';
import 'package:smrt_ledger/core/models/bill_settings.dart';
import 'package:smrt_ledger/core/models/invoice.dart';
import 'package:smrt_ledger/core/models/money.dart';
import 'package:smrt_ledger/core/models/payments.dart';
import 'package:smrt_ledger/core/state/ledger_controller.dart';
import 'package:smrt_ledger/core/storage/vault_file_store.dart';
import 'package:smrt_ledger/core/utils/date_helpers.dart';
import 'package:smrt_ledger/main.dart';
import 'package:smrt_ledger/ui/screens/app_shell.dart';
import 'package:smrt_ledger/ui/screens/bill_detail_screen.dart';
import 'package:smrt_ledger/ui/screens/bill_editor_screen.dart';
import 'package:smrt_ledger/ui/screens/bill_settings_screen.dart';
import 'package:smrt_ledger/ui/widgets/party_picker.dart';

import 'support/app_harness.dart';

/// Billing used the way a person uses it: every step is a tap or typing on the real app.
void main() {
  setUp(useTempDocuments);

  late LedgerController ctrl;
  late String asha, supplier;
  Money rs(num r) => Money.paise((r * 100).round());
  Money balance(String party) => ctrl.getPartySummary(party)!.netBalance;
  List<Invoice> bills([VoucherType? t]) => ctrl.findBills(types: t == null ? null : {t});

  Future<void> openApp(WidgetTester tester, {bool gst = true}) async {
    tester.view.physicalSize = const Size(390, 844);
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
        gstin: '27AABCB4821K1Z8',
        gstEnabled: gst,
        openingCash: rs(5000),
        kdfParams: Argon2Params.testFast,
      );
      await ctrl.savePaymentAccount(name: 'State Bank', accountType: AccountType.bank);
      asha = await ctrl.saveParty(name: 'Asha', stateCode: '27', creditDays: 10);
      await ctrl.saveParty(name: 'Regular', stateCode: '27', discountRate: const RateBps(750));
      supplier = await ctrl.saveParty(name: 'Mill', partyType: PartyType.supplier, stateCode: '24', gstin: '24BBCPP7182E1Z9');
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

  Future<void> choose<T>(WidgetTester tester, String label, String option) async {
    await tap(tester, find.widgetWithText(DropdownButtonFormField<T>, label).last);
    await tester.ensureVisible(find.text(option).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text(option).last);
    await tester.pumpAndSettle();
  }

  Future<void> addItem(WidgetTester tester, String name, String qty, String rate) async {
    await tapText(tester, 'Item');
    await type(tester, 'Item or service *', name);
    await type(tester, 'Quantity', qty);
    await type(tester, 'Rate *', rate);
    await tapText(tester, 'Done');
  }

  Future<String> seed(WidgetTester tester, BillDraft d) async =>
      (await tester.runAsync(() => ctrl.saveBill(d)))!;

  BillDraft sale({num rate = 1000, String? to, VoucherType type = VoucherType.saleInvoice, DateTime? on}) => BillDraft(
        type: type,
        partyId: to ?? asha,
        date: on ?? DateTime.now(),
        lines: [BillLine(name: 'Rice', hsn: '1006', unit: 'KG', rate: rs(rate), gstRate: const RateBps(500))],
      );

  Future<void> show(WidgetTester tester, String billId) async {
    unawaited(openBill(tester.element(find.byType(AppShell)), billId));
    await tester.pumpAndSettle();
  }

  Future<void> menu(WidgetTester tester, String item) async {
    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(item).last);
    await tester.pumpAndSettle();
  }

  testWidgets('a GST bill, partly paid at once, then paid in full', (tester) async {
    await openApp(tester);
    await tapText(tester, 'Bills');
    await tapText(tester, 'Bill');
    await tapText(tester, 'Sale bill');
    await tester.tap(find.byType(PartyPickerField));
    await tester.pumpAndSettle();
    await tapText(tester, 'Asha');
    await addItem(tester, 'Steel box', '2', '500');
    expect(find.textContaining('1,180.00'), findsWidgets, reason: '18% is added');
    await tapText(tester, 'Charge');
    await type(tester, 'What for *', 'Delivery');
    await type(tester, 'Amount *', '100');
    await tapText(tester, 'Done');
    await type(tester, 'Discount on the whole bill', '10');
    // 1000 − 10% + 100 delivery = 1000, and 18% on it.
    expect(find.textContaining('1,180.00'), findsWidgets);
    await type(tester, 'Received now', '180');
    await tapAndWait(tester, find.text('Save'), () => bills().isNotEmpty);

    final bill = bills().single;
    expect(find.byType(BillEditorScreen), findsNothing);
    expect((bill.grandTotal, bill.cgstTotal, bill.sgstTotal), (rs(1180), rs(90), rs(90)));
    expect(DateHelpers.daysBetween(bill.invoiceDate, bill.dueDate!), 10, reason: 'the credit days of the party');
    expect(balance(asha), rs(1000));
    expect(find.text('Partly paid'), findsOneWidget);

    await tapText(tester, 'Asha');
    await tapText(tester, 'Payment received');
    await tapAndWait(tester, find.text('Save'), () => balance(asha).isZero);
    expect(find.text('Paid in full'), findsOneWidget);
    expect(find.text('Payment received'), findsNothing);
  });

  testWidgets('closing the editor asks first when something was typed', (tester) async {
    await openApp(tester);
    unawaited(openBillEditor(tester.element(find.byType(AppShell))));
    await tester.pumpAndSettle();
    await addItem(tester, 'Rice', '1', '10');
    await tester.tap(find.byTooltip('Close').last);
    await tester.pumpAndSettle();
    await tapText(tester, 'Cancel');
    expect(find.byType(BillEditorScreen), findsOneWidget);
    await tapText(tester, 'Save');
    expect(find.textContaining('Choose the customer first'), findsOneWidget);
    await tester.tap(find.byTooltip('Close').last);
    await tester.pumpAndSettle();
    await tapText(tester, 'Close');
    expect(find.byType(BillEditorScreen), findsNothing);
    expect(bills(), isEmpty);
  });

  testWidgets('the usual discount of a party is on the bill at once', (tester) async {
    await openApp(tester);
    final regular = ctrl.parties.firstWhere((s) => s.party.name == 'Regular').party.id;
    unawaited(openBillEditor(tester.element(find.byType(AppShell)), partyId: regular));
    await tester.pumpAndSettle();
    await addItem(tester, 'Rice', '1', '100');
    await tapAndWait(tester, find.text('Save'), () => bills().isNotEmpty);
    // 100 less 7.5%, and 18% on 92.50 is 109.15, rounded to a rupee.
    expect(balance(regular), rs(109));
  });

  testWidgets('a quotation becomes a bill, and both show each other', (tester) async {
    await openApp(tester);
    final quote = await seed(tester, sale(type: VoucherType.estimate));
    await tester.pumpAndSettle();
    expect(balance(asha), Money.zero);
    await show(tester, quote);
    await tapText(tester, 'Make the bill');
    await tapAndWait(tester, find.text('Save'), () => bills(VoucherType.saleInvoice).isNotEmpty);
    expect(balance(asha), rs(1050));
    expect(find.text('Goes with'), findsOneWidget);
    expect(find.textContaining('EST/'), findsWidgets);
  });

  testWidgets('a draft is not in the books until it is finished', (tester) async {
    await openApp(tester);
    unawaited(openBillEditor(tester.element(find.byType(AppShell)), partyId: asha));
    await tester.pumpAndSettle();
    await addItem(tester, 'Rice', '1', '100');
    await tapAndWait(tester, find.text('Save draft'), () => bills().isNotEmpty);
    expect(balance(asha), Money.zero);
    await tapText(tester, 'Bills');
    await tapText(tester, 'Asha');
    await tapText(tester, 'Finish the draft');
    await tapAndWait(tester, find.text('Save'), () => !bills().single.isDraft);
    expect(balance(asha), rs(118));
    expect(bills().single.invoiceNo, startsWith('INV/'));
  });

  testWidgets('goods come back: a return for part of a bill', (tester) async {
    await openApp(tester);
    final bill = await seed(tester, sale());
    await tester.pumpAndSettle();
    await show(tester, bill);
    await menu(tester, 'Goods came back');
    await tapText(tester, 'Rice');
    await type(tester, 'Rate *', '200');
    await tapText(tester, 'Done');
    await type(tester, 'Reason', 'Damaged');
    await tapAndWait(tester, find.text('Save'), () => bills(VoucherType.salesReturn).isNotEmpty);
    expect(balance(asha), rs(840));
    expect(ctrl.getInvoiceById(bill)!.balanceDue, rs(840));
  });

  testWidgets('a changed bill keeps its number and shows its history', (tester) async {
    await openApp(tester);
    final bill = await seed(tester, sale());
    await tester.pumpAndSettle();
    await show(tester, bill);
    await menu(tester, 'Change');
    await tapText(tester, 'Rice');
    await type(tester, 'Rate *', '2000');
    await tapText(tester, 'Done');
    await tapAndWait(tester, find.text('Save changes'), () => balance(asha) == rs(2100));
    expect(ctrl.getInvoiceById(bill)!.invoiceNo, endsWith('/0001'));
    await tapText(tester, 'Changed 1 times. Show the history');
    expect(find.textContaining('1,050.00'), findsOneWidget, reason: 'the old total');
  });

  testWidgets('cancelling keeps the money as an advance, unless told otherwise', (tester) async {
    await openApp(tester);
    final bill = await seed(tester, sale());
    await tester.runAsync(
      () => ctrl.recordPayment(partyId: asha, received: true, amount: rs(300), bills: {bill: rs(300)}),
    );
    await tester.pumpAndSettle();
    await show(tester, bill);
    await menu(tester, 'Cancel it');
    await tester.enterText(field('Reason'), 'Wrong customer');
    await tapAndWait(tester, find.text('Cancel the bill'), () => ctrl.getInvoiceById(bill)!.isCancelled);
    expect(balance(asha), -rs(300));
    expect(find.text('Cancelled: Wrong customer'), findsOneWidget);
  });

  testWidgets('a bill in a locked month offers a credit note instead of a change', (tester) async {
    await openApp(tester);
    final bill = await seed(tester, sale(on: DateTime.now().subtract(const Duration(days: 40))));
    await tester.runAsync(() => ctrl.lockPeriodUntil(DateTime.now().subtract(const Duration(days: 5))));
    await tester.pumpAndSettle();
    await show(tester, bill);
    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    expect(find.text('Change'), findsNothing);
    expect(find.text('Cancel it'), findsNothing);
    await tester.tapAt(const Offset(5, 400));
    await tester.pumpAndSettle();
    await tapText(tester, 'Make a credit note');
    await tapAndWait(tester, find.text('Save'), () => bills(VoucherType.creditNote).isNotEmpty);
    expect(balance(asha), Money.zero);
  });

  testWidgets('one payment over chosen bills, with TDS', (tester) async {
    await openApp(tester);
    final first = await seed(tester, sale(rate: 1000));
    final second = await seed(tester, sale(rate: 2000));
    await tester.pumpAndSettle();
    await tapText(tester, 'Parties');
    await tapText(tester, 'Asha');
    await tester.tap(find.bySubtype<PopupMenuButton<String>>().last);
    await tester.pumpAndSettle();
    await tapText(tester, 'Payment for certain bills');
    await type(tester, 'Amount *', '1500');
    await tapText(tester, 'I choose');
    await tap(tester, find.textContaining('/0002 ·').last);
    await tapText(tester, 'Discount, TDS and note');
    await type(tester, 'TDS they kept back', '100');
    await tapText(tester, 'Save');
    expect(balance(asha), rs(3150), reason: 'TDS needs its section first');
    await type(tester, 'Income-tax section *', '393');
    await tapAndWait(tester, find.text('Save').last, () => balance(asha) == rs(1550));
    expect(ctrl.getInvoiceById(second)!.balanceDue, rs(500));
    expect(ctrl.getInvoiceById(first)!.balanceDue, rs(1050));
  });

  testWidgets('a cheque for later: noted, deposited, returned', (tester) async {
    await openApp(tester);
    final bill = await seed(tester, sale());
    await tester.runAsync(() => ctrl.recordPayment(
          partyId: asha,
          received: true,
          amount: rs(1050),
          mode: PaymentMode.cheque,
          referenceNo: '77',
          chequeDate: DateTime.now().add(const Duration(days: 3)),
          bills: {bill: rs(1050)},
        ));
    await tester.pumpAndSettle();
    expect(balance(asha), rs(1050));
    await tapText(tester, 'More');
    await tapText(tester, 'Cheques');
    await tapText(tester, 'Asha');
    await tapAndWait(tester, find.text('Deposited'), () => balance(asha).isZero);
    expect(ctrl.accounts.firstWhere((a) => a.accountType == AccountType.bank).currentBalance, rs(1050));
    await tapText(tester, 'Asha');
    await tapText(tester, 'It came back (bounced)');
    await type(tester, 'Your bank charged', '50');
    await type(tester, 'Charge the customer', '100');
    await tapAndWait(tester, find.text('It came back'), () => balance(asha) == rs(1150));
    expect(ctrl.getCheques().single.status, ChequeStatus.returned);
    expect(ctrl.accounts.firstWhere((a) => a.accountType == AccountType.bank).currentBalance, -rs(50));
    expect(ctrl.getInvoiceById(bill)!.balanceDue, rs(1050));
  });

  testWidgets('a bill repeats every month and is made with one tap when due', (tester) async {
    await openApp(tester);
    final bill = await seed(tester, sale(on: DateTime.now().subtract(const Duration(days: 3))));
    await tester.pumpAndSettle();
    await show(tester, bill);
    await menu(tester, 'Repeat every week or month');
    await type(tester, 'Name *', 'Monthly rice');
    await tapAndWait(tester, find.text('Save').last, () => ctrl.recurringBills.isNotEmpty);
    await tester.tap(find.byTooltip('Close').last);
    await tester.pumpAndSettle();
    final r = ctrl.recurringBills.single;
    expect(r.nextRunDate.isAfter(DateTime.now()), isTrue, reason: 'the first one is made already');
    expect(find.text('Make'), findsNothing);
    await tester.runAsync(() => ctrl.saveRecurringBill(
          id: r.id,
          title: r.title,
          bill: BillDraft.fromJson(r.draft, date: DateTime.now()),
          frequency: r.frequency,
          nextRunDate: DateTime.now(),
        ));
    await tester.pumpAndSettle();
    await tapAndWait(tester, find.text('Make'), () => bills().length == 2);
    expect(balance(asha), rs(2100));
  });

  testWidgets('bill settings: prefix, paper and an extra field', (tester) async {
    await openApp(tester);
    await tapText(tester, 'More');
    await tapText(tester, 'Bills and GST');
    expect(find.byType(BillSettingsScreen), findsOneWidget);
    await choose<BillPaper>(tester, 'Print and send on', 'Receipt printer, 80 mm');
    await tapText(tester, 'Add a field');
    await tester.enterText(field('Name'), 'PO number');
    await tapText(tester, 'Add');
    await type(tester, 'Sale Invoice', 'CN');
    await tapText(tester, 'Save');
    expect(find.textContaining('cannot both start with "CN"'), findsOneWidget);
    await type(tester, 'Sale Invoice', 'RT');
    await tapAndWait(tester, find.text('Save'), () => ctrl.profile.invoicePrefix == 'RT');
    expect(ctrl.billSettings.paper, BillPaper.thermal80);
    unawaited(openBillEditor(tester.element(find.byType(AppShell)), partyId: asha));
    await tester.pumpAndSettle();
    await addItem(tester, 'Rice', '1', '100');
    await type(tester, 'PO number', 'PO-9');
    await tapAndWait(tester, find.text('Save'), () => bills().isNotEmpty);
    final bill = ctrl.getInvoiceById(bills().single.id)!;
    expect(bill.invoiceNo, startsWith('RT/'));
    expect(bill.customFields, {'PO number': 'PO-9'});
  });

  testWidgets('GSTR-1 for the portal says what is wrong first, then makes the file', (tester) async {
    await openApp(tester);
    final before = VaultFileStore.exportHandler;
    addTearDown(() => VaultFileStore.exportHandler = before);
    Map<String, dynamic>? sent;
    VaultFileStore.exportHandler = ({
      required fileName,
      required bytes,
      required mimeType,
      subject,
      text,
      preferSaveDialog = false,
    }) async {
      sent = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
      return 'Saved $fileName';
    };
    await seed(tester, sale());
    await seed(
      tester,
      BillDraft(
        type: VoucherType.purchaseBill,
        partyId: supplier,
        date: DateTime.now(),
        number: 'M-1',
        lines: [BillLine(name: 'Paddy', hsn: '1006', rate: rs(400), gstRate: const RateBps(500))],
      ),
    );
    await tester.pumpAndSettle();
    await tapText(tester, 'More');
    await tapText(tester, 'GST returns');
    await choose<int>(tester, 'For', DateHelpers.monthYear.format(DateTime.now()));
    expect(find.textContaining('Put right'), findsNothing);
    await tapAndWait(tester, find.text('File for the GST portal'), () => sent != null);
    expect(sent!['b2cs'], hasLength(1));
    await tapText(tester, 'GSTR-3B');
    expect(find.textContaining('IGST ₹20.00'), findsWidgets, reason: 'the credit of the purchase');
    // IGST credit of 20 pays CGST first: 25 + 25 − 20.
    expect(find.text('₹30.00'), findsWidgets);
  });

  testWidgets('without GST there is no word of it', (tester) async {
    await openApp(tester, gst: false);
    unawaited(openBillEditor(tester.element(find.byType(AppShell)), partyId: asha));
    await tester.pumpAndSettle();
    await addItem(tester, 'Rice', '1', '100');
    expect(find.textContaining('GST'), findsNothing);
    await tapText(tester, 'Rounding and tax at source');
    expect(find.textContaining('GST'), findsNothing);
    await tapAndWait(tester, find.text('Save'), () => bills().isNotEmpty);
    await show(tester, bills().single.id);
    expect(find.textContaining('GST'), findsNothing);
    await tester.tap(find.byTooltip('Close').last);
    await tester.pumpAndSettle();
    await tapText(tester, 'More');
    expect(find.text('GST returns'), findsNothing);
    await tapText(tester, 'Reports');
    expect(find.textContaining('GST'), findsNothing);
  });
}
