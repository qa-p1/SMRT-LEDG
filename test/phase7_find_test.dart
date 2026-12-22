import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smrt_ledger/core/constants/accounting_constants.dart';
import 'package:smrt_ledger/core/models/bill_draft.dart';
import 'package:smrt_ledger/core/models/item.dart';
import 'package:smrt_ledger/core/models/money.dart';
import 'package:smrt_ledger/core/models/vault_entities.dart';
import 'package:smrt_ledger/core/state/ledger_controller.dart';
import 'package:smrt_ledger/core/utils/typed_date.dart';
import 'package:smrt_ledger/main.dart';
import 'package:smrt_ledger/ui/sheets/quick_entry_sheet.dart';

import 'support/app_harness.dart';

void main() {
  test('a typed date means what a person means by it', () {
    final today = DateTime(2026, 3, 10, 15, 30);
    DateTime? read(String t) => readTypedDate(t, today);
    expect(read(''), DateTime(2026, 3, 10));
    expect(read('5'), DateTime(2026, 3, 5));
    expect(read('15'), DateTime(2026, 2, 15), reason: 'the 15th of this month has not come yet');
    expect(read('31'), DateTime(2026, 1, 31), reason: 'February has no 31st');
    expect(read('5/4'), DateTime(2025, 4, 5));
    expect(read('29/2'), DateTime(2024, 2, 29));
    expect(read('5-4-26'), DateTime(2026, 4, 5));
    expect(read('05.04.2025'), DateTime(2025, 4, 5));
    expect(read('-1'), DateTime(2026, 3, 9));
    expect(read('+2'), DateTime(2026, 3, 12));
    for (final wrong in ['31/2/26', '0', '32', '5/13', 'abc', '5/4/203']) {
      expect(read(wrong), isNull, reason: wrong);
    }
  });

  Future<LedgerController> book() async {
    useTempDocuments();
    final ctrl = await openTestApp(openingCash: const Money.rupees(9000));
    final asha = await ctrl.saveParty(name: 'Asha Traders', phone: '9820011111', city: 'Pune');
    final bala = await ctrl.saveParty(name: 'Bala 100% Cotton');
    await ctrl.addLedgerEntry(voucherType: VoucherType.youGot, partyId: asha, amount: Money.parse('4500.50'), narration: 'advance for shutters');
    await ctrl.addLedgerEntry(voucherType: VoucherType.youGave, partyId: bala, amount: const Money.rupees(4600), paymentMode: PaymentMode.credit);
    await ctrl.addLedgerEntry(voucherType: VoucherType.cashOut, amount: const Money.rupees(120), narration: 'tea');
    await ctrl.saveItem(const Item(name: 'Shutter patti', salePrice: Money.rupees(300)));
    await ctrl.saveBill(BillDraft(
      type: VoucherType.saleInvoice, partyId: bala, date: DateTime.now(),
      lines: const [BillLine(name: 'Rice', rate: Money.rupees(4500))], //
    ));
    return ctrl;
  }

  group('finding', () {
    test('by amount, words, number, note and item, each word on its own', () async {
      final ctrl = await book();
      List<Money> entries(String t) => [for (final e in ctrl.find(t).entries) e.amount];
      expect(entries('4500'), [Money.parse('4500.50')]);
      expect(ctrl.find('4,500').bills.single.grandTotal, const Money.rupees(4500));
      expect(entries('4500.50'), [Money.parse('4500.50')]);
      expect(entries('4500.40'), isEmpty);
      expect(entries('asha 4500'), hasLength(1));
      expect(entries('bala 4500'), isEmpty);
      expect(entries('SHUTTERS'), hasLength(1));
      expect(ctrl.find('shutter').items.single.item.name, 'Shutter patti');
      expect(ctrl.find('rice').bills, hasLength(1));
      expect(ctrl.find('98200').parties.single.party.name, 'Asha Traders');
      expect(ctrl.find('100%').parties.single.party.name, 'Bala 100% Cotton');
      expect(entries('0%'), hasLength(1), reason: 'a % is a letter, not "anything"');
      expect(ctrl.find('zzz').isEmpty, isTrue);
    });

    test('shows a limited profile only what it may see', () async {
      final ctrl = await book();
      final asha = ctrl.parties.firstWhere((s) => s.party.name == 'Asha Traders').party.id;
      await actAs(ctrl, ProfileRole.staff, permissions: ProfilePermissions(canCreate: true, restrictedPartyIds: [asha]));
      final f = ctrl.find('4500');
      expect(f.bills, isEmpty);
      expect(f.entries, hasLength(1));
      expect(ctrl.find('bala').isEmpty, isTrue);
    });

    test('favourites stay in the file, and what was opened is forgotten with it', () async {
      final ctrl = await book();
      final key = 'party:${ctrl.parties.first.party.id}';
      await ctrl.setFavourite(key, true);
      ctrl.noteOpenedRecord(key);
      final ref = ctrl.activeVaultRef!;
      await ctrl.lockVault();
      expect([...ctrl.favourites, ...ctrl.recents], isEmpty);
      await ctrl.unlockVault(ref, kTestPassword);
      expect(ctrl.favourites, [key]);
      await ctrl.setFavourite(key, false);
      expect(ctrl.favourites, isEmpty);
    });
  });

  group('on a computer', () {
    Future<LedgerController> start(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final ctrl = (await tester.runAsync(book))!;
      await tester.pumpWidget(SmrtLedgerApp(controller: ctrl));
      await tester.pump(const Duration(milliseconds: 400));
      return ctrl;
    }

    Future<void> press(WidgetTester tester, LogicalKeyboardKey key, {bool ctrl = false}) async {
      if (ctrl) await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(key);
      if (ctrl) await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
    }

    testWidgets('Ctrl+K, an amount and Enter open what was found', (tester) async {
      await start(tester);
      await press(tester, LogicalKeyboardKey.keyK, ctrl: true);
      await tester.enterText(find.byType(TextField).last, 'asha 4500');
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Entries'), findsOneWidget);
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(find.textContaining('advance for shutters'), findsWidgets);
    });

    testWidgets('a page or a task is found by other words, and the arrows choose', (tester) async {
      await start(tester);
      await press(tester, LogicalKeyboardKey.keyK, ctrl: true);
      await tester.enterText(find.byType(TextField).last, 'udhaar');
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Do or open'), findsOneWidget);
      expect(find.text('You gave'), findsWidgets);
      await tester.enterText(find.byType(TextField).last, 'balance');
      await tester.pump(const Duration(milliseconds: 200));
      await press(tester, LogicalKeyboardKey.arrowDown);
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(find.byTooltip('Make it a favourite'), findsOneWidget, reason: 'a report opened');
    });

    testWidgets('F5 is an expense, Ctrl+Enter saves it, Esc closes a page', (tester) async {
      final ctrl = await start(tester);
      final before = ctrl.recentEntries.length;
      await press(tester, LogicalKeyboardKey.f5);
      await tester.enterText(find.bySubtype<TextFormField>().first, '75');
      await press(tester, LogicalKeyboardKey.enter, ctrl: true);
      await pumpUntil(tester, () => find.byType(QuickEntrySheet).evaluate().isEmpty && ctrl.saveStatus == VaultSaveStatus.saved);
      expect(ctrl.recentEntries.length, before + 1);
      expect(ctrl.recentEntries.first.amount, const Money.rupees(75));
      expect(ctrl.recentEntries.first.voucherType, VoucherType.cashOut);

      await press(tester, LogicalKeyboardKey.keyE, ctrl: true);
      expect(find.text('Many entries'), findsOneWidget);
      await press(tester, LogicalKeyboardKey.escape);
      expect(find.text('Many entries'), findsNothing);
      await press(tester, LogicalKeyboardKey.f1);
      expect(find.text('Keyboard shortcuts'), findsOneWidget);
    });

    testWidgets('many entries: only the keyboard, a new party, and one taken back', (tester) async {
      final ctrl = await start(tester);
      final before = ctrl.recentEntries.length;
      await press(tester, LogicalKeyboardKey.keyE, ctrl: true);
      Finder box(String label) => find.widgetWithText(TextField, label);
      Future<void> type(String label, String text) async {
        await tester.enterText(box(label), text);
        await tester.testTextInput.receiveAction(TextInputAction.next);
        await tester.pump();
      }

      await type('Day', '-1');
      await type('Kind', 'r');
      await type('Party', 'ash');
      await type('Amount', '250');
      await type('How', 'u');
      await tester.enterText(box('Note'), 'slip 12');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await pumpUntil(tester, () => find.textContaining('1 entry').evaluate().isNotEmpty && ctrl.saveStatus == VaultSaveStatus.saved);
      final e = ctrl.queryEntries(searchQuery: 'slip 12').single;
      final now = DateTime.now(), yesterday = DateTime(now.year, now.month, now.day - 1);
      expect((e.partyName, e.amount, e.paymentMode, e.voucherType), ('Asha Traders', const Money.rupees(250), PaymentMode.upi, VoucherType.youGot));
      expect(DateUtils.isSameDay(e.entryDate, yesterday), isTrue);

      // The day stays, and an unknown name is asked about.
      await type('Kind', 'G');
      await type('Party', 'Chitra');
      await type('Amount', '40');
      await tester.testTextInput.receiveAction(TextInputAction.next);
      await tester.pump();
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Add').last);
      await pumpUntil(tester, () => find.textContaining('2 entries').evaluate().isNotEmpty && ctrl.saveStatus == VaultSaveStatus.saved);
      expect(ctrl.parties.map((s) => s.party.name), contains('Chitra'));
      expect(ctrl.recentEntries.length, before + 2);

      await tester.tap(find.byTooltip('Take it out').first);
      await pumpUntil(tester, () => find.textContaining('1 entry').evaluate().isNotEmpty && ctrl.saveStatus == VaultSaveStatus.saved);
      expect(ctrl.recycleBin.single.amount, const Money.rupees(40));
    });
  });
}
