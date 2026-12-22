import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smrt_ledger/core/constants/accounting_constants.dart';
import 'package:smrt_ledger/core/database/ledger_database.dart';
import 'package:smrt_ledger/core/models/app_part.dart';
import 'package:smrt_ledger/core/models/custom_field.dart';
import 'package:smrt_ledger/core/models/item.dart';
import 'package:smrt_ledger/core/models/money.dart';
import 'package:smrt_ledger/core/models/payroll.dart';
import 'package:smrt_ledger/core/state/ledger_controller.dart';
import 'package:smrt_ledger/main.dart';
import 'package:smrt_ledger/ui/commands.dart';
import 'package:smrt_ledger/ui/screens/app_shell.dart';
import 'package:smrt_ledger/ui/sheets/entry_detail_sheet.dart';
import 'package:smrt_ledger/ui/sheets/party_form_sheet.dart';
import 'package:smrt_ledger/ui/widgets/common_widgets.dart';

import 'support/app_harness.dart';

void main() {
  Future<LedgerController> book({bool gst = false}) async {
    useTempDocuments();
    return openTestApp(openingCash: const Money.rupees(50000), gstEnabled: gst);
  }

  group('parts of the app', () {
    test('staff are hidden at first; the counter needs bills and items; the choice is kept', () async {
      final ctrl = await book();
      expect([for (final p in AppPart.values) if (ctrl.shows(p)) p], AppPart.values.where((p) => p != AppPart.staff));
      List<String> names() => [for (final c in appCommands(ctrl, onOpen: (_) {})) c.title];
      expect(names(), isNot(contains('Payslips')));
      await ctrl.setShown(AppPart.staff, true);
      await ctrl.setShown(AppPart.items, false);
      expect((ctrl.shows(AppPart.staff), ctrl.shows(AppPart.counter), ctrl.shows(AppPart.bills)), (true, false, true));
      expect(names(), allOf(contains('Payslips'), isNot(contains('New item'))));
      final file = ctrl.activeVaultRef!;
      await ctrl.lockVault();
      await ctrl.unlockVault(file, kTestPassword);
      expect((ctrl.shows(AppPart.staff), ctrl.shows(AppPart.items)), (true, false));
      await actAs(ctrl, ProfileRole.staff);
      await expectLater(ctrl.setShown(AppPart.items, true), throwsA(isA<PermissionDeniedException>()));
    });

    testWidgets('without bills the phone shows reports instead, and nothing leads to a bill', (tester) async {
      tester.view.physicalSize = const Size(400, 860);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final ctrl = (await tester.runAsync(book))!;
      await tester.runAsync(() => ctrl.setShown(AppPart.bills, false));
      await tester.pumpWidget(SmrtLedgerApp(controller: ctrl));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Bills'), findsNothing);
      expect(find.textContaining('Sale bill'), findsNothing);
      await tester.tap(find.text('Reports').last);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });

  group('own fields', () {
    test('are kept with parties and items, found by search, and follow a merge', () async {
      final ctrl = await book();
      final licence = await ctrl.saveCustomField(const CustomField(record: RecordKind.party, name: 'Drug licence', isOnPaper: true));
      final since = await ctrl.saveCustomField(const CustomField(record: RecordKind.party, name: 'Customer since', kind: FieldKind.date));
      final rack = await ctrl.saveCustomField(const CustomField(record: RecordKind.item, name: 'Rack', kind: FieldKind.choice, choices: ['A1', ' ', 'B2']));
      final a = await ctrl.saveParty(name: 'Asha', ownFields: {licence: ' MH-991 ', since: '2024-04-01'});
      final b = await ctrl.saveParty(name: 'Asha Medical', ownFields: {licence: ''});
      final item = await ctrl.saveItem(const Item(name: 'Soap'), ownFields: {rack: 'A1'});
      expect([for (final (f, v) in ctrl.customTexts(RecordKind.party, a)) (f.name, v)], [('Drug licence', 'MH-991'), ('Customer since', '01 Apr 2024')]);
      expect(ctrl.customTexts(RecordKind.party, b), isEmpty);
      expect(ctrl.customTexts(RecordKind.item, item).single.$2, 'A1');
      expect(ctrl.find('mh-991').parties.map((p) => p.party.name), ['Asha']);

      await ctrl.mergeParties(sourcePartyId: a, targetPartyId: b);
      expect(ctrl.customTexts(RecordKind.party, b).first.$2, 'MH-991');
      await ctrl.saveParty(id: b, name: 'Asha Medical', ownFields: {licence: ''});
      expect(ctrl.customTexts(RecordKind.party, b).single.$1.name, 'Customer since');
    });

    test('two with one name, a list without choices and a changed kind are refused', () async {
      final ctrl = await book();
      final id = await ctrl.saveCustomField(const CustomField(record: RecordKind.party, name: 'Route'));
      Future<void> refused(CustomField f) => expectLater(ctrl.saveCustomField(f), throwsA(isA<FinancialIntegrityException>()));
      await refused(const CustomField(record: RecordKind.party, name: ' route '));
      await refused(const CustomField(record: RecordKind.party, name: ''));
      await refused(const CustomField(record: RecordKind.item, name: 'Size', kind: FieldKind.choice, choices: ['S']));
      await ctrl.saveCustomField(const CustomField(record: RecordKind.item, name: 'Route'));
      await ctrl.saveParty(name: 'Asha', ownFields: {id: 'North'});
      await refused(CustomField(id: id, record: RecordKind.party, name: 'Route', kind: FieldKind.number));
      await ctrl.saveCustomField(CustomField(id: id, record: RecordKind.party, name: 'Round', isArchived: true));
      expect(ctrl.customFields(RecordKind.party), isEmpty);
      expect(ctrl.customFields(RecordKind.party, includeArchived: true).single.name, 'Round');
    });
  });

  testWidgets('a business starts with a name, a state and a password, and the rest can wait', (tester) async {
    useTempDocuments();
    tester.view.physicalSize = const Size(420, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final ctrl = LedgerController();
    addTearDown(() => ctrl.lockVault(silent: true));
    await tester.pumpWidget(SmrtLedgerApp(controller: ctrl));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('New business').last);
    await tester.tap(find.text('New business').last);
    await tester.pumpAndSettle();
    Future<void> type(String label, String text) async {
      await tester.ensureVisible(find.widgetWithText(TextField, label));
      await tester.enterText(find.widgetWithText(TextField, label), text);
    }

    Future<void> create() async {
      await tester.ensureVisible(find.text('Create business'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Create business'));
    }

    await type('Business / Shop Name *', 'Asha Kirana');
    await create();
    await tester.pumpAndSettle();
    expect(find.text('Select state'), findsOneWidget);
    expect(ctrl.isUnlocked, isFalse);
    await tester.ensureVisible(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Himachal').last);
    await tester.pumpAndSettle();
    // Less asked at once, but nothing is gone.
    expect(find.text('Opening Cash (₹)'), findsNothing);
    await tester.ensureVisible(find.text('More details, now or later in Settings'));
    await tester.tap(find.text('More details, now or later in Settings'));
    await tester.pumpAndSettle();
    await type('Opening Cash (₹)', '5000');
    await type('Password *', kTestPassword);
    await type('Confirm Password *', kTestPassword);
    await tester.ensureVisible(find.byType(CheckboxListTile));
    await tester.tap(find.byType(CheckboxListTile));
    await tester.pumpAndSettle();
    await create();
    await pumpUntil(tester, () => ctrl.isUnlocked && find.text('Save Your 24-Word Recovery Key').evaluate().isNotEmpty);
    expect(ctrl.profile.businessName, 'Asha Kirana');
    expect(ctrl.accounts.map((a) => a.openingBalance), contains(const Money.rupees(5000)));
  });

  testWidgets('a GSTIN with a typing mistake is pointed out, and can still be saved', (tester) async {
    tester.view.physicalSize = const Size(420, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final ctrl = (await tester.runAsync(() => book(gst: true)))!;
    final id = (await tester.runAsync(() => ctrl.saveParty(name: 'Asha Stores', gstin: '27AAPFU0939F1ZV', stateCode: '27')))!;
    await tester.pumpWidget(SmrtLedgerApp(controller: ctrl));
    await tester.pump(const Duration(milliseconds: 400));
    unawaited(showSmrtSheet<void>(
      context: tester.element(find.byType(AppShell)),
      builder: (_) => PartyFormSheet(existing: ctrl.parties.firstWhere((p) => p.party.id == id).party),
    ));
    await tester.pumpAndSettle();
    const warning = 'The last character does not fit. Look for a typing mistake.';
    final box = find.widgetWithText(TextField, 'GSTIN');
    await tester.ensureVisible(box);
    expect(find.text(warning), findsNothing);
    await tester.enterText(box, '27AAPFU0939F1ZA');
    await tester.pumpAndSettle();
    expect(find.text(warning), findsOneWidget);
    await tester.tap(find.byType(FilledButton).last);
    await pumpUntil(tester, () => find.byType(PartyFormSheet).evaluate().isEmpty);
    expect(ctrl.parties.firstWhere((p) => p.party.id == id).party.gstin, '27AAPFU0939F1ZA');
  });

  testWidgets('a person is added, marked, paid and gets a payslip', (tester) async {
    tester.view.physicalSize = const Size(420, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final ctrl = (await tester.runAsync(book))!;
    await tester.runAsync(() => ctrl.setShown(AppPart.staff, true));
    await tester.pumpWidget(SmrtLedgerApp(controller: ctrl));
    await tester.pump(const Duration(milliseconds: 400));
    Future<void> tap(String text) async {
      await tester.ensureVisible(find.text(text).last);
      await tester.pumpAndSettle();
      await tester.tap(find.text(text).last);
      await tester.pumpAndSettle();
    }

    await tap('More');
    await tap('Staff and pay');
    await tap('Add a person');
    await tester.enterText(find.widgetWithText(TextField, 'Name *'), 'Raju');
    await tester.enterText(find.widgetWithText(TextField, 'Basic pay for a month *'), '20000');
    await tester.pump();
    await tester.tap(find.text('Save'));
    await pumpUntil(tester, () => ctrl.staff.length == 1 && find.text('Name *').evaluate().isEmpty);
    final raju = ctrl.staff.single.id;
    expect(find.text('Raju'), findsOneWidget);

    await tap('Attendance');
    await tester.tap(find.widgetWithText(ChoiceChip, AttendanceMark.present.label));
    await pumpUntil(tester, () => ctrl.attendance(DateTime.now())[raju]?.length == 1);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Close').last);
    await tester.pumpAndSettle();

    await tap('Raju');
    await tap('Give an advance');
    await tester.enterText(find.widgetWithText(TextField, 'Amount').last, '3000');
    await tester.pump();
    await tester.tap(find.textContaining('Save ₹'));
    await pumpUntil(tester, () => ctrl.staff.single.owed == const Money.rupees(-3000) && find.text('Advance to Raju').evaluate().isEmpty);
    await tester.pumpAndSettle();
    expect(find.text('Advance to settle'), findsOneWidget);

    await tap('Payslips');
    // Early in a month the page opens on the month before, and Raju joined today.
    if (find.textContaining('Make 1 payslip').evaluate().isEmpty) {
      await tester.tap(find.byTooltip('Month after'));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.textContaining('Make 1 payslip'));
    await pumpUntil(tester, () => ctrl.payslips().length == 1 && find.text('Made').evaluate().isNotEmpty && ctrl.saveStatus == VaultSaveStatus.saved);
    await tester.pumpAndSettle();
    await tap('Raju');
    expect(find.text('Costs you in all'), findsNothing);
    expect(find.text('Days paid'), findsOneWidget);
    expect(ctrl.staff.single.owed, ctrl.payslips().single.net - const Money.rupees(3000));
    expect(ctrl.accounts.where((a) => a.accountType == AccountType.cash).single.currentBalance, const Money.rupees(47000));
  });

  testWidgets('what went to the Recycle Bin comes back with Undo', (tester) async {
    final ctrl = (await tester.runAsync(book))!;
    final id = (await tester.runAsync(() => ctrl.addLedgerEntry(voucherType: VoucherType.cashOut, amount: const Money.rupees(120), narration: 'tea')))!;
    await tester.pumpWidget(SmrtLedgerApp(controller: ctrl));
    await tester.pumpAndSettle();
    final context = tester.element(find.byType(AppShell));
    final entry = ctrl.recentEntries.firstWhere((e) => e.id == id);
    unawaited(showSmrtSheet<void>(context: context, builder: (_) => EntryDetailSheet(entry: entry)));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Recycle Bin').last);
    await tester.tap(find.text('Recycle Bin').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Move to Bin'));
    await pumpUntil(tester, () => ctrl.recycleBin.length == 1 && find.text('Undo').evaluate().isNotEmpty);
    await tester.tap(find.text('Undo'));
    await pumpUntil(tester, () => ctrl.recycleBin.isEmpty);
    expect(ctrl.recentEntries.map((e) => e.id), contains(id));
  });
}
