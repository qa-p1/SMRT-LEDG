import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:smrt_ledger/core/constants/accounting_constants.dart';
import 'package:smrt_ledger/core/crypto/smrt_vault_codec.dart';
import 'package:smrt_ledger/core/database/ledger_database.dart';
import 'package:smrt_ledger/core/device/device_key.dart';
import 'package:smrt_ledger/core/models/health.dart';
import 'package:smrt_ledger/core/models/item.dart';
import 'package:smrt_ledger/core/models/money.dart';
import 'package:smrt_ledger/core/state/ledger_controller.dart';
import 'package:smrt_ledger/core/storage/sqlite_engine.dart';
import 'package:smrt_ledger/main.dart';

import 'older_files_test.dart' show openFixture;
import 'support/app_harness.dart';

void main() {
  group('Health check', () {
    late LedgerDatabase db;
    late String party;
    setUp(() async {
      final session = await SmrtSqliteEngine.openEmpty();
      addTearDown(session.disposeAndWipe);
      db = LedgerDatabase(session.db)
        ..initializeNewVault(businessName: 'Asha', stateCode: '27', openingCashBalance: const Money.rupees(1000));
      party = db.saveParty(name: 'Ravi', openingBalance: const Money.rupees(100));
    });

    String gave(int rupees) => db.addLedgerEntry(voucherType: VoucherType.youGave, partyId: party, amount: Money.rupees(rupees), paymentMode: PaymentMode.credit);
    HealthFinding only() => db.checkHealth().single;

    test('files of every earlier version have nothing wrong', () async {
      for (final v in ['v1_real', for (var i = 2; i <= 7; i++) 'v2_schema$i']) {
        final found = (await openFixture('$v.smrtledg')).checkHealth();
        // Bills that were purged leave their number behind.
        expect([for (final f in found) if (f.kind != HealthKind.numbers) f.title], isEmpty, reason: v);
      }
    });

    test('an entry that does not balance: the difference goes to suspense, with a history', () {
      final id = gave(500);
      db.db.execute('UPDATE journal_lines SET credit_paise = 45000 WHERE voucher_id = ? AND credit_paise > 0;', [id]);
      expect(only().kind, HealthKind.unbalanced);
      expect(only().entries.single.id, id);
      db.repairHealth({HealthKind.unbalanced});
      expect(db.checkHealth(), isEmpty);
      expect(db.getTrialBalance().isBalanced, isTrue);
      expect(db.getChartOfAccounts().firstWhere((a) => a.code == SystemAccountCodes.suspense).currentBalance, const Money.rupees(50));
      expect(db.getEntityVersions('voucher', id).first.reason, contains('Suspense'));
    });

    test('an entry without lines cannot be guessed and is left to the person', () {
      final id = gave(500);
      db.db.execute('DELETE FROM journal_lines WHERE voucher_id = ?;', [id]);
      expect(only().canRepair, isFalse);
      expect(only().entries.single.id, id);
    });

    test('lines of an entry that is gone, an amount, an opening balance', () {
      final id = gave(500);
      db.db
        ..execute('PRAGMA foreign_keys = OFF;')
        ..execute(
          "INSERT INTO journal_lines (id, voucher_id, account_id, debit_paise, credit_paise, narration) SELECT 'x', 'gone', id, 700, 0, '' FROM accounts LIMIT 1;",
        )
        ..execute('PRAGMA foreign_keys = ON;')
        ..execute('UPDATE vouchers SET debit_paise = 1, amount_paise = 1 WHERE id = ?;', [id])
        ..execute('UPDATE parties SET opening_balance_paise = 7;');
      expect(db.checkHealth().map((f) => f.kind), [HealthKind.links, HealthKind.entryTotals, HealthKind.openings]);
      db.repairHealth(HealthKind.values.toSet());
      expect(db.checkHealth(), isEmpty);
      expect(db.getEntries().firstWhere((e) => e.id == id).amount, const Money.rupees(500));
      expect(db.getPartySummary(party)!.party.openingBalance, const Money.rupees(100));
      expect(db.getPartySummary(party)!.netBalance, const Money.rupees(600));
      expect(db.getAuditLogs().any((a) => a.eventType == 'REPAIRED' && a.summary.contains('belonged to no entry')), isTrue);
    });

    test('a repair does not touch a locked period', () {
      final id = gave(500);
      db.db.execute('UPDATE journal_lines SET credit_paise = 1 WHERE voucher_id = ? AND credit_paise > 0;', [id]);
      db.lockPeriodUntil(DateTime.now());
      expect(() => db.repairHealth({HealthKind.unbalanced}), throwsA(isA<PeriodLockedException>()));
    });

    test('bills: a wrong paid amount and a missing number', () {
      final ids = [
        for (var i = 0; i < 3; i++) db.createInvoice(
            partyId: party, invoiceType: VoucherType.saleInvoice, invoiceDate: DateTime(2026, 5, 1), placeOfSupplyCode: '27', gstApplied: false, isInterstate: false,
            items: [riceLine(const Money.rupees(100))], //
          ),
      ];
      expect(db.checkHealth(), isEmpty);
      db.db.execute("UPDATE invoices SET paid_paise = 10000, status = 'paid' WHERE id = ?;", [ids.last]);
      expect(only().kind, HealthKind.billsPaid);
      expect(db.getInvoiceById(ids.last)!.paidAmount, const Money.rupees(100), reason: 'only looking changes nothing');
      db.repairHealth({HealthKind.billsPaid});
      expect(db.checkHealth(), isEmpty);
      expect(db.getInvoiceById(ids.last)!.paidAmount, Money.zero);

      final entry = db.getInvoiceById(ids[1])!.ledgerEntryId!;
      db.deleteLedgerEntry(entry);
      expect(db.checkHealth(), isEmpty, reason: 'a number in the Recycle Bin is not lost');
      db.purgeFromRecycleBin(entry);
      expect(only().kind, HealthKind.numbers);
      expect(only().detail, contains('0002'));
    });

    test('stock below zero, a year typed wrong, a debt of nobody', () {
      final item = db.saveItem(const Item(name: 'Soap'));
      final id = gave(5);
      final other = gave(6);
      db.db
        ..execute("INSERT INTO stock_moves (id, seq, item_id, godown_id, day, kind, qty_milli) SELECT 'm', 1, ?, id, '2026-04-01', 'sale', -2000 FROM godowns LIMIT 1;", [item])
        ..execute("UPDATE vouchers SET entry_date = '1026-04-01T00:00:00' WHERE id = ?;", [id])
        ..execute('UPDATE journal_lines SET party_id = NULL WHERE voucher_id = ?;', [other]);
      expect(db.checkHealth().map((f) => f.kind), [HealthKind.withoutParty, HealthKind.stock, HealthKind.dates]);
    });
  });

  testWidgets('the page: what is wrong, the repair, and then all is well', (tester) async {
    tester.view.physicalSize = const Size(390, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    useTempDocuments();
    late LedgerController ctrl;
    await tester.runAsync(() async {
      ctrl = await openTestApp(openingCash: const Money.rupees(10));
      final p = await ctrl.saveParty(name: 'Ravi');
      await ctrl.addLedgerEntry(voucherType: VoucherType.youGave, partyId: p, amount: const Money.rupees(5), paymentMode: PaymentMode.credit, category: 'General');
    });
    ctrl.databaseForTest!.db.execute('UPDATE journal_lines SET credit_paise = 400 WHERE credit_paise = 500;');
    await tester.pumpWidget(SmrtLedgerApp(controller: ctrl));
    await tester.pumpAndSettle();
    for (final step in ['More', 'Settings', 'Health check']) {
      await tester.ensureVisible(find.text(step));
      await tester.tap(find.text(step));
      await tester.pumpAndSettle();
    }
    expect(find.text('1 entry does not balance'), findsOneWidget);
    await tester.tap(find.text('Repair'));
    await pumpUntil(tester, () => find.text('Everything in this file adds up.').evaluate().isNotEmpty);
    late List<String> why;
    await tester.runAsync(() async => why = [for (final b in await ctrl.getBackups()) b.why]);
    expect(why, ['fix']);
    await tester.pump(const Duration(seconds: 6));
  });

  group('Opening with the lock of the device', () {
    /// Stands in for the Keychain and Keystore.
    late Map<String, Uint8List> kept;
    late String? answer;
    setUp(() {
      useTempDocuments();
      kept = {};
      answer = 'yes';
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('com.smrtledger/phone_tools'),
        (call) async {
          final id = (call.arguments as Map?)?['id'] as String?;
          switch (call.method) {
            case 'deviceLock':
              return 'Face ID';
            case 'saveKey':
              if (answer == null) return null;
              kept[id!] = Uint8List.fromList((call.arguments as Map)['key'] as Uint8List);
              return true;
            case 'readKey':
              if (answer == null) return null;
              final key = kept[id];
              if (key == null) throw PlatformException(code: 'GONE', message: 'The key is not on this device any more.');
              return key;
            case 'deleteKey':
              kept.remove(id);
          }
          return null;
        },
      );
    });

    test('off at first; on, it opens the file without the password, until two weeks have passed', () async {
      final ctrl = await openTestApp();
      final ref = ctrl.activeVaultRef!;
      expect(await ctrl.opensWithDevice(ref), isFalse);
      expect(await ctrl.turnOnDeviceOpening(), isTrue);
      await ctrl.saveParty(name: 'Ravi');
      await ctrl.lockVault();
      expect(await ctrl.opensWithDevice(ref), isTrue);

      answer = null;
      expect(await ctrl.openWithDevice(ref), isFalse, reason: 'the person closed the window');
      expect(ctrl.isUnlocked, isFalse);
      answer = 'yes';
      expect(await ctrl.openWithDevice(ref), isTrue);
      expect(ctrl.parties.single.party.name, 'Ravi');
      await ctrl.saveParty(name: 'Sita');
      await ctrl.lockVault();

      final prefs = await SharedPreferences.getInstance();
      final then = DateTime.now().subtract(const Duration(days: 15)).toIso8601String();
      final id = kept.keys.single;
      await prefs.setString('smrt_opens_with_device', '{"$id":"$then"}');
      expect(await ctrl.opensWithDevice(ref), isFalse);
      await ctrl.unlockVault(ref, kTestPassword);
      expect(await ctrl.opensWithDevice(ref), isTrue, reason: 'typing the password starts the two weeks again');
      expect(prefs.getString('smrt_opens_with_device'), isNot(contains(kTestPassword)));
    });

    test('a new password turns it off', () async {
      final ctrl = await openTestApp();
      await ctrl.turnOnDeviceOpening();
      await ctrl.changeVaultPassword(currentPassword: kTestPassword, newPassword: 'another-pass-2');
      expect(await ctrl.opensWithDevice(ctrl.activeVaultRef!), isFalse);
      expect(kept, isEmpty);
    });

    test('a key that is gone, or belongs to another file, is no way in', () async {
      final ctrl = await openTestApp();
      final ref = ctrl.activeVaultRef!;
      await ctrl.turnOnDeviceOpening();
      final id = kept.keys.single;
      await ctrl.lockVault();
      kept[id] = Uint8List(32);
      await expectLater(ctrl.openWithDevice(ref), throwsA(isA<VaultCryptoException>()));
      expect(ctrl.isUnlocked, isFalse);
      expect(await ctrl.opensWithDevice(ref), isFalse);

      await ctrl.unlockVault(ref, kTestPassword);
      await ctrl.turnOnDeviceOpening();
      await ctrl.lockVault();
      kept.clear();
      await expectLater(ctrl.openWithDevice(ref), throwsA(isA<DeviceKeyException>()));
      expect(await ctrl.opensWithDevice(ref), isFalse);
    });

    test('only an owner can turn it on', () async {
      final ctrl = await openTestApp();
      await actAs(ctrl, ProfileRole.accountant);
      await expectLater(ctrl.turnOnDeviceOpening(), throwsA(isA<PermissionDeniedException>()));
      expect(kept, isEmpty);
    });

    testWidgets('a tap on the file opens it', (tester) async {
      late LedgerController ctrl;
      await tester.runAsync(() async {
        ctrl = await openTestApp();
        await ctrl.turnOnDeviceOpening();
        await ctrl.lockVault();
      });
      await tester.pumpWidget(SmrtLedgerApp(controller: ctrl));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Rao Traders').first);
      await pumpUntil(tester, () => ctrl.isUnlocked && !ctrl.isBusy);
      expect(find.text('Password'), findsNothing);
    });

    testWidgets('a file that nobody uses locks itself', (tester) async {
      late LedgerController ctrl;
      await tester.runAsync(() async {
        ctrl = await openTestApp();
        await ctrl.setAutoLockMinutes(5);
      });
      await tester.pumpWidget(SmrtLedgerApp(controller: ctrl));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(minutes: 4));
      await tester.tapAt(const Offset(5, 5));
      await tester.pump(const Duration(minutes: 4));
      expect(ctrl.isUnlocked, isTrue, reason: 'a touch starts the time again');
      await tester.pump(const Duration(minutes: 2));
      await pumpUntil(tester, () => !ctrl.isUnlocked);
    });
  });
}
