import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:smrt_ledger/core/constants/accounting_constants.dart';
import 'package:smrt_ledger/core/crypto/smrt_vault_codec.dart';
import 'package:smrt_ledger/core/database/ledger_database.dart';
import 'package:smrt_ledger/core/database/schema.dart';
import 'package:smrt_ledger/core/models/money.dart';
import 'package:smrt_ledger/core/storage/sqlite_engine.dart';

/// `test/fixtures` holds real files written by older builds of the app itself:
/// - `v1_real.smrtledg`: written by v0.1.0 (commit f04de5b), with its balances in the .json next to it
/// - `v2_schema2.smrtledg`: written at commit c7fdb4c (schema 2), containing a merged party, a split
///   payment and a month-end recurring rule
Future<LedgerDatabase> openFixture(String name) async {
  final decrypted = await SmrtVaultCodec.decrypt(
    fileBytes: File('test/fixtures/$name').readAsBytesSync(),
    passwordOrRecoveryKey: 'fixture-pass',
  );
  final session = await SmrtSqliteEngine.openFromBytes(decrypted.sqliteBytes);
  addTearDown(session.disposeAndWipe);
  LedgerSchema.prepareForUse(session.db);
  return LedgerDatabase(session.db);
}

void main() {
  test('a real v0.1.0 file keeps every party and account balance', () async {
    final expected = jsonDecode(
      File('test/fixtures/v1_real.expected.json').readAsStringSync(),
    ) as Map<String, dynamic>;
    final ledger = await openFixture('v1_real.smrtledg');

    expect(LedgerSchema.detectSchemaVersion(ledger.db), kLedgerSchemaVersion);
    expect(
      {
        for (final s in ledger.getPartySummaries(includeArchived: true))
          s.party.name: s.netBalance.paise,
      },
      expected['parties'],
    );
    expect(
      {
        for (final a in ledger.getPaymentAccounts(includeArchived: true))
          a.name: a.currentBalance.paise,
      },
      expected['accounts'],
    );
    expect(ledger.getTrialBalance().isBalanced, isTrue);
  });

  test('numbering continues after a v0.1.0 upgrade instead of repeating old numbers', () async {
    final ledger = await openFixture('v1_real.smrtledg');
    final used = ledger.getEntries().map((e) => e.voucherNo).toSet();
    for (final type in [VoucherType.youGave, VoucherType.youGot, VoucherType.saleInvoice]) {
      final next = ledger.nextVoucherNumber(type, DateTime(2026, 12, 20));
      expect(used, isNot(contains(next)));
    }
    expect(ledger.nextVoucherNumber(VoucherType.saleInvoice, DateTime(2026, 12, 20)), 'INV/26-27/0006');
  });

  test('a schema 2 file upgrades to the current schema with its balances intact', () async {
    final ledger = await openFixture('v2_schema2.smrtledg');
    expect(LedgerSchema.detectSchemaVersion(ledger.db), kLedgerSchemaVersion);
    expect(ledger.getTrialBalance().isBalanced, isTrue);

    final keeper = ledger
        .getPartySummaries()
        .singleWhere((s) => s.party.name == 'Merged Keeper');
    // 3,000 + 5,000 opening, less the 1,000 split receipt.
    expect(keeper.netBalance, const Money.rupees(7000));
    // The old merge left the stored opening at 3,000. The upgrade repairs it from the vouchers.
    expect(keeper.party.openingBalance, const Money.rupees(8000));
    expect(keeper.party.openingBalanceDate, isNotNull);
    ledger.saveParty(
      id: keeper.party.id,
      name: 'Merged Keeper',
      phone: '9',
      openingBalance: keeper.party.openingBalance,
    );
    expect(ledger.getPartySummary(keeper.party.id)!.netBalance, const Money.rupees(7000));

    final split = ledger.getEntries(partyId: keeper.party.id).single;
    final parts = ledger.getSplitPaymentParts(split.id);
    expect(parts.map((p) => p.amount), const [Money.rupees(400), Money.rupees(600)]);
    expect(parts.map((p) => p.mode), [PaymentMode.cash, PaymentMode.upi]);
    expect(parts.last.referenceNo, 'UTR9');

    final rule = ledger.db.select('SELECT anchor_day FROM recurring_khata;').single;
    expect(rule['anchor_day'], 31);
  });

  test('upgrading twice changes nothing', () async {
    final ledger = await openFixture('v2_schema2.smrtledg');
    final before = ledger.db.select('SELECT COUNT(*) AS c, SUM(debit_paise) AS d FROM journal_lines;').first;
    LedgerSchema.prepareForUse(ledger.db);
    final after = ledger.db.select('SELECT COUNT(*) AS c, SUM(debit_paise) AS d FROM journal_lines;').first;
    expect(after['c'], before['c']);
    expect(after['d'], before['d']);
  });

  test('a file written by a newer app is refused, not downgraded', () async {
    final session = await SmrtSqliteEngine.openEmpty();
    addTearDown(session.disposeAndWipe);
    LedgerDatabase(session.db).initializeNewVault(businessName: 'Future', stateCode: '27');
    session.db.execute("UPDATE vault_meta SET value = '99' WHERE key = 'schema_version';");
    expect(
      () => LedgerSchema.prepareForUse(session.db),
      throwsA(isA<NewerSchemaException>()),
    );
    expect(LedgerSchema.detectSchemaVersion(session.db), 99);
  });
}
