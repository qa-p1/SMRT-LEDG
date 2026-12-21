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
import 'package:smrt_ledger/core/models/bill_draft.dart';
import 'package:smrt_ledger/core/models/money.dart';
import 'package:smrt_ledger/core/models/vault_entities.dart';
import 'package:smrt_ledger/core/services/vcf_contact_parser.dart';
import 'package:smrt_ledger/core/state/ledger_controller.dart';
import 'package:smrt_ledger/main.dart';
import 'package:smrt_ledger/ui/screens/app_shell.dart';
import 'package:smrt_ledger/ui/screens/bill_detail_screen.dart';
import 'package:smrt_ledger/ui/screens/bill_editor_screen.dart';
import 'package:smrt_ledger/ui/screens/bill_settings_screen.dart';
import 'package:smrt_ledger/ui/screens/cheques_screen.dart';
import 'package:smrt_ledger/ui/screens/collect_today_screen.dart';
import 'package:smrt_ledger/ui/screens/party_detail_screen.dart';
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
  };

  for (final MapEntry(key: name, value: size) in sizes.entries) {
    testWidgets('all screens fit on a $name', (tester) async {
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
      addTearDown(() => ctrl.lockVault(silent: true));
      late String shop, bill;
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
        await ctrl.saveBranch(name: 'Main shop', isDefault: true);
        await ctrl.changeOwnPin(newPin: '4321');
        await ctrl.saveLocalProfile(name: 'Ravi', role: ProfileRole.staff, pin: '1111');
      });
      await tester.pumpAndSettle();
      await shot(tester, '$name-Overview');
      Future<void> open(String tab) async {
        screen = tab;
        await tester.ensureVisible(find.text(tab).last);
        await tester.pumpAndSettle();
        await tester.tap(find.text(tab).last);
        await tester.pumpAndSettle();
        await shot(tester, '$name-$tab');
      }

      for (final tab in ['Parties', 'Bills', 'Cashbook']) {
        await open(tab);
      }
      for (final tab in ['Reports', 'GST returns', 'Settings']) {
        if (size.width < 720) await open('More');
        await open(tab);
      }
      screen = 'GST returns';
      if (size.width < 720) await open('More');
      await tester.tap(find.text('GST returns').last);
      await tester.pumpAndSettle();
      // The returns are for last month; the bills above are from this one.
      await tester.tap(find.byType(DropdownButtonFormField<int>).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text(DateHelpers.monthYear.format(DateTime.now())).last);
      await tester.pumpAndSettle();
      for (final form in ['GSTR-1', 'GSTR-3B', 'GSTR-2B', 'TDS and TCS']) {
        await tester.ensureVisible(find.widgetWithText(ChoiceChip, form));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(ChoiceChip, form));
        await tester.pumpAndSettle();
        await shot(tester, '$name-$form');
      }

      final party = ctrl.parties.firstWhere((p) => p.isReceivable && p.hasOverdue);
      final withPhoto = ctrl.recentEntries.firstWhere((e) => e.attachmentCount > 0);
      final sheets = <String, Widget>{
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
        for (var i = 0; i < find.byType(ExpansionTile).evaluate().length; i++) {
          final head = find.descendant(of: find.byType(ExpansionTile).at(i), matching: find.byType(ListTile)).first;
          await tester.ensureVisible(head);
          await tester.pumpAndSettle();
          await tester.tap(head);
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
    });
  }
}
