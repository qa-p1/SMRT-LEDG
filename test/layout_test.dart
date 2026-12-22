import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:smrt_ledger/core/constants/accounting_constants.dart';
import 'package:smrt_ledger/core/crypto/recovery_key.dart';
import 'package:smrt_ledger/core/crypto/smrt_vault_codec.dart';
import 'package:smrt_ledger/core/device/printer.dart';
import 'package:smrt_ledger/core/l10n/tr.dart';
import 'package:smrt_ledger/core/models/app_look.dart';
import 'package:smrt_ledger/core/models/app_part.dart';
import 'package:smrt_ledger/core/models/custom_field.dart';
import 'package:smrt_ledger/core/models/payroll.dart';
import 'package:smrt_ledger/ui/screens/attendance_screen.dart';
import 'package:smrt_ledger/ui/screens/staff_screen.dart';
import 'package:smrt_ledger/core/device/receipt_printer.dart';
import 'package:smrt_ledger/ui/sheets/app_parts_sheet.dart';
import 'package:smrt_ledger/ui/sheets/receipt_printer_sheet.dart';
import 'package:smrt_ledger/ui/sheets/custom_fields_sheet.dart';
import 'package:smrt_ledger/core/models/bank.dart';
import 'package:smrt_ledger/core/models/bill_draft.dart';
import 'package:smrt_ledger/core/models/books.dart';
import 'package:smrt_ledger/core/models/report_spec.dart';
import 'package:smrt_ledger/core/models/item.dart';
import 'package:smrt_ledger/core/models/money.dart';
import 'package:smrt_ledger/core/models/stock.dart';
import 'package:smrt_ledger/core/models/vault_entities.dart';
import 'package:smrt_ledger/core/services/vcf_contact_parser.dart';
import 'package:smrt_ledger/core/state/ledger_controller.dart';
import 'package:smrt_ledger/main.dart';
import 'package:smrt_ledger/ui/screens/accounts_setup_screen.dart';
import 'package:smrt_ledger/ui/screens/app_shell.dart';
import 'package:smrt_ledger/ui/screens/approvals_screen.dart';
import 'package:smrt_ledger/ui/screens/assets_screen.dart';
import 'package:smrt_ledger/ui/screens/backups_screen.dart';
import 'package:smrt_ledger/ui/screens/bank_screen.dart';
import 'package:smrt_ledger/ui/commands.dart';
import 'package:smrt_ledger/ui/screens/fast_entry_screen.dart';
import 'package:smrt_ledger/ui/screens/find_screen.dart';
import 'package:smrt_ledger/ui/screens/health_screen.dart';
import 'package:smrt_ledger/ui/screens/import_screen.dart';
import 'package:smrt_ledger/ui/screens/transfer_screen.dart';
import 'package:smrt_ledger/ui/screens/journal_screen.dart';
import 'package:smrt_ledger/ui/screens/loans_screen.dart';
import 'package:smrt_ledger/ui/screens/month_end_screen.dart';
import 'package:smrt_ledger/ui/screens/report_builder_screen.dart';
import 'package:smrt_ledger/ui/screens/report_page.dart';
import 'package:smrt_ledger/ui/screens/statement_page.dart';
import 'package:smrt_ledger/ui/screens/bill_detail_screen.dart';
import 'package:smrt_ledger/ui/screens/bill_editor_screen.dart';
import 'package:smrt_ledger/ui/screens/bill_settings_screen.dart';
import 'package:smrt_ledger/ui/screens/cheques_screen.dart';
import 'package:smrt_ledger/ui/screens/collect_today_screen.dart';
import 'package:smrt_ledger/ui/screens/counter_cart.dart';
import 'package:smrt_ledger/ui/screens/item_detail_screen.dart';
import 'package:smrt_ledger/ui/screens/item_form_screen.dart';
import 'package:smrt_ledger/ui/screens/item_import_screen.dart';
import 'package:smrt_ledger/ui/screens/labels_screen.dart';
import 'package:smrt_ledger/ui/screens/party_detail_screen.dart';
import 'package:smrt_ledger/ui/screens/price_lists_screen.dart';
import 'package:smrt_ledger/ui/screens/stock_paper_screen.dart';
import 'package:smrt_ledger/ui/screens/stock_reports_view.dart';
import 'package:smrt_ledger/ui/sheets/counter_sheets.dart';
import 'package:smrt_ledger/ui/sheets/stock_sheets.dart';
import 'package:smrt_ledger/ui/widgets/item_widgets.dart';
import 'package:smrt_ledger/ui/sheets/contact_import_sheet.dart';
import 'package:smrt_ledger/ui/sheets/entry_detail_sheet.dart';
import 'package:smrt_ledger/ui/sheets/bill_line_sheet.dart';
import 'package:smrt_ledger/ui/sheets/khata_tools_sheets.dart';
import 'package:smrt_ledger/ui/sheets/payment_sheet.dart';
import 'package:smrt_ledger/ui/sheets/recurring_bill_sheet.dart';
import 'package:smrt_ledger/ui/sheets/party_form_sheet.dart';
import 'package:smrt_ledger/ui/sheets/profiles_and_branches_sheets.dart';
import 'package:smrt_ledger/ui/sheets/quick_entry_sheet.dart';
import 'package:smrt_ledger/ui/sheets/recurring_sheets.dart';
import 'package:smrt_ledger/ui/sheets/vault_security_sheets.dart';
import 'package:smrt_ledger/ui/widgets/common_widgets.dart';
import 'package:smrt_ledger/ui/widgets/page_frame.dart';
import 'package:smrt_ledger/ui/widgets/party_picker.dart';

