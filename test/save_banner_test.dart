import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smrt_ledger/core/state/ledger_controller.dart';
import 'package:smrt_ledger/main.dart';

import 'support/app_harness.dart';

void main() {
  setUp(useTempDocuments);

  Future<(LedgerController, Directory)> openOnPhone(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    late LedgerController ctrl;
    await tester.runAsync(() async => ctrl = await openTestApp());
    addTearDown(() => ctrl.lockVault(silent: true, discardUnsaved: true));
    await tester.pumpWidget(SmrtLedgerApp(controller: ctrl));
    return (ctrl, File(ctrl.activeVaultRef!.id).parent);
  }

  testWidgets('a failed save shows "Not saved" with try again and export', (tester) async {
    final (ctrl, folder) = await openOnPhone(tester);
    final file = File(ctrl.activeVaultRef!.id);
    final bytes = file.readAsBytesSync();
    // The folder goes away while the check before saving still finds the same file: the write fails.
    await tester.runAsync(() async {
      folder.deleteSync(recursive: true);
      await ctrl.saveParty(name: 'Desai');
      await ctrl.resolveConflictOverwrite();
    });
    await tester.pumpAndSettle();
    expect(ctrl.saveStatus, VaultSaveStatus.failed);
    expect(find.textContaining('Not saved'), findsWidgets);
    expect(find.text('Export a copy'), findsOneWidget);

    folder.createSync();
    file.writeAsBytesSync(bytes);
    await tester.tap(find.text('Try again'));
    await pumpUntil(tester, () => ctrl.saveStatus == VaultSaveStatus.saved && !ctrl.isSaving);
    expect(find.text('Try again'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a conflict offers all three choices on a phone', (tester) async {
    final (ctrl, _) = await openOnPhone(tester);
    final ref = ctrl.activeVaultRef!;
    await tester.runAsync(() async {
      final other = LedgerController();
      await other.unlockVault(ref, kTestPassword);
      await other.saveParty(name: 'Theirs');
      await other.lockVault();
      await ctrl.saveParty(name: 'Mine');
    });
    await tester.pumpAndSettle();
    expect(find.text('Save mine as a copy'), findsOneWidget);
    expect(find.text('Overwrite'), findsOneWidget);

    await tester.tap(find.text('Reload theirs'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open the other version'));
    await pumpUntil(tester, () => ctrl.saveStatus == VaultSaveStatus.saved && !ctrl.isBusy);
    expect(ctrl.parties.single.party.name, 'Theirs');
    expect(tester.takeException(), isNull);
  });
}
