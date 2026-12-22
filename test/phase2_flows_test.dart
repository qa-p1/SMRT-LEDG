import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:smrt_ledger/core/constants/accounting_constants.dart';
import 'package:smrt_ledger/core/crypto/smrt_vault_codec.dart';
import 'package:smrt_ledger/core/device/photos.dart';
import 'package:smrt_ledger/core/models/money.dart';
import 'package:smrt_ledger/core/services/vcf_contact_parser.dart';
import 'package:smrt_ledger/core/state/ledger_controller.dart';
import 'package:smrt_ledger/main.dart';
import 'package:smrt_ledger/ui/screens/app_shell.dart';
import 'package:smrt_ledger/ui/screens/collect_today_screen.dart';
import 'package:smrt_ledger/ui/screens/party_detail_screen.dart';
import 'package:smrt_ledger/ui/sheets/contact_import_sheet.dart';
import 'package:smrt_ledger/ui/sheets/profiles_and_branches_sheets.dart';
import 'package:smrt_ledger/ui/sheets/quick_entry_sheet.dart';
import 'package:smrt_ledger/ui/sheets/recurring_sheets.dart';
import 'package:smrt_ledger/ui/sheets/vault_security_sheets.dart';
import 'package:smrt_ledger/ui/widgets/common_widgets.dart';
import 'package:smrt_ledger/ui/widgets/party_picker.dart';

import 'support/app_harness.dart';

