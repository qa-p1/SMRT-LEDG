// ignore_for_file: avoid_print
import 'dart:async';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:smrt_ledger/core/constants/accounting_constants.dart';
import 'package:smrt_ledger/core/database/ledger_database.dart';
import 'package:smrt_ledger/core/models/money.dart';
import 'package:smrt_ledger/core/state/ledger_controller.dart';

import 'support/app_harness.dart';

/// How the app does with 100,000 entries and 5,000 parties (§5 #15). Not part of the normal tests:
///
///     flutter test test/large_file_benchmark.dart
void main() {
  test('a very large file', () async {
    useTempDocuments();
    final ctrl = await openTestApp(openingCash: const Money.rupees(100000));
    final w = Stopwatch(), beat = Stopwatch()..start();
    // The screen can only move when this timer can.
    var longest = 0;
    final timer = Timer.periodic(const Duration(milliseconds: 5), (_) {
      longest = max(longest, beat.elapsedMilliseconds);
      beat.reset();
    });
    addTearDown(timer.cancel);
    Future<void> time(String what, dynamic Function() f, {int times = 1}) async {
      w
        ..reset()
        ..start();
      for (var i = 0; i < times; i++) {
        await f();
      }
      await Future<void>.delayed(const Duration(milliseconds: 10));
      final ms = w.elapsedMicroseconds / 1000 / times;
      print('TIME ${what.padRight(44)} ${ms.toStringAsFixed(1).padLeft(9)} ms, longest stop $longest ms');
      longest = 0;
    }

    final db = ctrl.databaseForTest!;
    await time('make the file', () => _fill(ctrl, parties: 5000, entries: 100000));
    await time('refresh what is on screen', () => ctrl.setActiveBranch(null));
    for (final (name, f) in <(String, dynamic Function())>[
      ('  parties with balances', () => db.getPartySummaries(includeArchived: true)),
      ('  accounts', db.getChartOfAccounts),
      ('  newest 40 entries', () => db.getEntries(limit: 40)),
      ('  figures of the first page', db.getDashboardStats),
      ('  counts', db.getVaultCounts),
      ('  recycle bin', db.getRecycleBinEntries),
      ('  alerts', () => ctrl.alerts),
      ('  forecast', () => ctrl.forecast),
      ('search "4500"', () => db.getEntries(searchQuery: '4500', limit: 100)),
      ('one party\'s page', () => db.getPartyLedgerRows(ctrl.parties.first.party.id)),
      ('who owes since when', () => db.getAgingReport(receivables: true)),
      ('trial balance', db.getTrialBalance),
      ('profit and loss', db.getProfitAndLoss),
      ('health check', db.checkHealth),
    ]) {
      await time(name, f);
    }
    final p = ctrl.parties.first.party.id;
    await time('one entry, until the screen can go on', () {
      ctrl.addLedgerEntry(voucherType: VoucherType.youGave, partyId: p, amount: const Money.rupees(5), paymentMode: PaymentMode.credit, category: 'General');
    });
    await time('  and until it is saved', () => ctrl.saveNow());
    final ref = ctrl.activeVaultRef!;
    await ctrl.lockVault();
    print('SIZE ${(ctrl.availableVaults.first.sizeBytes / 1048576).toStringAsFixed(1)} MB');
    await time('open with the password', () => ctrl.unlockVault(ref, kTestPassword));
    expect(ctrl.parties, hasLength(5000));
  }, timeout: const Timeout(Duration(minutes: 20)));
}

void _fill(LedgerController ctrl, {required int parties, required int entries}) {
  final l = ctrl.databaseForTest!, db = l.db, rng = Random(7);
  l.runInTransaction(() {
    final names = ['Ramesh', 'Sita', 'Om', 'Kirana', 'Meena', 'Gupta', 'Patil', 'Khan'];
    final ids = [
      for (var i = 0; i < parties; i++)
        l.saveParty(name: '${names[i % 8]} ${names[rng.nextInt(8)]} $i', phone: '98${'$i'.padLeft(8, '0')}', openingBalance: i % 5 == 0 ? Money.rupees(i) : Money.zero),
    ];
    final debtors = l.systemAccountId(SystemAccountCodes.sundryDebtors);
    final sales = l.systemAccountId(SystemAccountCodes.sales);
    final cash = l.systemAccountId(SystemAccountCodes.cashDefault);
    final v = db.prepare(
      'INSERT INTO vouchers (id, entry_seq, voucher_no, voucher_type, fy_label, entry_date, party_id, account_id, debit_paise, credit_paise, '
      'amount_paise, taxable_paise, payment_mode, narration, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);',
    );
    final j = db.prepare(
      'INSERT INTO journal_lines (id, voucher_id, account_id, party_id, debit_paise, credit_paise, narration) VALUES (?, ?, ?, ?, ?, ?, ?);',
    );
    final log = db.prepare('INSERT INTO audit_logs (id, event_type, summary, entity_type, entity_id, created_at) VALUES (?, ?, ?, ?, ?, ?);');
    for (var i = 0; i < entries; i++) {
      final id = l.newUuid(), gave = i % 5 < 3, amount = (100 + rng.nextInt(900000)) * 5;
      final party = ids[rng.nextInt(ids.length)];
      final at = DateTime(2024, 4, 1).add(Duration(minutes: i * 14)).toIso8601String();
      v.execute([
        id, 1000000 + i, '${gave ? 'PMT' : 'RCP'}/$i', gave ? 'you_gave' : 'you_got', '2024-25', at, party, gave ? null : cash,
        gave ? amount : 0, gave ? 0 : amount, amount, amount, gave ? 'credit' : 'cash', i % 9 == 0 ? 'Rice and oil, bag $i' : '', at, at, //
      ]);
      j
        ..execute([l.newUuid(), id, debtors, party, gave ? amount : 0, gave ? 0 : amount, ''])
        ..execute([l.newUuid(), id, gave ? sales : cash, null, gave ? 0 : amount, gave ? amount : 0, '']);
      log.execute([l.newUuid(), 'ENTRY_POSTED', 'You Gave ($i) · ₹$amount', 'voucher', id, at]);
    }
    db.execute("INSERT OR REPLACE INTO vault_meta(key, value) VALUES ('next_entry_seq', '2000000');");
  });
}
