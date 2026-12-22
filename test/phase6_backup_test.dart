import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:smrt_ledger/core/constants/accounting_constants.dart';
import 'package:smrt_ledger/core/crypto/smrt_vault_codec.dart';
import 'package:smrt_ledger/core/database/ledger_database.dart';
import 'package:smrt_ledger/core/models/money.dart';
import 'package:smrt_ledger/core/state/ledger_controller.dart';
import 'package:smrt_ledger/core/storage/backup_store.dart';
import 'package:smrt_ledger/core/storage/vault_file_store.dart';
import 'package:smrt_ledger/main.dart';

import 'support/app_harness.dart';

/// Copies the app makes by itself, and opening one of them (§4 Phase 6, §5 #9).
void main() {
  late Directory dir;
  setUp(() => dir = useTempDocuments());

  /// A file made on an earlier day, the way it lies on somebody's disk.
  Future<LedgerController> openOldFile() async {
    final path = p.join(dir.path, 'old.smrtledg');
    File('test/fixtures/v2_schema5.smrtledg').copySync(path);
    final ctrl = LedgerController();
    addTearDown(() => ctrl.lockVault(silent: true));
    await ctrl.unlockPickedExternalVault(
      picked: PickedVaultFile(fileName: 'old.smrtledg', localPath: path, canWriteOriginal: true, bytes: File(path).readAsBytesSync()),
      passwordOrRecoveryKey: 'fixture-pass',
    );
    return ctrl;
  }

  Future<void> change(LedgerController ctrl, [int rupees = 10]) =>
      ctrl.addLedgerEntry(voucherType: VoucherType.cashOut, amount: Money.rupees(rupees), category: 'General');

  group('Which backups stay', () {
    BackupFile at(DateTime t) => BackupFile(key: 'k', name: '$t', at: t, sizeBytes: 1, why: 'saves');
    test('the newest ones, and the last of each of the past seven days', () {
      const rules = BackupRules(keep: 3);
      final busyDay = [for (var h = 8; h < 20; h++) at(DateTime(2026, 12, 21, h))];
      final before = [for (var d = 11; d < 21; d++) ...[at(DateTime(2026, 12, d, 9)), at(DateTime(2026, 12, d, 18))]];
      final gone = rules.tooMany([...before, ...busyDay]).toSet();
      final left = [for (final b in [...before, ...busyDay]) if (!gone.contains(b)) b.at];
      expect(left, [
        for (var d = 15; d < 21; d++) DateTime(2026, 12, d, 18),
        DateTime(2026, 12, 21, 17), DateTime(2026, 12, 21, 18), DateTime(2026, 12, 21, 19), //
      ]);
    });
    test('nothing goes while there are few', () {
      expect(const BackupRules(keep: 5).tooMany([for (var i = 0; i < 5; i++) at(DateTime(2026, 1, 1, i))]), isEmpty);
    });
  });

  test('before the first change of a day the file is kept as it was, once', () async {
    final ctrl = await openOldFile();
    final asItWas = File(p.join(dir.path, 'old.smrtledg')).readAsBytesSync();
    expect(await ctrl.getBackups(), isEmpty, reason: 'only looking at a file makes no backup');
    await change(ctrl);
    await change(ctrl);
    final b = (await ctrl.getBackups()).single;
    expect(b.why, 'daily');
    expect(await BackupStore.read(b), asItWas);

    // The same after closing and opening on the same day.
    await ctrl.lockVault();
    await ctrl.unlockVault(ctrl.availableVaults.single, 'fixture-pass');
    await change(ctrl);
    expect(await ctrl.getBackups(), hasLength(1));
  });

  test('a backup every so many changes, encrypted, and only as many as wanted', () async {
    final ctrl = await openTestApp();
    await ctrl.setBackupRules(const BackupRules(everySaves: 2, keep: 3));
    for (var i = 0; i < 12; i++) {
      await change(ctrl, 1000 + i);
    }
    final all = await ctrl.getBackups();
    // A file made today has no state from before today. All six are from one day.
    expect(all.map((b) => b.why).toSet(), {'saves'});
    expect(all, hasLength(3));
    final bytes = await BackupStore.read(all.first);
    expect(SmrtVaultCodec.isSmrtVaultBytes(bytes), isTrue);
    expect(String.fromCharCodes(bytes), isNot(contains('Rao Traders')));
    expect((await SmrtVaultCodec.decrypt(fileBytes: bytes, passwordOrRecoveryKey: kTestPassword)).metadata.businessName, 'Rao Traders');
  });

  test('nothing the app writes to the disk can be read without the password', () async {
    final ctrl = await openTestApp(openingCash: const Money.rupees(123456));
    await ctrl.setBackupRules(const BackupRules(everySaves: 1, keep: 5));
    final p = await ctrl.saveParty(name: 'Meenakshi', phone: '9820098200');
    await ctrl.addLedgerEntry(voucherType: VoucherType.youGot, partyId: p, amount: const Money.rupees(777), category: 'General', narration: 'secret advance');
    await ctrl.backUpNow();
    void look() {
      final files = dir.listSync(recursive: true).whereType<File>().toList();
      expect(files.length, greaterThan(2));
      for (final f in files) {
        final raw = String.fromCharCodes(f.readAsBytesSync());
        for (final word in ['Meenakshi', '9820098200', 'secret advance', 'Rao Traders', 'SQLite format', kTestPassword]) {
          expect(raw.contains(word), isFalse, reason: '${f.path} shows "$word"');
        }
      }
    }

    look();
    await ctrl.lockVault();
    look();
  });

  test('a backup opens as a file of its own and replaces nothing', () async {
    final ctrl = await openTestApp(openingCash: const Money.rupees(5000));
    final original = ctrl.activeVaultRef!;
    await change(ctrl, 100);
    await ctrl.backUpNow();
    await change(ctrl, 4000);
    expect(ctrl.accounts.first.currentBalance, const Money.rupees(900));
    final newest = await VaultFileStore.readVaultBytes(original);

    final ref = await ctrl.restoreBackup((await ctrl.getBackups()).single);
    expect(ref.id, isNot(original.id));
    expect(ctrl.activeVaultRef!.id, original.id, reason: 'restoring alone changes nothing on screen');
    expect(await ctrl.openRestored(ref), isTrue);
    expect(ctrl.activeVaultRef!.id, ref.id);
    expect(ctrl.accounts.first.currentBalance, const Money.rupees(4900));
    await change(ctrl, 1);
    expect(await VaultFileStore.readVaultBytes(original), newest);

    await ctrl.lockVault();
    expect(ctrl.availableVaults.map((v) => v.id), containsAll([original.id, ref.id]));
  });

  test('a backup keeps the password it was made with', () async {
    final ctrl = await openTestApp();
    await ctrl.backUpNow();
    await ctrl.changeVaultPassword(currentPassword: kTestPassword, newPassword: 'another-pass-2');
    final ref = await ctrl.restoreBackup((await ctrl.getBackups()).single);
    await ctrl.lockVault();
    await expectLater(ctrl.unlockVault(ref, 'another-pass-2'), throwsA(isA<VaultCryptoException>()));
    await ctrl.unlockVault(ref, kTestPassword);
    expect(ctrl.isUnlocked, isTrue);
  });

  test('a backup that cannot be made does not stop saving, and is reported', () async {
    final ctrl = await openTestApp();
    await ctrl.setBackupRules(const BackupRules(everySaves: 1, keep: 3));
    File(p.join(dir.path, 'SMRT_Backups')).writeAsStringSync('in the way');
    await change(ctrl);
    expect(ctrl.saveStatus, VaultSaveStatus.saved);
    expect(ctrl.backupProblem, isNotNull);
  });

  test('only an owner sees, opens and deletes backups', () async {
    final ctrl = await openTestApp();
    await ctrl.backUpNow();
    final b = (await ctrl.getBackups()).single;
    await actAs(ctrl, ProfileRole.accountant);
    final denied = throwsA(isA<PermissionDeniedException>());
    await expectLater(ctrl.getBackups(), denied);
    await expectLater(ctrl.restoreBackup(b), denied);
    await expectLater(ctrl.deleteBackup(b), denied);
  });

  test('after two weeks without a copy elsewhere the first page says so', () async {
    final ctrl = await openTestApp();
    expect(ctrl.needsCopyElsewhere, isFalse, reason: 'a new file is not nagged about');
    final (real, sent) = (VaultFileStore.exportHandler, <String>[]);
    addTearDown(() => VaultFileStore.exportHandler = real);
    VaultFileStore.exportHandler = ({required fileName, required Uint8List bytes, required mimeType, subject, text, preferSaveDialog = false}) async {
      sent.add(fileName);
      return 'Saved $fileName';
    };
    await ctrl.backUpTo();
    expect(sent.single, matches(r'^\w+_\d{4}-\d\d-\d\d\.smrtledg$'));
    expect(ctrl.lastCopyTaken, isNotNull);
  });

  testWidgets('opening a backup from the settings', (tester) async {
    tester.view.physicalSize = const Size(390, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    late LedgerController ctrl;
    await tester.runAsync(() async {
      ctrl = await openTestApp(openingCash: const Money.rupees(5000));
      await ctrl.backUpNow();
      await change(ctrl, 4000);
    });
    final before = ctrl.activeVaultRef!.id;
    await tester.pumpWidget(SmrtLedgerApp(controller: ctrl));
    await tester.pumpAndSettle();
    await tester.tap(find.text('More'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Settings'));
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Backups'));
    await tester.tap(find.text('Backups'));
    await tester.pumpAndSettle();
    await pumpUntil(tester, () => find.text('Open').evaluate().isNotEmpty);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open it'));
    await pumpUntil(tester, () => ctrl.isUnlocked && ctrl.activeVaultRef!.id != before && !ctrl.isBusy);
    await tester.pumpAndSettle();
    expect(ctrl.accounts.first.currentBalance, const Money.rupees(5000));
    expect(find.text('Open it'), findsNothing);
    expect(find.text('Kept on this device'), findsNothing);
  });
}