/// Phase 2 used the way a person uses it: every step here is a tap or typing on the real app.
void main() {
  setUp(useTempDocuments);

  late LedgerController ctrl;
  late String asha;
  Money rs(int rupees) => Money.rupees(rupees);
  Money balance(String party) => ctrl.getPartySummary(party)!.netBalance;
  DateTime ago(int days) => DateTime.now().subtract(Duration(days: days));

  /// The app on an iPhone-sized screen, unlocked, with one party who owes ₹1,000, 20 days late.
  Future<void> openApp(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 844);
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
        gstEnabled: false,
        openingCash: rs(5000),
        kdfParams: Argon2Params.testFast,
      );
      asha = await ctrl.saveParty(name: 'Asha', phone: '98200 12345', areaRoute: 'Market Road');
      await ctrl.addLedgerEntry(
        voucherType: VoucherType.youGave,
        partyId: asha,
        amount: rs(1000),
        entryDate: ago(30),
        dueDate: ago(20),
      );
    });
    await tester.pumpAndSettle();
  }

  Future<void> show(WidgetTester tester, Widget sheet) async {
    unawaited(showSmrtSheet<void>(
      context: tester.element(find.byType(AppShell)),
      builder: (_) => sheet,
    ));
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
    // Not pumpAndSettle yet: that would only wait in pretend time, and the file is really written.
    var quiet = 0;
    await pumpUntil(tester, () {
      quiet = done() && ctrl.saveStatus == VaultSaveStatus.saved ? quiet + 1 : 0;
      return quiet > 10;
    });
    await tester.pumpAndSettle();
  }

  Future<void> openPartyMenu(WidgetTester tester, String item) async {
    await tester.tap(find.bySubtype<PopupMenuButton<String>>().last);
    await tester.pumpAndSettle();
    await tester.tap(find.text(item).last);
    await tester.pumpAndSettle();
  }

  group('Adding an entry', () {
    testWidgets('goods on credit, by quantity and rate', (tester) async {
      await openApp(tester);
      await show(
        tester,
        QuickEntrySheet(initialType: VoucherType.youGave, preselectedPartyId: asha),
      );
      await tapText(tester, 'Goods or service');
      await tapText(tester, 'Use quantity × rate');
      await tester.enterText(field('Quantity'), '2.5');
      await tester.enterText(field('Rate'), '80');
      await tester.enterText(field('Note'), 'Rice');
      await tester.pumpAndSettle();
      await tapAndWait(tester, find.text('Save').last, () => balance(asha) == rs(1200));

      final e = ctrl.recentEntries.firstWhere((e) => e.narration == 'Rice');
      expect(e.quantity!.milli, 2500);
      expect(e.paymentMode, PaymentMode.credit);
      expect(find.byType(QuickEntrySheet), findsNothing, reason: 'the sheet closes after saving');
    });

    testWidgets('money received, part cash and part UPI', (tester) async {
      await openApp(tester);
      await tester.runAsync(
        () => ctrl.savePaymentAccount(name: 'Shop UPI', accountType: AccountType.upi),
      );
      await tester.pumpAndSettle();
      await show(
        tester,
        QuickEntrySheet(
          initialType: VoucherType.youGot,
          preselectedPartyId: asha,
          prefillAmount: rs(900),
        ),
      );
      await tapText(tester, 'Split, for example part cash, part UPI');
      final parts = find.descendant(
        of: find.byType(QuickEntrySheet),
        matching: find.widgetWithText(TextField, 'Amount'),
      );
      expect(parts, findsNWidgets(2));
      await tester.enterText(parts.at(0), '600');
      await tester.enterText(parts.at(1), '100');
      await tester.pumpAndSettle();
      expect(find.textContaining('200'), findsWidgets, reason: 'says what is still to be divided');
      await tapText(tester, 'Save');
      expect(balance(asha), rs(1000), reason: 'parts that do not add up are not saved');

      await tester.enterText(parts.at(1), '300');
      await tester.pumpAndSettle();
      await tapAndWait(tester, find.text('Save').last, () => balance(asha) == rs(100));
      final e = ctrl.recentEntries.firstWhere((e) => e.voucherType == VoucherType.youGot);
      expect(ctrl.getSplitPaymentParts(e.id).map((p) => p.amount), [rs(600), rs(300)]);
    });

    testWidgets('with a photo of the bill', (tester) async {
      await openApp(tester);
      final before = Photos.pick;
      addTearDown(() => Photos.pick = before);
      Photos.pick = (_) async => img.encodePng(img.Image(width: 30, height: 40));
      await show(
        tester,
        QuickEntrySheet(
          initialType: VoucherType.youGave,
          preselectedPartyId: asha,
          prefillAmount: rs(50),
        ),
      );
      await tapText(tester, 'More options');
      await tapText(tester, 'Photo');
      await tapText(tester, 'Take a photo');
      await pumpUntil(tester, () => find.textContaining('.jpg').evaluate().isNotEmpty);
      await tapAndWait(tester, find.text('Save').last, () => balance(asha) == rs(1050));
      await pumpUntil(tester, () => ctrl.recentEntries.any((e) => e.attachmentCount == 1));
    });

    testWidgets('a new party can be added while adding the entry', (tester) async {
      await openApp(tester);
      await show(tester, const QuickEntrySheet(initialType: VoucherType.youGave));
      await tester.tap(find.byType(PartyPickerField));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, 'Bina');
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('Bina').last);
      await tester.pumpAndSettle();
      await tapAndWait(
        tester,
        find.text('Add party'),
        () => ctrl.parties.any((p) => p.party.name == 'Bina'),
      );
      expect(find.byType(QuickEntrySheet), findsOneWidget);
      expect(find.text('Bina'), findsWidgets, reason: 'the new party is chosen');
    });
  });

  group('Collecting', () {
    testWidgets('Collect today lists who is late, and takes the payment', (tester) async {
      await openApp(tester);
      await show(tester, const CollectTodayScreen());
      expect(find.text('20 days late'), findsOneWidget);
      await tapText(tester, 'Got money');
      await tapAndWait(tester, find.text('Save').last, () => balance(asha).isZero);
      expect(find.text('Nobody owes you money'), findsOneWidget);
    });

    testWidgets('a promise to pay today is noted and comes up today', (tester) async {
      await openApp(tester);
      await show(tester, PartyDetailScreen(partyId: asha));
      await openPartyMenu(tester, 'Follow-ups and promises');
      await tapText(tester, 'Promise');
      await tester.enterText(field('Promised amount'), '400');
      await tapText(tester, 'Will pay on *');
      await tapText(tester, 'OK');
      await tester.enterText(field('What was said'), 'After the market');
      await tapAndWait(
        tester,
        find.widgetWithText(FilledButton, 'Save').last,
        () => ctrl.getPartyFollowups(asha).isNotEmpty,
      );
      expect(find.textContaining('Promised ₹400'), findsWidgets, reason: 'shown on the party');
      expect(ctrl.getCollectTodayList().single.isScheduledNow, isTrue);
    });

    testWidgets('interest is worked out, then added to what they owe', (tester) async {
      await openApp(tester);
      await show(tester, PartyDetailScreen(partyId: asha));
      await openPartyMenu(tester, 'Interest on late payment');
      await tester.enterText(field('Interest per year'), '36.5');
      await tester.enterText(field('Free days after due date'), '0');
      await tester.pumpAndSettle();
      // 1000 × 36.5% × 20 / 365
      await tapAndWait(
        tester,
        find.textContaining('to what they owe'),
        () => balance(asha) == rs(1020),
      );
    });

    testWidgets('a bad debt is written off', (tester) async {
      await openApp(tester);
      await show(tester, PartyDetailScreen(partyId: asha));
      await openPartyMenu(tester, 'Write off as bad debt');
      await tester.enterText(field('Reason'), 'Shop closed');
      await tester.pumpAndSettle();
      await tapAndWait(tester, find.text('Write off').last, () => balance(asha).isZero);
    });

    testWidgets('a reminder text can be edited and copied', (tester) async {
      await openApp(tester);
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform,
          (call) async {
        if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String;
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null));
      await show(tester, PaymentReminderSheet(partySummary: ctrl.getPartySummary(asha)!));
      await tester.enterText(find.byType(TextField).first, 'Asha, please pay by Friday.');
      await tester.pumpAndSettle();
      await tapText(tester, 'Copy');
      expect(copied, contains('please pay by Friday'));
    });
  });

  group('Parties', () {
    testWidgets('a duplicate is merged and archived, then brought back', (tester) async {
      await openApp(tester);
      late String twin;
      await tester.runAsync(() async {
        twin = await ctrl.saveParty(name: 'Asha Store', openingBalance: rs(500));
      });
      await tester.pumpAndSettle();
      await show(tester, PartyDetailScreen(partyId: asha));
      await openPartyMenu(tester, 'Merge a duplicate');
      await tapText(tester, 'Duplicate party');
      await tapText(tester, 'Asha Store');
      await tapText(tester, 'Merge');
      await tapAndWait(
        tester,
        find.widgetWithText(FilledButton, 'Merge').last,
        () => balance(asha) == rs(1500),
      );
      expect(ctrl.getPartySummary(twin)!.party.isArchived, isTrue);

      await show(tester, PartyDetailScreen(partyId: twin));
      await tester.tap(find.bySubtype<PopupMenuButton<String>>().last);
      await tester.pumpAndSettle();
      await tapAndWait(
        tester,
        find.text('Bring back from archive'),
        () => !ctrl.getPartySummary(twin)!.party.isArchived,
      );
    });

    testWidgets('contacts are added once, and one already in the khata is not', (tester) async {
      await openApp(tester);
      await show(
        tester,
        const ContactImportSheet(
          contacts: [
            ParsedContact(name: 'Asha Rao', primaryPhone: '+91 98200 12345'),
            ParsedContact(name: 'Gupta Stores', primaryPhone: '9820054321'),
          ],
        ),
      );
      await tapAndWait(
        tester,
        find.textContaining(RegExp(r'^Add \d')),
        () => ctrl.parties.any((p) => p.party.name == 'Gupta Stores'),
      );
      expect(ctrl.parties.length, 2);
    });
  });

  group('Recurring entries', () {
    testWidgets('made in the app, and added with one tap when due', (tester) async {
      await openApp(tester);
      await show(tester, RecurringRuleSheet(partyId: asha));
      await tester.enterText(field('Name *'), 'Milk');
      await tester.enterText(field('Amount *'), '60');
      await tester.pumpAndSettle();
      await tapAndWait(tester, find.text('Save').last, () => ctrl.recurringRules.isNotEmpty);
      expect(find.text('"Milk" is due'), findsOneWidget, reason: 'the home screen says so');
      final banner = find.ancestor(of: find.text('"Milk" is due'), matching: find.byType(SmrtSurface));
      await tapAndWait(
        tester,
        find.descendant(of: banner.first, matching: find.text('Add')),
        () => balance(asha) == rs(1060),
      );
      expect(find.text('"Milk" is due'), findsNothing);
    });
  });

  group('People', () {
    testWidgets('an owner sets a PIN and adds a helper with one', (tester) async {
      await openApp(tester);
      await show(tester, const ProfilesManagerSheet());
      await tapText(tester, 'Set my PIN');
      final pins = find.descendant(of: find.byType(ChangePinSheet), matching: find.byType(TextField));
      for (var i = 0; i < pins.evaluate().length; i++) {
        await tester.enterText(pins.at(i), '4321');
      }
      await tester.pumpAndSettle();
      await tapAndWait(tester, find.text('Save PIN'), () => ctrl.activeProfile!.hasPin);

      await tapText(tester, 'Add a person');
      await tester.enterText(field('Name *'), 'Ravi');
      await tester.enterText(field('PIN'), '1111');
      await tester.pumpAndSettle();
      await tapAndWait(tester, find.text('Save').last, () => ctrl.profiles.length == 2);
      final ravi = ctrl.profiles.firstWhere((p) => p.name == 'Ravi');
      expect(ravi.hasPin, isTrue);
      expect(ravi.isOwner, isFalse);
    });
  });

  testWidgets('switching business saves this one and asks for the password of the other',
      (tester) async {
    await openApp(tester);
    await tester.runAsync(() async {
      await ctrl.lockVault(silent: true);
      await ctrl.createNewVault(
        businessName: 'Rao Textiles',
        password: 'other-pass-2',
        stateCode: '27',
        gstEnabled: false,
        kdfParams: Argon2Params.testFast,
      );
    });
    await tester.pumpAndSettle();
    await tapText(tester, 'Rao Textiles');
    await tester.tap(find.text('Rao Traders').last);
    await pumpUntil(tester, () => find.byType(UnlockVaultSheet).evaluate().isNotEmpty);
    expect(ctrl.isUnlocked, isFalse);
    await tester.enterText(find.byType(TextField).last, kTestPassword);
    await tester.pump();
    await tester.tap(find.text('Unlock').last);
    await pumpUntil(tester, () => ctrl.isUnlocked && ctrl.profile.businessName == 'Rao Traders');
    expect(ctrl.parties.single.party.name, 'Asha');
  });
}
