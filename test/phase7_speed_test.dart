import 'dart:io';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smrt_ledger/core/constants/accounting_constants.dart';
import 'package:smrt_ledger/core/crypto/payload_cipher.dart';
import 'package:smrt_ledger/core/models/money.dart';

import 'support/app_harness.dart';

void main() {
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  const tools = MethodChannel('com.smrtledger/phone_tools');
  final rng = Random(3);
  Uint8List some(int n) => Uint8List.fromList([for (var i = 0; i < n; i++) rng.nextInt(256)]);
  final key = some(32), nonce = some(12), aad = some(68), plain = some(5000);

  /// Stands in for the AES of a phone. [wrong] spoils its answers.
  List<String> phoneAes({bool wrong = false, bool failsLater = false}) {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    PayloadCipher.askSystemAgain();
    final asked = <String>[];
    messenger.setMockMethodCallHandler(tools, (call) async {
      asked.add(call.method);
      if (failsLater && asked.length > 3) throw PlatformException(code: 'AES', message: 'no memory');
      final a = (call.arguments as Map).cast<String, Uint8List>();
      final bytes = a['bytes']!, aes = AesGcm.with256bits(), secret = SecretKey(a['key']!);
      if (call.method == 'aesSeal') {
        final box = await aes.encrypt(bytes, secretKey: secret, nonce: a['nonce'], aad: a['aad']!);
        final out = Uint8List.fromList([...box.cipherText, ...box.mac.bytes]);
        if (wrong) out[3] ^= 1;
        return out;
      }
      try {
        final end = bytes.length - 16;
        final box = SecretBox(bytes.sublist(0, end), nonce: a['nonce']!, mac: Mac(bytes.sublist(end)));
        return Uint8List.fromList(await aes.decrypt(box, secretKey: secret, aad: a['aad']!));
      } on SecretBoxAuthenticationError {
        throw PlatformException(code: 'AES', message: 'refused');
      }
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(tools, null);
      debugDefaultTargetPlatformOverride = null;
      PayloadCipher.askSystemAgain();
    });
    return asked;
  }

  group('encryption', () {
    Future<Uint8List> seal() => PayloadCipher.seal(plain, key: key, nonce: nonce, aad: aad);
    Future<Uint8List> open(Uint8List b, {Uint8List? k}) => PayloadCipher.open(b, key: k ?? key, nonce: nonce, aad: aad);

    test('by the app: opens again, and refuses changed bytes or another key', () async {
      final sealed = await seal();
      expect(await open(sealed), plain);
      expect(open(sealed, k: some(32)), throwsA(isA<SecretBoxAuthenticationError>()));
      sealed[100] ^= 1;
      expect(open(sealed), throwsA(isA<SecretBoxAuthenticationError>()));
    });

    test("by the phone's AES gives the same bytes, and either opens the other's", () async {
      final own = await seal();
      final asked = phoneAes();
      final phone = await seal();
      expect(asked, ['aesSeal', 'aesOpen', 'aesOpen', 'aesSeal']);
      expect(phone, own);
      expect(await open(own), plain);
      own[100] ^= 1;
      await expectLater(open(own), throwsA(isA<SecretBoxAuthenticationError>()));
    });

    test('a phone whose AES is wrong, or gives up, is not relied on', () async {
      final own = await seal();
      final asked = phoneAes(wrong: true);
      expect(await seal(), own);
      expect(asked, ['aesSeal']);

      phoneAes(failsLater: true);
      expect(await seal(), own);
      expect(await open(own), plain);
    });
  });

  group('balances kept ready', () {
    test('follow entries through edits, the Recycle Bin, purges and changes that fail', () async {
      useTempDocuments();
      final ctrl = await openTestApp();
      final db = ctrl.databaseForTest!;
      final a = db.saveParty(name: 'A', openingBalance: const Money.rupees(10)), b = db.saveParty(name: 'B');
      db.getPartySummaries();
      Money owes(String id) => db.getPartySummary(id)!.netBalance;
      Money cash() => db.getPaymentAccounts().firstWhere((x) => x.isDefault).currentBalance;

      final e = db.addLedgerEntry(voucherType: VoucherType.youGot, partyId: a, amount: const Money.rupees(4), category: 'General');
      expect((owes(a), cash()), (const Money.rupees(6), const Money.rupees(4)));
      expectTotalsAreRight(db);
      db.getPartySummaries();
      db.deleteLedgerEntry(e);
      expect((owes(a), cash()), (const Money.rupees(10), Money.zero));
      db.restoreLedgerEntry(e);
      expect((owes(a), cash()), (const Money.rupees(6), const Money.rupees(4)));
      db.deleteLedgerEntry(e);
      db.purgeFromRecycleBin(e);
      expectTotalsAreRight(db);

      // Read in the middle of a change that then fails: what was read must not stay.
      db.getPartySummaries();
      expect(
        () => db.runInTransaction(() {
          db.addLedgerEntry(voucherType: VoucherType.youGave, partyId: b, amount: const Money.rupees(9), paymentMode: PaymentMode.credit, category: 'General');
          expect(owes(b), const Money.rupees(9));
          throw StateError('stop');
        }),
        throwsStateError,
      );
      expect(owes(b), Money.zero);
      expectTotalsAreRight(db);
    });

    test('and are not in the file', () async {
      final dir = useTempDocuments();
      final ctrl = await openTestApp();
      await ctrl.saveParty(name: 'A');
      final ref = ctrl.activeVaultRef!;
      await ctrl.lockVault();
      expect(dir.listSync(recursive: true).whereType<File>(), isNotEmpty);
      await ctrl.unlockVault(ref, kTestPassword);
      expect(ctrl.databaseForTest!.db.select("SELECT name FROM main.sqlite_master WHERE name LIKE '%totals%' OR name LIKE 'touched%';"), isEmpty);
      expect(ctrl.parties.single.party.name, 'A');
    });
  });

  test('saveNow waits for a save that is running', () async {
    useTempDocuments();
    final ctrl = await openTestApp();
    final before = ctrl.vaultMeta!.revision;
    ctrl.saveParty(name: 'A').ignore();
    await ctrl.saveNow();
    expect(ctrl.vaultMeta!.revision, before + 1);
  });
}
