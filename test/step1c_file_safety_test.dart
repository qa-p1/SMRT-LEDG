import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:smrt_ledger/core/models/money.dart';
import 'package:smrt_ledger/core/models/report_table.dart';
import 'package:smrt_ledger/core/state/ledger_controller.dart';
import 'package:smrt_ledger/core/storage/vault_file_store.dart';
import 'package:smrt_ledger/core/storage/vault_file_store_io.dart' as io_store;

import 'support/app_harness.dart';

void main() {
  test('the file is shown in its folder with the right program', () {
    expect(io_store.showInFolderCommand('macos', '/a/b.smrtledg').$2, ['-R', '/a/b.smrtledg']);
    expect(io_store.showInFolderCommand('windows', r'C:\a\b.smrtledg').$2, ['/select,', r'C:\a\b.smrtledg']);
    expect(io_store.showInFolderCommand('linux', '/a/b.smrtledg').$2, [p.dirname('/a/b.smrtledg')]);
  });

  late Directory docs;
  setUp(() => docs = useTempDocuments());

  Future<List<String>> partyNames(LedgerController ctrl) async =>
      [for (final s in ctrl.parties) s.party.name]..sort();

  /// Opens a file with a new controller, as after a restart.
  Future<LedgerController> openAgain(VaultFileRef ref) async {
    final ctrl = LedgerController();
    addTearDown(() => ctrl.lockVault(silent: true, discardUnsaved: true));
    final fresh = (await VaultFileStore.listLocalVaults()).firstWhere((r) => r.id == ref.id);
    await ctrl.unlockVault(fresh, kTestPassword);
    return ctrl;
  }

  group('Files on disk', () {
    test('a failed replace leaves the original file as it was', () async {
      final path = p.join(docs.path, 'shop.smrtledg');
      await io_store.atomicWriteFile(path, Uint8List.fromList([1, 2, 3]));
      await expectLater(
        IOOverrides.runZoned(
          () => io_store.atomicWriteFile(path, Uint8List.fromList([9, 9, 9])),
          createFile: (path) => path.endsWith('.tmp') ? _CannotBeRenamed(path) : _plainFile(path),
        ),
        throwsA(isA<FileSystemException>()),
      );
      expect(await File(path).readAsBytes(), [1, 2, 3]);
    });

    test('replaces an existing file and leaves no temporary files', () async {
      final path = p.join(docs.path, 'shop.smrtledg');
      await io_store.atomicWriteFile(path, Uint8List.fromList([1, 2, 3]));
      await io_store.atomicWriteFile(path, Uint8List.fromList([4, 5]));
      expect(await File(path).readAsBytes(), [4, 5]);
      expect(docs.listSync().map((e) => p.basename(e.path)), ['shop.smrtledg']);
    });

    test('a file lost by an interrupted save in an older version is recovered on open', () async {
      final ctrl = await openTestApp();
      await ctrl.saveParty(name: 'Desai');
      final ref = ctrl.activeVaultRef!;
      await ctrl.lockVault();
      // v0.1 on Windows deleted the original first. A crash there left only the temporary file.
      await File(ref.id).rename('${ref.id}.1700000000000000.tmp');

      final again = LedgerController();
      addTearDown(() => again.lockVault(silent: true));
      await again.unlockVault(ref, kTestPassword);
      expect(await partyNames(again), ['Desai']);
      expect(File(ref.id).existsSync(), isTrue);
    });

    test('a change with the same size and date is still noticed', () async {
      final ctrl = await openTestApp();
      final file = File(ctrl.activeVaultRef!.id);
      final stat = file.statSync();
      final bytes = file.readAsBytesSync();
      bytes[bytes.length - 1] ^= 1;
      file.writeAsBytesSync(bytes);
      file.setLastModifiedSync(stat.modified);

      await ctrl.saveParty(name: 'Desai');
      expect(ctrl.saveStatus, VaultSaveStatus.conflict);
      expect(file.readAsBytesSync(), bytes, reason: 'their version is not overwritten');
    });

    test('a file that was only touched, not changed, saves normally', () async {
      final ctrl = await openTestApp();
      File(ctrl.activeVaultRef!.id)
          .setLastModifiedSync(DateTime.now().subtract(const Duration(days: 1)));
      await ctrl.saveParty(name: 'Desai');
      expect(ctrl.saveStatus, VaultSaveStatus.saved);
    });

    test('a file that is gone is not quietly created again', () async {
      final ctrl = await openTestApp();
      final file = File(ctrl.activeVaultRef!.id)..deleteSync();
      await ctrl.saveParty(name: 'Desai');
      expect(ctrl.saveStatus, VaultSaveStatus.conflict);
      expect(ctrl.pendingConflict!.kind, VaultConflictKind.missing);
      expect(file.existsSync(), isFalse);

      await ctrl.resolveConflictOverwrite();
      expect(ctrl.saveStatus, VaultSaveStatus.saved);
      expect(file.existsSync(), isTrue);
    });

    test('opening a file to look at it does not change it', () async {
      final ctrl = await openTestApp();
      final ref = ctrl.activeVaultRef!;
      await ctrl.lockVault();
      final before = File(ref.id).readAsBytesSync();
      final again = await openAgain(ref);
      await again.lockVault();
      expect(File(ref.id).readAsBytesSync(), before);
    });
  });

  group('Saving', () {
    late FakePhoneFiles phone;

    /// A vault that lives in a phone's file provider and is opened from there.
    Future<(LedgerController, VaultFileRef)> openOnPhone() async {
      phone = FakePhoneFiles()..install();
      final maker = await openTestApp();
      await maker.saveParty(name: 'Asha');
      final bytes = File(maker.activeVaultRef!.id).readAsBytesSync();
      await maker.lockVault();
      phone.files['icloud-1'] = bytes;
      final ctrl = LedgerController();
      addTearDown(() => ctrl.lockVault(silent: true, discardUnsaved: true));
      await ctrl.unlockPickedExternalVault(
        picked: PickedVaultFile(
          fileName: 'shop.smrtledg',
          bytes: bytes,
          platformHandle: 'icloud-1',
          canWriteOriginal: true,
        ),
        passwordOrRecoveryKey: kTestPassword,
      );
      return (ctrl, ctrl.activeVaultRef!);
    }

    test('an edit is written to the original file on a phone', () async {
      final (ctrl, ref) = await openOnPhone();
      final before = phone.files['icloud-1'];
      phone.nextHandle = 'icloud-2';
      await ctrl.saveParty(name: 'Bina');
      expect(ctrl.saveStatus, VaultSaveStatus.saved);
      expect(phone.files.keys, ['icloud-2']);
      expect(phone.files['icloud-2'], isNot(before));

      // The new bookmark is remembered, so the file can be opened and saved again.
      phone.nextHandle = null;
      await ctrl.saveParty(name: 'Chetan');
      expect(ctrl.saveStatus, VaultSaveStatus.saved);
      await ctrl.lockVault();
      expect(await partyNames(await openAgain(ref)), ['Asha', 'Bina', 'Chetan']);
    });

    test('if the file cannot be checked for changes, the app asks instead of overwriting', () async {
      final (ctrl, _) = await openOnPhone();
      final before = phone.files['icloud-1'];
      phone.readFails = true;
      await ctrl.saveParty(name: 'Bina');
      expect(ctrl.saveStatus, VaultSaveStatus.conflict);
      expect(ctrl.pendingConflict!.kind, VaultConflictKind.cannotCheck);
      expect(phone.files['icloud-1'], before);

      phone.readFails = false;
      await ctrl.saveNow();
      expect(ctrl.saveStatus, VaultSaveStatus.saved, reason: 'it was not really a conflict');
    });

    test('a failed save says so, keeps the change, and can be tried again', () async {
      final (ctrl, _) = await openOnPhone();
      phone.writeFails = true;
      await ctrl.saveParty(name: 'Bina');
      expect(ctrl.saveStatus, VaultSaveStatus.failed);
      expect(ctrl.saveError, isNotEmpty);
      expect(ctrl.hasUnsavedChanges, isTrue);
      expect(await partyNames(ctrl), ['Asha', 'Bina']);

      phone.writeFails = false;
      await ctrl.saveNow();
      expect(ctrl.saveStatus, VaultSaveStatus.saved);
      expect(ctrl.hasUnsavedChanges, isFalse);
      expect(ctrl.saveError, isNull);
    });

    test('an app killed half way through writing loses nothing', () async {
      final (ctrl, ref) = await openOnPhone();
      phone.dieAfter = 200;
      await ctrl.saveParty(name: 'Bina');
      expect(phone.files['icloud-1']!.length, 200, reason: 'the original is now damaged');

      final again = await openAgain(ref);
      expect(await partyNames(again), ['Asha', 'Bina']);
      expect(again.saveStatus, VaultSaveStatus.saved);
      expect(phone.files['icloud-1']!.length, greaterThan(200), reason: 'and repaired');
    });

    test('locking after a failed save keeps the change for the next time', () async {
      final (ctrl, ref) = await openOnPhone();
      phone.writeFails = true;
      await ctrl.saveParty(name: 'Bina');
      expect(await ctrl.lockVault(), isTrue);
      expect(ctrl.isUnlocked, isFalse);
      final listed = (await VaultFileStore.listLocalVaults()).firstWhere((r) => r.id == ref.id);
      expect(listed.hasUnsavedCopy, isTrue);

      phone.writeFails = false;
      final again = await openAgain(ref);
      expect(await partyNames(again), ['Asha', 'Bina']);
      expect(again.saveStatus, VaultSaveStatus.saved);
      await again.lockVault();
      expect((await VaultFileStore.listLocalVaults()).any((r) => r.hasUnsavedCopy), isFalse);
    });

    test('locking is refused when the change cannot be kept anywhere', () async {
      final (ctrl, _) = await openOnPhone();
      phone.writeFails = true;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (call) async => throw PlatformException(code: 'no-storage'),
      );
      await ctrl.saveParty(name: 'Bina');
      expect(await ctrl.lockVault(), isFalse);
      expect(await partyNames(ctrl), ['Asha', 'Bina']);
      expect(await ctrl.lockVault(discardUnsaved: true), isTrue);
    });

    test('changed elsewhere while a change waited here: both versions can be kept', () async {
      final (ctrl, ref) = await openOnPhone();
      final original = phone.files['icloud-1']!;
      phone.writeFails = true;
      await ctrl.saveParty(name: 'Mine');
      await ctrl.lockVault();
      phone.writeFails = false;

      // Another device opens the original and adds a party.
      final otherPath = p.join(docs.path, 'other.smrtledg');
      File(otherPath).writeAsBytesSync(original);
      final other = LedgerController();
      addTearDown(() => other.lockVault(silent: true));
      await other.unlockPickedExternalVault(
        picked: PickedVaultFile(
          fileName: 'other.smrtledg',
          bytes: original,
          localPath: otherPath,
          canWriteOriginal: true,
        ),
        passwordOrRecoveryKey: kTestPassword,
      );
      await other.saveParty(name: 'Theirs');
      await other.lockVault();
      phone.files['icloud-1'] = File(otherPath).readAsBytesSync();

      final again = await openAgain(ref);
      expect(again.saveStatus, VaultSaveStatus.conflict);
      expect(await partyNames(again), ['Asha', 'Mine']);
      final copy = await again.resolveConflictSaveAsCopy();
      expect(again.saveStatus, VaultSaveStatus.saved);
      expect(copy.id, isNot(ref.id));
      await again.lockVault();
      expect(await partyNames(await openAgain(ref)), ['Asha', 'Theirs']);
      expect(await partyNames(await openAgain(copy)), ['Asha', 'Mine']);
    });

    test('"Reload theirs" needs no password and drops my change', () async {
      final ctrl = await openTestApp();
      final ref = ctrl.activeVaultRef!;
      final second = LedgerController();
      addTearDown(() => second.lockVault(silent: true));
      await second.unlockVault(ref, kTestPassword);
      await second.saveParty(name: 'Theirs');
      await ctrl.saveParty(name: 'Mine');
      expect(ctrl.pendingConflict!.kind, VaultConflictKind.changed);

      await ctrl.resolveConflictReloadTheirs();
      expect(await partyNames(ctrl), ['Theirs']);
      expect(ctrl.saveStatus, VaultSaveStatus.saved);
      await ctrl.saveParty(name: 'Next');
      expect(ctrl.saveStatus, VaultSaveStatus.saved);
    });

    test('changes made while a save is running are all saved', () async {
      final ctrl = await openTestApp();
      final ref = ctrl.activeVaultRef!;
      await Future.wait([
        for (var i = 0; i < 6; i++) ctrl.saveParty(name: 'Party $i'),
      ]);
      expect(ctrl.saveStatus, VaultSaveStatus.saved);
      await ctrl.lockVault();
      expect((await partyNames(await openAgain(ref))).length, 6);
    });

    test('an exported copy has the change that could not be saved', () async {
      final (ctrl, _) = await openOnPhone();
      phone.writeFails = true;
      await ctrl.saveParty(name: 'Bina', openingBalance: const Money.rupees(500));
      final path = p.join(docs.path, 'exported.smrtledg');
      File(path).writeAsBytesSync(await ctrl.encryptedCopy());

      final other = LedgerController();
      addTearDown(() => other.lockVault(silent: true));
      await other.unlockPickedExternalVault(
        picked: PickedVaultFile(
          fileName: 'exported.smrtledg',
          bytes: File(path).readAsBytesSync(),
          localPath: path,
          canWriteOriginal: true,
        ),
        passwordOrRecoveryKey: kTestPassword,
      );
      expect(await partyNames(other), ['Asha', 'Bina']);
    });

    test('a password change that cannot be written leaves the old password working', () async {
      final (ctrl, ref) = await openOnPhone();
      phone.writeFails = true;
      await expectLater(
        ctrl.changeVaultPassword(currentPassword: kTestPassword, newPassword: 'another-1'),
        throwsA(anything),
      );
      phone.writeFails = false;
      await ctrl.saveParty(name: 'Bina');
      expect(ctrl.saveStatus, VaultSaveStatus.saved);
      await ctrl.lockVault();
      expect(await partyNames(await openAgain(ref)), ['Asha', 'Bina']);
    });

    test('a wrong password does not close the file that is open', () async {
      final ctrl = await openTestApp();
      await expectLater(
        ctrl.unlockVault(ctrl.activeVaultRef!, 'not-the-password'),
        throwsA(anything),
      );
      expect(ctrl.isUnlocked, isTrue);
    });
  });

  group('Taking data out of the file', () {
    final sent = <String>[];
    setUp(() {
      sent.clear();
      final real = VaultFileStore.exportHandler;
      addTearDown(() => VaultFileStore.exportHandler = real);
      VaultFileStore.exportHandler = ({
        required fileName,
        required bytes,
        required mimeType,
        subject,
        text,
        preferSaveDialog = false,
      }) async {
        if (fileName.contains('Daybook')) return null; // The user cancels this one.
        sent.add(fileName);
        return 'Saved $fileName';
      };
    });

    List<String> exports(LedgerController ctrl) => [
          for (final l in ctrl.getAuditLogs())
            if (l.eventType == 'EXPORTED') l.summary,
        ];

    test('every export is in the audit log, a cancelled one is not', () async {
      final ctrl = await openTestApp();
      final ref = ctrl.activeVaultRef!;
      ReportTable table(String title) => ReportTable(title: title, columns: const [], rows: const []);
      await ctrl.exportReport(table('SMRT Parties'), ReportFormat.csv);
      await ctrl.exportReport(table('Daybook'), ReportFormat.csv);
      await ctrl.exportEncryptedVaultCopy();
      expect(sent, ['SMRT_Parties.csv', ref.fileName]);
      expect(exports(ctrl).length, 2);
      await ctrl.lockVault();
      expect(exports(await openAgain(ref)).length, 2);
    });

    test('a file this device cannot write to asks for an export until one is made', () async {
      final maker = await openTestApp();
      final bytes = File(maker.activeVaultRef!.id).readAsBytesSync();
      await maker.lockVault();
      final ctrl = LedgerController();
      addTearDown(() => ctrl.lockVault(silent: true));
      await ctrl.unlockPickedExternalVault(
        picked: PickedVaultFile(fileName: 'mail.smrtledg', bytes: bytes),
        passwordOrRecoveryKey: kTestPassword,
      );
      expect(ctrl.saveStatus, VaultSaveStatus.saved, reason: 'nothing changed yet');
      await ctrl.saveParty(name: 'Desai');
      expect(ctrl.saveStatus, VaultSaveStatus.unsavedToOriginal);

      final ref = ctrl.activeVaultRef!;
      await ctrl.lockVault();
      final again = await openAgain(ref);
      expect(again.saveStatus, VaultSaveStatus.unsavedToOriginal, reason: 'still true tomorrow');
      await again.exportEncryptedVaultCopy();
      expect(again.saveStatus, VaultSaveStatus.saved);
    });
  });
}

File _plainFile(String path) => Zone.root.run(() => File(path));

/// A temporary file that is written normally but cannot replace the original.
class _CannotBeRenamed implements File {
  _CannotBeRenamed(this.path);

  @override
  final String path;
  File get _file => _plainFile(path);

  @override
  Future<File> writeAsBytes(List<int> bytes, {FileMode mode = FileMode.write, bool flush = false}) =>
      _file.writeAsBytes(bytes, mode: mode, flush: flush);

  @override
  Future<File> rename(String newPath) =>
      throw FileSystemException('The file is in use by another program.', path);

  @override
  Future<bool> exists() => _file.exists();

  @override
  Future<FileSystemEntity> delete({bool recursive = false}) => _file.delete();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
