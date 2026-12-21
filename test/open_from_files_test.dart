import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smrt_ledger/core/state/ledger_controller.dart';
import 'package:smrt_ledger/main.dart';

import 'support/app_harness.dart';

void main() {
  setUp(useTempDocuments);

  testWidgets('a file tapped in Files asks for its password, opens, and saves back to itself',
      (tester) async {
    final phone = FakePhoneFiles()..install();
    late LedgerController ctrl;
    await tester.runAsync(() async {
      final maker = await openTestApp();
      phone.files['shop'] = File(maker.activeVaultRef!.id).readAsBytesSync();
      await maker.lockVault();
      ctrl = await openTestApp();
    });
    await tester.pumpWidget(SmrtLedgerApp(controller: ctrl));
    await tester.pumpAndSettle();
    final before = phone.files['shop'];

    // Another file is open when the tap happens.
    phone.tappedFile = 'shop';
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      'com.smrtledger/portable_file',
      const StandardMethodCodec().encodeMethodCall(const MethodCall('fileOpened')),
      (_) {},
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open'));
    await pumpUntil(tester, () => find.text('Unlock Vault').evaluate().isNotEmpty);
    await tester.enterText(find.byType(TextField), kTestPassword);
    await tester.tap(find.text('Unlock Vault'));
    await pumpUntil(tester, () => ctrl.isUnlocked && !ctrl.isBusy);
    expect(ctrl.activeVaultRef!.fileName, 'shop.smrtledg');

    await tester.runAsync(() => ctrl.saveParty(name: 'Desai'));
    expect(ctrl.saveStatus, VaultSaveStatus.saved);
    expect(phone.files['shop'], isNot(before));
    expect(tester.takeException(), isNull);
  });
}