import 'package:smrt_ledger/core/utils/date_helpers.dart';

import 'support/app_harness.dart';

/// Saves pictures of the screens when asked to:
/// `SMRT_SHOTS=/some/folder flutter test test/layout_test.dart --update-goldens`
Future<void> shot(WidgetTester tester, String name) async {
  final dir = Platform.environment['SMRT_SHOTS'];
  if (dir == null) return;
  await expectLater(find.byType(MaterialApp), matchesGoldenFile(Uri.file('$dir/$name.png')));
}

/// Every main screen, filled with the demo business, must fit without overflowing.
void main() {
  setUp(useTempDocuments);

  const sizes = {
    'small phone': Size(360, 640),
    'iPhone': Size(390, 844),
    'tablet': Size(820, 1180),
    'desktop': Size(1280, 800),
    'phone with the largest text': Size(391, 844),
    'small phone in Hindi': Size(361, 640),
    'desktop in Hindi': Size(1281, 800),
  };

  for (final MapEntry(key: name, value: size) in sizes.entries) {
    Future<void> openEverything(WidgetTester tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final problems = <String>[];
      var screen = 'Start screen';
      final before = FlutterError.onError;
      FlutterError.onError = (details) {
        final where = RegExp(r'lib/ui/\S+').firstMatch('$details')?.group(0);
        problems.add('$screen: ${details.exceptionAsString().split('\n').first} $where');
      };
      addTearDown(() => FlutterError.onError = before);
      final ctrl = LedgerController();
      if (name.contains('largest text')) await ctrl.setLook(const AppLook(textScale: 1.5));
      if (name.contains('Hindi')) await tester.runAsync(() => ctrl.setLook(const AppLook(language: 'hi')));
      Tr.missing = {};
      addTearDown(() async {
        if (Platform.environment['SMRT_MISSING'] case final file?) File(file).writeAsStringSync(Tr.missing!.join('\n----\n'));
        await Tr.use(AppLanguage.english);
      });
      addTearDown(() => ctrl.lockVault(silent: true));
      late String shop, bill, journal, godown, medicine, phone, kit, worker;
      final pictures = Printer.pictures;
      addTearDown(() => Printer.pictures = pictures);
      Printer.pictures = (_) async => [img.encodePng(img.Image(width: 60, height: 85))];

      await tester.pumpWidget(SmrtLedgerApp(controller: ctrl));
      await tester.pumpAndSettle();
      screen = 'Overview';
      await tester.runAsync(() async {
        await ctrl.createSampleDemoVault(kdfParams: Argon2Params.testFast);
        // Long names and large amounts are what break layouts.
        await ctrl.saveParty(
          name: 'Shree Venkateshwara Agro Commodities and Trading Company Private Limited',
          openingBalance: const Money.rupees(987654321),
          areaRoute: 'Market Yard',
        );
        final owing = ctrl.parties.firstWhere((p) => p.isReceivable && p.hasOverdue);
        await ctrl.saveParty(
          id: owing.party.id,
          name: owing.party.name,
          photoBase64: base64Encode(img.encodePng(img.Image(width: 40, height: 40))),
        );
        await ctrl.addPartyFollowup(
          partyId: owing.party.id,
          logType: 'promise',
          note: 'Will send the money after the festival',
          promiseAmount: const Money.rupees(125000),
          followUpDate: DateTime.now(),
        );
        final entry = await ctrl.addLedgerEntry(
          voucherType: VoucherType.youGave,
          partyId: owing.party.id,
          amount: const Money.rupees(3250),
          entryDate: DateTime.now().subtract(const Duration(days: 60)),
          dueDate: DateTime.now().subtract(const Duration(days: 45)),
          paymentMode: PaymentMode.credit,
          quantity: const QtyMilli(50000),
          unit: 'KG',
          unitRate: const Money.rupees(65),
          narration: 'Basmati rice',
        );
        await ctrl.addEntryAttachments(entry, [
          NewAttachment(
            fileName: 'Bill 2026-12-21.jpg',
            mimeType: 'image/jpeg',
            type: 'photo',
            bytes: img.encodeJpg(img.Image(width: 60, height: 80)),
          ),
        ]);
        await ctrl.saveEntryTemplate(
          name: 'Tea and snacks',
          voucherType: VoucherType.cashOut,
          amount: const Money.rupees(120),
        );
        await ctrl.saveRecurringKhataRule(
          title: 'Milk, morning and evening delivery',
          partyId: owing.party.id,
          voucherType: VoucherType.youGave,
          amount: const Money.rupees(90),
          nextRunDate: DateTime.now(),
        );
        shop = await ctrl.saveParty(
          name: 'Patil Provision Stores and General Merchants', gstin: '27ADFPS9912M1Z3', stateCode: '27', //
        );
        bill = await ctrl.saveBill(BillDraft(
          type: VoucherType.saleInvoice,
          partyId: shop,
          date: DateTime.now(),
          dueDate: DateTime.now().add(const Duration(days: 15)),
          lines: [
            const BillLine(
              name: 'Basmati rice, extra long grain, 25 kg bag', hsn: '1006', unit: 'BAG',
              quantity: QtyMilli(125500), rate: Money.rupees(2350), gstRate: RateBps(500), //
            ),
            const BillLine(name: 'Steel container', rate: Money.rupees(640), gstRate: RateBps(1800)),
            const BillLine.charge('Delivery', Money.rupees(1500), gstRate: RateBps(1800)),
          ],
          discountRate: const RateBps(250),
          vehicleNo: 'MH12AB1234',
          notes: 'Deliver before noon at the back gate',
        ));
        await ctrl.recordPayment(
          partyId: shop, received: true, amount: const Money.rupees(100000), bills: {bill: const Money.rupees(100000)}, //
        );
        await ctrl.recordPayment(
          partyId: shop, received: true, amount: const Money.rupees(85000), mode: PaymentMode.cheque,
          referenceNo: '004512', chequeBank: 'Bank of Maharashtra',
          chequeDate: DateTime.now().add(const Duration(days: 20)), //
        );
        await ctrl.saveBill(BillDraft(
          type: VoucherType.creditNote, partyId: shop, date: DateTime.now(), sourceId: bill,
          lines: const [BillLine(name: 'Steel container', rate: Money.rupees(64), gstRate: RateBps(1800))], //
        ));
        godown = await ctrl.saveGodown(name: 'Market Yard godown number 14, first floor');
        medicine = await ctrl.saveItem(
          const Item(
            name: 'Paracetamol 650 mg tablets, strip of 15, with a long name', sku: 'PCM-650-15', barcode: '8901234567894',
            category: 'Medicines and first aid', unit: 'STRIP', hsn: '3004', salePrice: Money.rupees(30),
            purchasePrice: Money.rupees(21), mrp: Money.rupees(34), gstRate: RateBps(500), tracksBatches: true,
            reorderLevel: QtyMilli(500000), reorderQty: QtyMilli(1000000),
            otherUnits: [ItemUnit(unit: 'BOX', holds: QtyMilli(20000), salePrice: Money.rupees(570))], //
          ),
          opening: (
            date: DateTime.now().subtract(const Duration(days: 3)),
            lines: [
              StockLine(
                itemId: '', quantity: const QtyMilli(120000), unitCost: const Money.rupees(21), batchNo: 'PCM2611A',
                batchExpiry: DateTime.now().add(const Duration(days: 30)), //
              ),
            ],
          ),
        );
        phone = await ctrl.saveItem(
          const Item(name: 'Mobile phone', tracksSerials: true, salePrice: Money.rupees(14999), purchasePrice: Money.rupees(12000)),
          opening: (
            date: DateTime.now().subtract(const Duration(days: 3)),
            lines: const [
              StockLine(itemId: '', quantity: QtyMilli(2000), serials: ['356938035643809', '356938035643817'], unitCost: Money.rupees(12000)),
            ],
          ),
        );
        await ctrl.saveStockPaper(
          kind: StockPaperKind.transfer, date: DateTime.now(), toGodownId: godown, reason: 'For the festival sale',
          lines: [StockLine(itemId: medicine, quantity: const QtyMilli(40000), batchNo: 'PCM2611A')], //
        );
        kit = await ctrl.saveItem(
          const Item(name: 'First aid kit', salePrice: Money.rupees(250), recipeExtraCost: Money.rupees(12)),
          recipe: [(itemId: medicine, quantity: const QtyMilli(2000))],
        );
        await ctrl.saveItem(const Item(name: 'Cotton shirt', isGroup: true, tracksStock: false, salePrice: Money.rupees(799)), sizes: ['M / Blue', 'L / Blue', 'XL / Red']);
        await ctrl.savePriceList(const PriceList(id: '', name: 'Wholesale and institutions', adjust: RateBps(-1250)));
        await ctrl.prepareCounter();
        await ctrl.holdCounterBill(BillDraft(
          type: VoucherType.saleInvoice, partyId: ctrl.walkInPartyId!, date: DateTime.now(), isCounterSale: true,
          lines: [ctrl.lineFor(ctrl.getItem(kit)!, forSale: true, withGst: true, taxInclusive: false)], //
        ));
        final accounts = ctrl.chartOfAccounts;
        journal = await ctrl.saveOwnLines(
          type: VoucherType.journal, date: DateTime.now(), narration: 'Rent and electricity of the shop, shared with the godown',
          lines: [
            EntryLine(accountId: accounts.firstWhere((a) => a.code == SystemAccountCodes.rentAndUtilities).id, debit: const Money.rupees(1234567)),
            EntryLine(accountId: '', partyId: shop, credit: const Money.rupees(1234567), note: 'Set off against the bill of last month'),
          ], //
        );
        final bank = ctrl.accounts.firstWhere((a) => a.accountType == AccountType.bank).id;
        await ctrl.importBankLines(bank, [
          BankLine(id: '', day: DateTime.now(), description: 'NEFT-HDFC0001234-PATIL PROVISION STORES AND GENERAL MERCHANTS', amount: const Money.rupees(100000)),
          BankLine(id: '', day: DateTime.now(), description: 'SMS CHARGES', amount: const Money.rupees(-18)),
        ]);
        final last = DateTime(DateTime.now().year, DateTime.now().month - 1);
        worker = await ctrl.saveStaff(Staff(
          id: '', name: 'Rajendra Venkataraman Subramaniam Iyer', job: 'Driver and godown keeper', joinedOn: DateTime(last.year - 1, 4, 1), payTo: 'rajendra@upi',
          plan: const PayPlan(basic: Money.rupees(18500), parts: [PayPart('House rent and travel allowance', Money.rupees(6500))], overtimePerHour: Money.rupees(120), hasPf: true, hasEsi: true, professionalTax: Money.rupees(200)), //
        ));
        await ctrl.saveStaff(Staff(id: '', name: 'Meena', joinedOn: last, plan: const PayPlan(isDaily: true, basic: Money.rupees(600))));
        await ctrl.markAttendance({worker: AttendanceMark.present}, DateTime(last.year, last.month, 3), extraMinutes: 90);
        await ctrl.makePayslips({worker: const SlipExtras(bonus: Money.rupees(1000))}, last);
        await ctrl.markAttendance({worker: AttendanceMark.present}, DateTime.now(), extraMinutes: 90);
        await ctrl.payStaff(worker, date: DateTime.now(), amount: const Money.rupees(5000), moneyAccountId: ctrl.accounts.first.id);
        await ctrl.setShown(AppPart.staff, true);
        final licence = await ctrl.saveCustomField(const CustomField(record: RecordKind.party, name: 'Drug licence number', isOnPaper: true));
        await ctrl.saveCustomField(const CustomField(record: RecordKind.item, name: 'Rack', kind: FieldKind.choice, choices: ['A 1', 'A 2']));
        await ctrl.saveParty(id: owing.party.id, name: owing.party.name, ownFields: {licence: 'MH-MZ1-123456'});
        await ctrl.setAskAbove(const Money.rupees(500));
        await ctrl.askForExpense(
          amount: const Money.rupees(8250), day: DateTime.now(), category: 'Repairs & Maintenance', mode: PaymentMode.cash,
          accountId: ctrl.accounts.first.id, narration: 'New belt and bearings for the machine', //
        );
        await ctrl.backUpNow();
        await ctrl.saveBranch(name: 'Main shop', isDefault: true);
        await ctrl.changeOwnPin(newPin: '4321');
        await ctrl.saveLocalProfile(name: 'Ravi', role: ProfileRole.staff, pin: '1111');
      });
      expect(problems, isEmpty, reason: 'setting up');
      await tester.pumpAndSettle();
      await shot(tester, '$name-Overview');
      Future<void> open(String tab) async {
        screen = tab;
        // "More" on a small phone is longer than the screen.
        if (find.text(tr(tab)).evaluate().isEmpty) {
          await tester.drag(find.byType(ListView).first, const Offset(0, -600));
          await tester.pumpAndSettle();
        }
        final way = size.width < 720 ? find.text(tr(tab)).last : find.text(tr(tab)).first;
        await tester.ensureVisible(way);
        await tester.pumpAndSettle();
        await tester.tap(way);
        await tester.pumpAndSettle();
        await shot(tester, '$name-$tab');
      }

      for (final tab in ['Parties', 'Bills', 'Cashbook']) {
        await open(tab);
      }
      for (final tab in ['Counter', 'Items', 'Accounts', 'Reports', 'GST returns', 'Settings']) {
        if (size.width < 720) await open('More');
        await open(size.width < 720 && tab == 'Items' ? 'Items and stock' : tab);
      }
      screen = 'GST returns';
      if (size.width < 720) await open('More');
      await tester.tap(find.text(tr('GST returns')).last);
      await tester.pumpAndSettle();
      // The returns are for last month; the bills above are from this one.
      await tester.tap(find.byType(DropdownButtonFormField<int>).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text(tr(DateHelpers.monthYear.format(DateTime.now()))).last);
      await tester.pumpAndSettle();
      for (final form in ['GSTR-1', 'GSTR-3B', 'GSTR-2B', 'TDS and TCS']) {
        await tester.ensureVisible(find.widgetWithText(ChoiceChip, tr(form)));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(ChoiceChip, tr(form)));
        await tester.pumpAndSettle();
        await shot(tester, '$name-$form');
      }

      final party = ctrl.parties.firstWhere((p) => p.isReceivable && p.hasOverdue);
      final withPhoto = ctrl.recentEntries.firstWhere((e) => e.attachmentCount > 0);
      final cart = CounterCart()
        ..add(ctrl, ctrl.getItem(kit)!, quantity: const QtyMilli(1250000))
        ..add(ctrl, ctrl.getItem(medicine)!, unit: 'BOX');
      addTearDown(cart.dispose);
      final sheets = <String, Widget>{
        'Pay at the counter': CounterPaySheet(cart: cart),
        'Put aside': HeldBillsSheet(cart: cart),
        'Day': const CounterDaySheet(),
        'Godowns': const GodownsSheet(),
        'Stock settings': const StockSettingsSheet(),
        'Choose item': const ItemPickerSheet(),
        'Medicine line': BillLineSheet(
          existing: ctrl.lineFor(ctrl.getItem(medicine)!, forSale: true, withGst: true, taxInclusive: false),
          type: VoucherType.saleInvoice, partyId: shop, withGst: true, day: DateTime.now(),
          suggestedRate: const RateBps(500), onSave: (_) {}, //
        ),
        'Phone line': BillLineSheet(
          existing: ctrl.lineFor(ctrl.getItem(phone)!, forSale: false, withGst: true, taxInclusive: false),
          type: VoucherType.purchaseBill, withGst: true, day: DateTime.now(),
          suggestedRate: const RateBps(1800), onSave: (_) {}, //
        ),
        'Search': SizedBox(height: 560, child: FindScreen(onOpen: (_) {}, onOpenParty: (_) {})),
        'Shortcuts': ShortcutsSheet(ctrl),
        'Parts': const AppPartsSheet(),
        'Receipt printer': const ReceiptPrinterSheet(ReceiptPrinter(id: 'a', name: 'POS-5890K Bluetooth Printer', link: 'bluetooth')),
        'Own fields': const CustomFieldsSheet(),
        'Quick entry': const QuickEntrySheet(),
        'Item': BillLineSheet(
          type: VoucherType.saleInvoice, withGst: true, day: DateTime.now(), suggestedRate: const RateBps(1800), onSave: (_) {}, //
        ),
        'Bill payment': PaymentSheet(bill: ctrl.getInvoiceById(bill)),
        'Payment': PaymentSheet(partyId: shop),
        'Repeat bill': RecurringBillSheet(from: BillDraft.of(ctrl.getInvoiceById(bill)!)),
        'Recurring bills': const RecurringBillsSheet(),
        'Cheque': ChequeSheet(cheque: ctrl.getCheques().first),
        'New party': const PartyFormSheet(),
        'Party': PartyDetailScreen(partyId: party.party.id),
        'Entry': EntryDetailSheet(entry: withPhoto),
        'Edit entry': QuickEntrySheet(existing: withPhoto),
        'Got money': QuickEntrySheet(
          initialType: VoucherType.youGot,
          preselectedPartyId: party.party.id,
          prefillAmount: party.netBalance,
        ),
        'Edit party': PartyFormSheet(existing: party.party),
        'Choose party': const PartyPickerSheet(),
        'Collect today': const CollectTodayScreen(),
        'Follow-ups': PartyFollowupSheet(summary: party, initialType: 'promise'),
        'Interest': OverdueInterestSheet(summary: party),
        'Write off': WriteOffSheet(summary: party),
        'Merge': MergePartiesSheet(keep: party),
        'Recurring': const RecurringAndTemplatesSheet(),
        'New recurring': RecurringRuleSheet(partyId: party.party.id),
        'Contacts': const ContactImportSheet(
          contacts: [
            ParsedContact(name: 'Asha Rao', primaryPhone: '+919820012345'),
            ParsedContact(name: 'Gupta Stores'),
          ],
        ),
        'People': const ProfilesManagerSheet(),
        'Person': ProfileFormSheet(existing: ctrl.profiles.last),
        'PIN': const ChangePinSheet(),
        'Branches': const BranchesManagerSheet(),
        'Branch': const BranchFormSheet(),
        'Businesses': const QuickVaultSwitcherSheet(),
        'Bank account': const PaymentAccountSheet(),
        'Reminder': PaymentReminderSheet(partySummary: party),
        'New vault': const CreateVaultSheet(),
        'Password': const ChangePasswordSheet(),
        'Recovery key': RecoveryKeyRevealSheet(
          recoveryPhrase: VaultRecoveryKey.generatePhrase(),
          vaultName: 'Rao Traders',
        ),
      };
      for (final MapEntry(key: label, value: sheet) in sheets.entries) {
        screen = label;
        final context = tester.element(find.byType(AppShell));
        unawaited(showSmrtSheet<void>(context: context, builder: (_) => sheet));
        await tester.pumpAndSettle();
        await shot(tester, '$name-$label');
        Navigator.of(context).pop();
        await tester.pumpAndSettle();
      }
      for (final MapEntry(key: label, value: page) in <String, Widget>{
        'New bill': BillEditorScreen(partyId: shop),
        'Change bill': BillEditorScreen(existing: ctrl.getInvoiceById(bill)),
        'Bill': BillDetailScreen(billId: bill),
        'Cheques': const ChequesScreen(),
        'Bill settings': const BillSettingsScreen(),
        'New item': const ItemFormScreen(),
        'Change item': ItemFormScreen(existing: ctrl.getItem(medicine)),
        'Medicine': ItemDetailScreen(itemId: medicine),
        'Phone': ItemDetailScreen(itemId: phone),
        'Adjust': StockPaperScreen(kind: StockPaperKind.adjustment, itemId: medicine),
        'Move': StockPaperScreen(kind: StockPaperKind.transfer, itemId: phone),
        'Make': StockPaperScreen(kind: StockPaperKind.production, itemId: kit),
        'Count': StockPaperScreen(kind: StockPaperKind.count, itemId: medicine),
        'Stock papers': const StockPapersScreen(),
        'Labels': LabelsScreen(itemId: medicine),
        'Price lists': const PriceListsScreen(),
        'Price list': PriceListEditor(existing: ctrl.priceLists.first),
        'Import': const ItemImportScreen(),
        'Backups': const BackupsScreen(),
        'Health check': const HealthScreen(),
        'Many entries': const FastEntryScreen(),
        'Staff': const StaffScreen(),
        'Person': StaffDetailScreen(worker),
        'New person': const StaffFormScreen(),
        'Change person': StaffFormScreen(existing: ctrl.staff.firstWhere((s) => s.id == worker)),
        'Attendance': const AttendanceScreen(),
        'Payslips': const PayMonthScreen(),
        'Payslip': PayslipScreen(ctrl.payslips(staffId: worker).first),
        'Pay rates': const PayRatesScreen(),
        'Import and export': const TransferScreen(),
        'Import a list': ImportScreen(ImportInput.read(ChosenFile(
          'Khatabook customers and a very long file name of the kind phones make (12).csv',
          utf8.encode("Name,Phone,You'll Get,You'll Give,GSTIN\nRamesh Kirana and General Stores,9820011111,12500,,\nSita,,,300,WRONG\nOm,,40,,\n"),
        ))),
        'Import entries': ImportScreen(ImportInput.read(ChosenFile(
          'entries.csv',
          utf8.encode('Date,Type,Amount\n05/04/2026,Sale,500\n06/04/2026,Payment-In,200\n'),
        ))),
        'Bank statements': const BankScreen(),
        'Approvals': const ApprovalsScreen(),
        'Chart of accounts': const ChartOfAccountsScreen(),
        'Categories': const CategoriesScreen(),
        'Cost centres': const CostCentresScreen(),
        'Journal': const JournalScreen(),
        'Journal entry': JournalEditorScreen(existing: ctrl.getEntryById(journal)),
        'Assets': const AssetsScreen(),
        'Asset': AssetScreen(ctrl.assets.first.id),
        'New asset': const AssetFormScreen(),
        'Loans': const LoansScreen(),
        'Loan': LoanScreen(ctrl.loans.first.id),
        'New loan': const LoanFormScreen(),
        'Month end': const MonthEndScreen(),
        'Report builder': const ReportBuilderScreen(),
        for (final spec in [...ReportPresets.sales, ...ReportPresets.purchases, ...ReportPresets.expenses, ReportPresets.dayBook])
          'Report ${spec.title}': ReportPage(spec),
        for (final kind in BookStatement.values)
          'Statement ${kind.name}': StatementPage(kind, partyId: kind == BookStatement.party ? shop : null),
        for (final r in StockReport.values) 'Stock ${r.name}': StockReportPage(r),
      }.entries) {
        screen = label;
        final context = tester.element(find.byType(AppShell));
        unawaited(openPage<void>(context, page));
        await tester.pumpAndSettle();
        await shot(tester, '$name-$label');
        // Everything that is folded away must fit too.
        final list = find.descendant(of: find.byType(PageFrame), matching: find.byType(Scrollable)).first;
        await tester.drag(list, const Offset(0, -6000));
        await tester.pumpAndSettle();
        final folded = [for (final t in tester.widgetList<ExpansionTile>(find.byType(ExpansionTile))) (t.title as Text).data!];
        for (final title in folded) {
          final head = find.descendant(of: find.byType(ExpansionTile), matching: find.text(title));
          // What was opened above may have pushed this one out of the list.
          for (var i = 0; i < 20 && head.evaluate().isEmpty; i++) {
            await tester.drag(list, const Offset(0, -200));
            await tester.pumpAndSettle();
          }
          await tester.ensureVisible(head.last);
          await tester.pumpAndSettle();
          await tester.tap(head.last);
          await tester.pumpAndSettle();
        }
        await tester.drag(list, const Offset(0, -6000));
        await tester.pumpAndSettle();
        await shot(tester, '$name-$label-end');
        Navigator.of(context).pop();
        await tester.pumpAndSettle();
      }
      screen = 'Khata as a table';
      await tester.runAsync(() => ctrl.setKhataAsTable(true));
      final context = tester.element(find.byType(AppShell));
      unawaited(Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => PartyDetailScreen(partyId: party.party.id),
      )));
      await tester.pumpAndSettle();
      await shot(tester, '$name-Table');
      FlutterError.onError = before;
      expect(problems.toSet(), isEmpty);
    }

    testWidgets('all screens fit on a $name', (tester) async {
      final before = FlutterError.onError;
      try {
        await openEverything(tester);
      } finally {
        // Otherwise a failure in the middle hides its own message.
        FlutterError.onError = before;
      }
    });
  }
}
