import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:smrt_ledger/core/constants/accounting_constants.dart';
import 'package:smrt_ledger/core/crypto/smrt_vault_codec.dart';
import 'package:smrt_ledger/core/models/invoice.dart';
import 'package:smrt_ledger/core/models/money.dart';
import 'package:smrt_ledger/core/models/vault_entities.dart';
import 'package:smrt_ledger/core/state/ledger_controller.dart';

const kTestPassword = 'test-pass-1';
const kOwnerPin = '4321';

/// Points the app's documents folder at a fresh temp folder so tests use the real file store.
Directory useTempDocuments() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});
  final dir = Directory.systemTemp.createTempSync('smrt_ledger_test');
  binding.defaultBinaryMessenger.setMockMethodCallHandler(
    const MethodChannel('plugins.flutter.io/path_provider'),
    (call) async => dir.path,
  );
  addTearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });
  return dir;
}

/// A controller holding a real, saved, encrypted vault with the owner signed in.
Future<LedgerController> openTestApp({
  Money openingCash = Money.zero,
  bool gstEnabled = false,
}) async {
  final ctrl = LedgerController();
  addTearDown(() => ctrl.lockVault(silent: true));
  await ctrl.createNewVault(
    businessName: 'Rao Traders',
    password: kTestPassword,
    stateCode: '27',
    gstEnabled: gstEnabled,
    openingCash: openingCash,
    kdfParams: Argon2Params.testFast,
  );
  return ctrl;
}

/// Gives the owner a PIN, adds a profile and switches to it.
Future<VaultProfile> actAs(
  LedgerController ctrl,
  ProfileRole role, {
  ProfilePermissions? permissions,
  String name = 'Ravi',
}) async {
  if (!ctrl.activeProfile!.hasPin) await ctrl.changeOwnPin(newPin: kOwnerPin);
  final id = await ctrl.saveLocalProfile(
    name: name,
    role: role,
    pin: '1111',
    permissions: permissions,
  );
  final p = ctrl.profiles.firstWhere((p) => p.id == id);
  await ctrl.switchProfile(p, pin: '1111');
  return p;
}

Future<void> actAsOwner(LedgerController ctrl) => ctrl.switchProfile(
      ctrl.profiles.firstWhere((p) => p.isOwner),
      pin: kOwnerPin,
    );

InvoiceLineItem riceLine(Money price) => InvoiceLineItem.calculate(
      id: '',
      itemName: 'Rice',
      quantity: QtyMilli.one,
      unitPrice: price,
      gstRate: RateBps.zero,
      gstApplied: false,
      isInterstate: false,
      isTaxInclusive: false,
    );

/// Lets real work (encryption, file writes) started by a tap finish, then draws the result.
Future<void> pumpUntil(WidgetTester tester, bool Function() done) async {
  for (var i = 0; i < 200 && !done(); i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump();
  }
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump(const Duration(milliseconds: 400));
  expect(done(), isTrue, reason: 'timed out waiting for the app');
}
