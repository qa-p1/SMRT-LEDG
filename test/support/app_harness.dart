import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:smrt_ledger/core/constants/accounting_constants.dart';
import 'package:smrt_ledger/core/crypto/smrt_vault_codec.dart';
import 'package:smrt_ledger/core/database/ledger_database.dart';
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
  addTearDown(() {
    // Whatever a test did, the app must not have made anything the health check would repair.
    final db = ctrl.databaseForTest;
    if (db != null) {
      expect([for (final f in db.checkHealth()) if (f.canRepair) '${f.title}: ${f.entries.map((e) => e.name)}'], isEmpty);
      expectTotalsAreRight(db);
    }
    return ctrl.lockVault(silent: true);
  });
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

/// The balances the app keeps ready must be what the entries add up to.
void expectTotalsAreRight(LedgerDatabase db) {
  List<String> all() => [
        for (final a in db.getChartOfAccounts(includeArchived: true)) '${a.code} ${a.currentBalance.paise}',
        for (final s in db.getPartySummaries(includeArchived: true))
          '${s.party.name} ${s.totalDebit.paise} ${s.totalCredit.paise} ${s.entryCount} ${s.lastEntryDate} ${s.oldestUnpaidDueDate} '
              '${s.overdueAmount.paise} ${s.party.updatedAt}',
      ];
  final kept = all();
  db.totals.forget();
  expect(kept, all(), reason: 'balances kept ready differ from the entries');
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
  // A test that ends while the app still saves would never finish: its clock stands still then.
  for (var i = 0; i < 300 && !(done() && LedgerController.runningSaves == 0); i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    // The test's own clock only goes on here, and a sheet needs it to close.
    await tester.pump(const Duration(milliseconds: 20));
  }
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump(const Duration(milliseconds: 400));
  expect(done(), isTrue, reason: 'timed out waiting for the app');
}

/// Stands in for the Files app, iCloud Drive or an Android document provider.
class FakePhoneFiles {
  final Map<String, Uint8List> files = {};
  bool readFails = false;
  bool writeFails = false;

  /// The app is killed after this many bytes of the next write.
  int? dieAfter;

  /// iOS hands out a new bookmark when a file is replaced.
  String? nextHandle;

  /// The file the user tapped in the Files app.
  String? tappedFile;

  void install() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('com.smrtledger/portable_file'), (call) async {
      final args = (call.arguments as Map?) ?? const {};
      final handle = args['handle'] as String?;
      switch (call.method) {
        case 'readFile':
          if (readFails) throw PlatformException(code: 'READ', message: 'provider offline');
          final bytes = files[handle];
          if (bytes == null) throw PlatformException(code: 'MISSING', message: 'no such file');
          return bytes;
        case 'takeOpenedFile':
          final tapped = tappedFile;
          tappedFile = null;
          if (tapped == null) return null;
          return {
            'handle': tapped,
            'stableId': tapped,
            'fileName': '$tapped.smrtledg',
            'canWrite': true,
            'bytes': files[tapped],
          };
        case 'writeFile':
          if (writeFails) throw PlatformException(code: 'WRITE', message: 'no space left');
          final bytes = args['bytes'] as Uint8List;
          final cut = dieAfter;
          if (cut != null) {
            files[handle!] = Uint8List.sublistView(bytes, 0, cut);
            dieAfter = null;
            throw PlatformException(code: 'WRITE', message: 'killed');
          }
          final to = nextHandle ?? handle!;
          files.remove(handle);
          files[to] = Uint8List.fromList(bytes);
          return {'handle': to};
      }
      return null;
    });
  }
}

