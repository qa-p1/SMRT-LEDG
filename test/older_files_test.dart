import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:smrt_ledger/core/constants/accounting_constants.dart';
import 'package:smrt_ledger/core/crypto/smrt_vault_codec.dart';
import 'package:smrt_ledger/core/database/ledger_database.dart';
import 'package:smrt_ledger/core/database/phase2_khata_ops.dart';
import 'package:smrt_ledger/core/database/schema.dart';
import 'package:smrt_ledger/core/models/bill_draft.dart';
import 'package:smrt_ledger/core/models/bill_settings.dart';
import 'package:smrt_ledger/core/models/books.dart';
import 'package:smrt_ledger/core/models/import_data.dart';
import 'package:smrt_ledger/core/models/money.dart';
import 'package:smrt_ledger/core/storage/sqlite_engine.dart';

/// `test/fixtures` holds real files written by older builds of the app itself:
/// - `v1_real.smrtledg`: written by v0.1.0 (commit f04de5b), with its balances in the .json next to it
/// - `v2_schema2.smrtledg`: written at commit c7fdb4c (schema 2), containing a merged party, a split
///   payment and a month-end recurring rule
/// - `v2_schema3.smrtledg`: written at commit 2bc6b57 (schema 3), with paid, unpaid and cancelled bills,
///   a payment recorded with a bill, two without one, and a payment by cheque
/// - `v2_schema4.smrtledg`: written at commit 6320b24 (schema 4), with a return, a challan, a draft, a
///   cancelled bill, a post-dated cheque, a recurring bill and bill settings
/// - `v2_schema5.smrtledg`: written at commit b1a2a63 (schema 5), with items, batches, a transfer, a price
///   list, a counter day with a sale, and a supplier with an Udyam number
/// - `v2_schema6.smrtledg`: written at commit 3b32bef (schema 6), with an asset, a cost centre and a
///   repeating rent
/// - `v2_schema7.smrtledg`: written at commit cb35af8 (schema 7), with a party, two entries and an item in stock
/// - `v2_schema8.smrtledg`: written after commit 245ab55 (schema 8), with a party, three entries of which one is in
///   the Recycle Bin, and an import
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

  test('a schema 3 file keeps its balances, and its bills now show what is really unpaid', () async {
    final expected = jsonDecode(
      File('test/fixtures/v2_schema3.expected.json').readAsStringSync(),
    ) as Map<String, dynamic>;
    final ledger = await openFixture('v2_schema3.smrtledg');
    expect(LedgerSchema.detectSchemaVersion(ledger.db), kLedgerSchemaVersion);
    expect(ledger.getBusinessProfile().gstEnabled, isTrue);
    expect(ledger.getBusinessProfile().gstEffectiveDate, isNull, reason: 'the day the file was made is not a start');
    expect(
      {for (final s in ledger.getPartySummaries()) s.party.name: s.netBalance.paise},
      expected['parties'],
    );
    expect(
      {for (final a in ledger.getPaymentAccounts()) a.name: a.currentBalance.paise},
      expected['accounts'],
    );
    final bills = {for (final b in ledger.findBills()) b.invoiceNo: b};
    expect(
      {for (final b in bills.values) b.invoiceNo: b.grandTotal.paise},
      (expected['invoices'] as Map).map((k, v) => MapEntry(k, (v as List).first)),
    );
    expect(bills['INV/26-27/0003']!.isCancelled, isTrue);
    // ₹400 was paid with this bill. ₹950 came in later without naming one, and settles the oldest
    // first: the ₹780 left here, then ₹170 of the next bill.
    expect(bills['INV/26-27/0001']!.status, InvoiceStatus.paid);
    expect(bills['INV/26-27/0002']!.paidAmount, const Money.rupees(170));
    expect(bills['PUR/26-27/0001']!.paidAmount, const Money.rupees(100));
    expect(ledger.getBillPayments(bills['INV/26-27/0001']!.id).single.amount, const Money.rupees(400));
    expect(ledger.getCheques().single.chequeNo, '000123');
    expect(ledger.getTrialBalance().isBalanced, isTrue);

    // A bill from the old version, with a discount and a charge outside its lines, can be edited.
    final old = ledger.getInvoiceById(bills['INV/26-27/0002']!.id)!;
    final draft = BillDraft.of(old);
    expect(draft.lines.last.isCharge, isTrue);
    expect(draft.lines.last.rate, const Money.rupees(100));
    ledger.saveBill(draft, id: old.id);
    expect(ledger.getInvoiceById(old.id)!.invoiceNo, 'INV/26-27/0002');
    expect(ledger.getTrialBalance().isBalanced, isTrue);
  });

  test('a schema 4 file keeps everything, and can start counting stock', () async {
    final expected = jsonDecode(
      File('test/fixtures/v2_schema4.expected.json').readAsStringSync(),
    ) as Map<String, dynamic>;
    final ledger = await openFixture('v2_schema4.smrtledg');
    expect(LedgerSchema.detectSchemaVersion(ledger.db), kLedgerSchemaVersion);
    expect(
      {for (final s in ledger.getPartySummaries()) s.party.name: s.netBalance.paise},
      expected['parties'],
    );
    expect(
      {for (final a in ledger.getPaymentAccounts()) a.name: a.currentBalance.paise},
      expected['accounts'],
    );
    expect(
      {
        for (final b in ledger.findBills())
          b.isDraft ? 'DRAFT' : b.invoiceNo: [b.grandTotal.paise, b.paidAmount.paise, b.status.value],
      },
      expected['invoices'],
    );
    expect(ledger.getCheques().single.chequeNo, '55');
    expect(ledger.getRecurringBills().single.title, 'Monthly');
    expect(ledger.getBillSettings().paper, BillPaper.a5);
    expect(ledger.getItems(), isEmpty);
    expect(ledger.getGodowns().single.isDefault, isTrue);
    expect(ledger.getBalanceSheet().isBalanced, isTrue);

    // Old bills know no items, so they leave the stock alone, also when they are changed.
    expect(ledger.addItemsFromBills(tracksStock: true), 1);
    final old = ledger.findBills(types: {VoucherType.saleInvoice}).firstWhere((b) => b.invoiceNo.endsWith('/0002'));
    ledger.saveBill(BillDraft.of(ledger.getInvoiceById(old.id)!), id: old.id);
    expect(ledger.getItems().single.onHand, QtyMilli.zero);
  });

  test('a schema 5 file keeps its balances and stock, and can use what schema 6 added', () async {
    final expected = jsonDecode(
      File('test/fixtures/v2_schema5.expected.json').readAsStringSync(),
    ) as Map<String, dynamic>;
    final ledger = await openFixture('v2_schema5.smrtledg');
    expect(LedgerSchema.detectSchemaVersion(ledger.db), kLedgerSchemaVersion);
    void sameAsBefore() {
      expect(
        {for (final s in ledger.getPartySummaries()) s.party.name: s.netBalance.paise},
        expected['parties'],
      );
      expect({for (final s in ledger.getItems()) s.item.name: s.onHand.milli}, expected['stock']);
      expect(ledger.getProfitAndLoss().netProfit.paise, expected['profit']);
    }

    sameAsBefore();
    expect(
      {for (final a in ledger.getPaymentAccounts()) a.name: a.currentBalance.paise},
      expected['accounts'],
    );
    expect(ledger.getTrialBalance().totalDebit.paise, expected['trial']);
    expect(ledger.getBalanceSheet().isBalanced, isTrue);
    expect(ledger.getEntries().where((e) => e.hasOwnLines || e.madeFor != null), isEmpty);

    ledger.saveAsset(
      FixedAsset(
        name: 'Shelf',
        boughtOn: DateTime(2026, 5, 1),
        usedFrom: DateTime(2026, 5, 1),
        cost: const Money.rupees(500),
        rate: const RateBps(1000),
      ),
      moneyAccountId: ledger.getPaymentAccounts().firstWhere((a) => a.name == 'Cash Drawer').id,
    );
    sameAsBefore();
    expect(ledger.getBalanceSheet().isBalanced, isTrue);
  });

  test('a schema 6 file keeps everything, and a repeating cost can say what it is for', () async {
    final expected = jsonDecode(
      File('test/fixtures/v2_schema6.expected.json').readAsStringSync(),
    ) as Map<String, dynamic>;
    final ledger = await openFixture('v2_schema6.smrtledg');
    expect(LedgerSchema.detectSchemaVersion(ledger.db), kLedgerSchemaVersion);
    expect({for (final s in ledger.getPartySummaries()) s.party.name: s.netBalance.paise}, expected['parties']);
    expect({for (final a in ledger.getPaymentAccounts()) a.name: a.currentBalance.paise}, expected['accounts']);
    expect(ledger.getTrialBalance().totalDebit.paise, expected['trial']);
    expect(ledger.getProfitAndLoss().netProfit.paise, expected['profit']);
    expect(ledger.getAssets().single.name, 'Computer');
    expect(ledger.getCostCentres().single.name, 'Site');

    final rent = ledger.getRecurringKhataRules().firstWhere((r) => r.title == 'Shop rent');
    expect(rent.category, isEmpty);
    ledger.saveRecurringKhataRule(
      id: rent.id, title: rent.title, voucherType: rent.voucherType, amount: rent.amount, frequency: rent.frequency,
      nextRunDate: rent.nextRunDate, paymentMode: rent.paymentMode, accountId: rent.accountId, category: 'Rent & Utilities', //
    );
    ledger.postDueRecurringKhataRules(asOfDate: DateTime(2027, 2, 5));
    expect(
      ledger.getChartOfAccounts().firstWhere((a) => a.code == SystemAccountCodes.rentAndUtilities).currentBalance,
      const Money.rupees(9700),
    );
  });

  test('a schema 7 file opens with its balances and can take an import', () async {
    final expected = jsonDecode(File('test/fixtures/v2_schema7.expected.json').readAsStringSync()) as Map<String, dynamic>;
    final ledger = await openFixture('v2_schema7.smrtledg');
    expect(LedgerSchema.detectSchemaVersion(ledger.db), kLedgerSchemaVersion);
    expect({for (final s in ledger.getPartySummaries()) s.party.name: s.netBalance.paise}, expected['parties']);
    expect({for (final a in ledger.getPaymentAccounts()) a.name: a.currentBalance.paise}, expected['accounts']);
    expect(ledger.getItems().single.onHand, const QtyMilli(10000));
    expect(ledger.getImports(), isEmpty);

    ledger.importData(
      const ImportData(source: 'a list', parties: [ImportParty('New', opening: Money.rupees(5))]),
      ImportChoices(openingDate: DateTime(2026, 4)),
    );
    ledger.undoImport(ledger.getImports().single.id);
    expect({for (final s in ledger.getPartySummaries()) s.party.name: s.netBalance.paise}, expected['parties']);
  });

  test('a schema 8 file opens with its balances, its Recycle Bin and its import', () async {
    final expected = jsonDecode(File('test/fixtures/v2_schema8.expected.json').readAsStringSync()) as Map<String, dynamic>;
    final ledger = await openFixture('v2_schema8.smrtledg');
    expect(LedgerSchema.detectSchemaVersion(ledger.db), kLedgerSchemaVersion);
    expect({for (final s in ledger.getPartySummaries()) s.party.name: s.netBalance.paise}, expected['parties']);
    expect({for (final a in ledger.getPaymentAccounts()) a.name: a.currentBalance.paise}, expected['accounts']);
    expect(ledger.getRecycleBinEntries().single.amount, const Money.rupees(1));
    expect(ledger.getImports().single.source, 'a list');
    expect(ledger.db.select("SELECT name FROM sqlite_master WHERE name = 'idx_vouchers_deleted';"), isEmpty);
    for (final table in ['custom_fields', 'custom_values', 'favourites', 'staff', 'staff_pay', 'attendance', 'payslips']) {
      expect(ledger.db.select('SELECT * FROM $table;'), isEmpty);
    }
    expect(ledger.getTrialBalance().isBalanced, isTrue);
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
