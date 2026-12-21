import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smrt_ledger/core/constants/accounting_constants.dart';
import 'package:smrt_ledger/core/crypto/smrt_vault_codec.dart';
import 'package:smrt_ledger/core/models/money.dart';
import 'package:smrt_ledger/core/state/ledger_controller.dart';
import 'package:smrt_ledger/main.dart';
import 'package:smrt_ledger/ui/screens/profile_gate_screen.dart';

import 'support/app_harness.dart';

void main() {
  setUp(useTempDocuments);

  /// A file with an owner (PIN) and a staff member, just opened with the file password.
  Future<LedgerController> openedAgain(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    late LedgerController ctrl;
    await tester.runAsync(() async {
      ctrl = await openTestApp();
      await actAs(ctrl, ProfileRole.staff);
      final ref = ctrl.activeVaultRef!;
      await ctrl.lockVault();
      await ctrl.unlockVault(ref, kTestPassword);
    });
    await tester.pumpWidget(SmrtLedgerApp(controller: ctrl));
    return ctrl;
  }

  testWidgets('a file with profiles asks who is using it and checks the PIN', (tester) async {
    final ctrl = await openedAgain(tester);
    expect(find.text('Who is using this file?'), findsOneWidget);
    expect(find.text('Overview'), findsNothing);

    await tester.tap(find.text('Ravi'));
    await tester.pump();
    await tester.enterText(find.byType(TextField), '9999');
    await tester.tap(find.text('Continue'));
    await pumpUntil(tester, () => find.textContaining('Incorrect profile PIN').evaluate().isNotEmpty);
    expect(ctrl.needsProfileChoice, isTrue);

    await tester.enterText(find.byType(TextField), '1111');
    await tester.tap(find.text('Continue'));
    await pumpUntil(tester, () => find.text('Overview').evaluate().isNotEmpty);
    expect(ctrl.activeProfile!.name, 'Ravi');
    expect(tester.takeException(), isNull);
    await pumpUntil(tester, () => ctrl.saveStatus == VaultSaveStatus.saved && !ctrl.isSaving);
  });

  testWidgets('the file can be locked again from the profile screen', (tester) async {
    final ctrl = await openedAgain(tester);
    await tester.tap(find.text('Lock file'));
    await pumpUntil(tester, () => !ctrl.isUnlocked);
  });

  testWidgets('an owner who forgot the PIN sets a new one with the recovery key', (tester) async {
    tester.view.physicalSize = const Size(1200, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    late LedgerController ctrl;
    late String recovery;
    await tester.runAsync(() async {
      ctrl = LedgerController();
      recovery = (await ctrl.createNewVault(
        businessName: 'Rao Traders',
        password: kTestPassword,
        stateCode: '27',
        openingCash: Money.zero,
        kdfParams: Argon2Params.testFast,
      ));
      await ctrl.changeOwnPin(newPin: kOwnerPin);
      final ref = ctrl.activeVaultRef!;
      await ctrl.lockVault();
      await ctrl.unlockVault(ref, kTestPassword);
    });
    addTearDown(() => ctrl.lockVault(silent: true));
    await tester.pumpWidget(SmrtLedgerApp(controller: ctrl));

    await tester.tap(find.text('Forgot owner PIN?'));
    await tester.pump();
    await tester.enterText(find.widgetWithText(TextField, '24-word recovery key'), recovery);
    await tester.enterText(find.widgetWithText(TextField, 'New owner PIN'), '7777');
    await tester.tap(find.text('Set new PIN'));
    await pumpUntil(tester, () => find.byType(ResetOwnerPinSheet).evaluate().isEmpty);
    expect(find.text('Overview'), findsWidgets, reason: 'the owner is signed in straight away');
    expect(ctrl.isOwner, isTrue);
  });

  testWidgets('Switch profile hands over without closing the file', (tester) async {
    final ctrl = await openedAgain(tester);
    await tester.runAsync(() => actAsOwner(ctrl));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Switch profile'));
    await tester.pumpAndSettle();
    expect(find.text('Who is using this file?'), findsOneWidget);
    expect(ctrl.isUnlocked, isTrue);
  });

  testWidgets('locking closes an open sheet so nothing stays on screen', (tester) async {
    final ctrl = await openedAgain(tester);
    await tester.runAsync(() => actAsOwner(ctrl));
    await tester.pumpAndSettle();
    await tester.tap(find.text('New Ledger Entry').first);
    await tester.pumpAndSettle();
    expect(find.byType(Dialog).evaluate().length + find.byType(BottomSheet).evaluate().length, 1);
    await tester.runAsync(() => ctrl.lockVault());
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    expect(find.byType(BottomSheet), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
