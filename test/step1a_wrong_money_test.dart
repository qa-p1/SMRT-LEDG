import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:smrt_ledger/core/constants/accounting_constants.dart';
import 'package:smrt_ledger/core/database/ledger_database.dart';
import 'package:smrt_ledger/core/database/phase2_khata_ops.dart';
import 'package:smrt_ledger/core/models/money.dart';
import 'package:smrt_ledger/core/models/vault_entities.dart';
import 'package:smrt_ledger/core/storage/sqlite_engine.dart';

Future<LedgerDatabase> openLedger() async {
  final session = await SmrtSqliteEngine.openEmpty();
  addTearDown(session.disposeAndWipe);
  final ledger = LedgerDatabase(session.db);
  ledger.initializeNewVault(businessName: 'Money Co', stateCode: '27');
  return ledger;
}

int accountNet(LedgerDatabase ledger, String code) => ((ledger.db.select(
      '''
      SELECT COALESCE(SUM(j.debit_paise - j.credit_paise), 0) AS net
      FROM journal_lines j
      JOIN accounts a ON a.id = j.account_id
      JOIN vouchers v ON v.id = j.voucher_id
      WHERE a.code = ? AND v.deleted_at IS NULL AND v.status != 'cancelled';
      ''',
      [code],
    ).first['net'] as num)).toInt();

Map<String, dynamic> snapshotOf(EntityVersion v) =>
    jsonDecode(v.snapshotJson) as Map<String, dynamic>;

Money balanceOf(LedgerDatabase ledger, String partyId) =>
    ledger.getPartySummary(partyId)!.netBalance;

void main() {
  group('1. Merging parties keeps every opening balance', () {
    test('editing the survivor phone after a merge keeps the merged balance', () async {
      final ledger = await openLedger();
      final a = ledger.saveParty(name: 'Rao Stores', openingBalance: const Money.rupees(3000));
      final b = ledger.saveParty(name: 'Rao Store', openingBalance: const Money.rupees(5000));

      ledger.mergeParties(sourcePartyId: b, targetPartyId: a);
      expect(balanceOf(ledger, a), const Money.rupees(8000));
      expect(ledger.getPartySummary(a)!.party.openingBalance, const Money.rupees(8000));
      expect(ledger.getPartySummary(b)!.party.openingBalance, Money.zero);
      expect(balanceOf(ledger, b), Money.zero);

      // Exactly what the party form does: it sends back the opening balance it was shown.
      ledger.saveParty(
        id: a,
        name: 'Rao Stores',
        phone: '9876543210',
        openingBalance: ledger.getPartySummary(a)!.party.openingBalance,
      );
      expect(balanceOf(ledger, a), const Money.rupees(8000));
      expect(ledger.getTrialBalance().isBalanced, isTrue);
    });

    test('changing the opening balance after a merge replaces the merged total', () async {
      final ledger = await openLedger();
      final a = ledger.saveParty(name: 'A', openingBalance: const Money.rupees(3000));
      final b = ledger.saveParty(name: 'B', openingBalance: const Money.rupees(-5000));
      ledger.mergeParties(sourcePartyId: b, targetPartyId: a);
      expect(balanceOf(ledger, a), const Money.rupees(-2000));

      ledger.saveParty(id: a, name: 'A', openingBalance: const Money.rupees(1000));
      expect(balanceOf(ledger, a), const Money.rupees(1000));
      expect(ledger.getTrialBalance().isBalanced, isTrue);
    });

    test('merging two parties with different GSTINs is refused', () async {
      final ledger = await openLedger();
      final a = ledger.saveParty(name: 'A', gstin: '27AAPFU0939F1ZV');
      final b = ledger.saveParty(name: 'B', gstin: '29AAGCB7383J1Z4');
      expect(
        () => ledger.mergeParties(sourcePartyId: b, targetPartyId: a),
        throwsA(isA<FinancialIntegrityException>()),
      );
    });

    test('merging a supplier into a customer moves its lines to the survivor control account', () async {
      final ledger = await openLedger();
      final cust = ledger.saveParty(name: 'Cust', openingBalance: const Money.rupees(500));
      final supp = ledger.saveParty(
        name: 'Supp',
        partyType: PartyType.supplier,
        openingBalance: const Money.rupees(-200),
      );
      ledger.mergeParties(sourcePartyId: supp, targetPartyId: cust);
      expect(balanceOf(ledger, cust), const Money.rupees(300));
      expect(accountNet(ledger, SystemAccountCodes.sundryDebtors), 30000);
      expect(accountNet(ledger, SystemAccountCodes.sundryCreditors), 0);
    });
  });

  group('2. Editing a quick entry keeps its GST', () {
    Future<(LedgerDatabase, String)> gstEntry() async {
      final ledger = await openLedger();
      final party = ledger.saveParty(name: 'GST Party');
      final id = ledger.addLedgerEntry(
        voucherType: VoucherType.youGave,
        partyId: party,
        amount: const Money.rupees(1000),
        gstApplied: true,
        gstRate: const RateBps(1800),
        entryDate: DateTime(2026, 6, 1),
      );
      return (ledger, id);
    }

    void edit(LedgerDatabase ledger, String id, Money amount, {String narration = ''}) {
      ledger.updateLedgerEntry(
        id: id,
        amount: amount,
        entryDate: DateTime(2026, 6, 1),
        paymentMode: PaymentMode.cash,
        referenceNo: '',
        category: 'General',
        narration: narration,
      );
    }

    test('a note-only edit leaves taxable value and tax untouched', () async {
      final (ledger, id) = await gstEntry();
      edit(ledger, id, const Money.rupees(1180), narration: 'new note');
      final e = ledger.getEntries().single;
      expect(e.amount, const Money.rupees(1180));
      expect(e.taxableAmount, const Money.rupees(1000));
      expect(e.cgstAmount, const Money.rupees(90));
      expect(e.sgstAmount, const Money.rupees(90));
      expect(e.gstApplied, isTrue);
      expect(e.gstRate.bps, 1800);
    });

    test('changing the total recalculates tax at the stored rate and still adds up', () async {
      final (ledger, id) = await gstEntry();
      edit(ledger, id, const Money.paise(236001));
      final e = ledger.getEntries().single;
      expect(e.amount, const Money.paise(236001));
      expect(e.taxableAmount + e.totalTax, e.amount);
      expect(e.cgstAmount.paise + e.sgstAmount.paise, closeTo(36000, 1));
    });

    test('history snapshots carry the tax and the posted lines', () async {
      final (ledger, id) = await gstEntry();
      edit(ledger, id, const Money.rupees(2360));
      final versions = ledger.getEntityVersions('voucher', id);
      expect(snapshotOf(versions.first)['cgstPaise'], 18000);
      expect(snapshotOf(versions.last)['cgstPaise'], 9000);
      expect(snapshotOf(versions.last)['lines'], hasLength(2));
    });
  });

  group('3. Editing a split payment keeps its legs', () {
    Future<(LedgerDatabase, String, String)> split() async {
      final ledger = await openLedger();
      final party = ledger.saveParty(name: 'Split Party', openingBalance: const Money.rupees(5000));
      final accts = ledger.getPaymentAccounts();
      final id = ledger.addSplitPaymentEntry(
        voucherType: VoucherType.youGot,
        partyId: party,
        entryDate: DateTime(2026, 6, 1),
        parts: [
          SplitPaymentPart(
            mode: PaymentMode.cash,
            accountId: accts.firstWhere((a) => a.accountType == AccountType.cash).id,
            amount: const Money.rupees(400),
          ),
          SplitPaymentPart(
            mode: PaymentMode.upi,
            accountId: accts.firstWhere((a) => a.accountType == AccountType.bank).id,
            amount: const Money.rupees(600),
            referenceNo: 'UTR1',
          ),
        ],
      );
      return (ledger, party, id);
    }

    void edit(LedgerDatabase ledger, String id, Money amount) => ledger.updateLedgerEntry(
          id: id,
          amount: amount,
          entryDate: DateTime(2026, 6, 2),
          paymentMode: PaymentMode.cash,
          referenceNo: 'UTR1',
          category: 'Split Settlement',
          narration: 'edited',
        );

    test('a note or date edit keeps both accounts', () async {
      final (ledger, party, id) = await split();
      edit(ledger, id, const Money.rupees(1000));
      expect(accountNet(ledger, SystemAccountCodes.cashDefault), 40000);
      expect(accountNet(ledger, SystemAccountCodes.bankDefault), 60000);
      expect(balanceOf(ledger, party), const Money.rupees(4000));
    });

    test('changing only the total is refused instead of guessing the split', () async {
      final (ledger, _, id) = await split();
      expect(
        () => edit(ledger, id, const Money.rupees(1200)),
        throwsA(isA<FinancialIntegrityException>()),
      );
      expect(accountNet(ledger, SystemAccountCodes.cashDefault), 40000);
    });
  });

  group('Editing how an entry was paid', () {
    test('a split can be re-split, and can become a single payment', () async {
      final ledger = await openLedger();
      final party = ledger.saveParty(name: 'P');
      final accts = ledger.getPaymentAccounts();
      SplitPaymentPart part(int i, PaymentMode mode, int rupees) =>
          SplitPaymentPart(mode: mode, accountId: accts[i].id, amount: Money.rupees(rupees));
      final id = ledger.addSplitPaymentEntry(
        voucherType: VoucherType.youGot,
        partyId: party,
        parts: [part(0, PaymentMode.cash, 400), part(1, PaymentMode.upi, 600)],
      );
      void edit(int total, List<SplitPaymentPart> parts) => ledger.updateLedgerEntry(
            id: id,
            amount: Money.rupees(total),
            entryDate: DateTime.now(),
            paymentMode: PaymentMode.cash,
            referenceNo: '',
            category: 'General',
            narration: '',
            splitParts: parts,
          );

      edit(1200, [part(0, PaymentMode.cash, 200), part(1, PaymentMode.upi, 1000)]);
      expect(accountNet(ledger, SystemAccountCodes.cashDefault), 20000);
      expect(accountNet(ledger, SystemAccountCodes.bankDefault), 100000);
      expect(balanceOf(ledger, party), const Money.rupees(-1200));

      // Parts that do not add up are refused and nothing moves.
      expect(
        () => edit(1200, [part(0, PaymentMode.cash, 200), part(1, PaymentMode.upi, 900)]),
        throwsA(isA<FinancialIntegrityException>()),
      );
      expect(accountNet(ledger, SystemAccountCodes.bankDefault), 100000);

      edit(1200, [part(1, PaymentMode.upi, 1200)]);
      expect(ledger.getSplitPaymentParts(id), isEmpty);
      expect(accountNet(ledger, SystemAccountCodes.cashDefault), 0);
      expect(accountNet(ledger, SystemAccountCodes.bankDefault), 120000);
      expect(ledger.getEntityVersions('voucher', id), hasLength(3));
    });

    test('a contra edit can change the destination account', () async {
      final ledger = await openLedger();
      final accts = ledger.getPaymentAccounts();
      final third = ledger.savePaymentAccount(name: 'Third', accountType: AccountType.bank);
      final id = ledger.addLedgerEntry(
        voucherType: VoucherType.contra,
        amount: const Money.rupees(100),
        accountId: accts[0].id,
        toAccountId: accts[1].id,
      );
      ledger.updateLedgerEntry(
        id: id,
        amount: const Money.rupees(100),
        entryDate: DateTime.now(),
        accountId: accts[0].id,
        toAccountId: third,
        paymentMode: PaymentMode.cash,
        referenceNo: '',
        category: 'General',
        narration: '',
      );
      expect(accountNet(ledger, SystemAccountCodes.bankDefault), 0);
      expect(
        ledger.getPaymentAccounts().singleWhere((a) => a.id == third).currentBalance,
        const Money.rupees(100),
      );
    });

    test('an opening balance or a bill posting cannot be edited as a plain entry', () async {
      final ledger = await openLedger();
      final party = ledger.saveParty(name: 'P', openingBalance: const Money.rupees(10));
      final opening = ledger.getEntries(partyId: party, includeOpening: true).single;
      expect(
        () => ledger.updateLedgerEntry(
          id: opening.id,
          amount: const Money.rupees(20),
          entryDate: DateTime.now(),
          paymentMode: PaymentMode.cash,
          referenceNo: '',
          category: '',
          narration: '',
        ),
        throwsA(isA<FinancialIntegrityException>()),
      );
    });
  });

  test('random edits, merges and type changes never unbalance the books', () async {
    final rnd = Random(20261221);
    final ledger = await openLedger();
    final parties = [
      for (var i = 0; i < 12; i++)
        ledger.saveParty(
          name: 'Party $i',
          partyType: PartyType.values[rnd.nextInt(3)],
          openingBalance: Money.paise(rnd.nextInt(2000000) - 1000000),
        ),
    ];
    final merged = <String>{};
    String live() => (parties.where((p) => !merged.contains(p)).toList()..shuffle(rnd)).first;
    int allBalances() => ledger
        .getPartySummaries(includeArchived: true)
        .fold(0, (s, p) => s + p.netBalance.paise);

    for (var step = 0; step < 400; step++) {
      final roll = rnd.nextInt(10);
      if (roll < 4) {
        ledger.addLedgerEntry(
          voucherType: rnd.nextBool() ? VoucherType.youGave : VoucherType.youGot,
          partyId: live(),
          amount: Money.paise(1 + rnd.nextInt(5000000)),
          gstApplied: rnd.nextBool(),
          gstRate: RateBps([500, 1200, 1800][rnd.nextInt(3)]),
          isInterstate: rnd.nextBool(),
          isTaxInclusive: rnd.nextBool(),
        );
      } else if (roll < 7) {
        final entries = ledger.getEntries();
        if (entries.isEmpty) continue;
        final e = entries[rnd.nextInt(entries.length)];
        if (e.voucherType == VoucherType.journal) continue;
        ledger.updateLedgerEntry(
          id: e.id,
          amount: rnd.nextBool() ? e.amount : Money.paise(1 + rnd.nextInt(5000000)),
          entryDate: e.entryDate,
          paymentMode: e.paymentMode,
          referenceNo: '',
          category: 'General',
          narration: 'edit $step',
        );
        final after = ledger.getEntries().singleWhere((x) => x.id == e.id);
        expect(after.taxableAmount + after.totalTax, after.amount);
      } else if (roll < 9) {
        final before = allBalances();
        ledger.saveParty(id: live(), name: 'Renamed $step', partyType: PartyType.values[rnd.nextInt(3)]);
        expect(allBalances(), before);
      } else if (parties.length - merged.length > 3) {
        final source = live();
        var target = live();
        while (target == source) {
          target = live();
        }
        final before = allBalances();
        ledger.mergeParties(sourcePartyId: source, targetPartyId: target);
        merged.add(source);
        expect(allBalances(), before);
      }
      expect(ledger.getTrialBalance().isBalanced, isTrue);
    }

    // Every party sits in one control account and its stored opening matches what is posted.
    for (final s in ledger.getPartySummaries(includeArchived: true)) {
      final accounts = ledger.db.select(
        'SELECT COUNT(DISTINCT account_id) AS c FROM journal_lines WHERE party_id = ?;',
        [s.party.id],
      ).first['c'] as int;
      expect(accounts, lessThanOrEqualTo(1));
      final posted = ledger.db.select(
        "SELECT COALESCE(SUM(debit_paise - credit_paise), 0) AS n FROM vouchers WHERE party_id = ? AND voucher_type = 'opening' AND status != 'cancelled';",
        [s.party.id],
      ).first['n'] as int;
      expect(s.party.openingBalance.paise, posted);
    }
  });

  group('4 and 5. Party edits change only what was sent', () {
    test('an edit keeps the opening balance date', () async {
      final ledger = await openLedger();
      final id = ledger.saveParty(
        name: 'Dated',
        openingBalance: const Money.rupees(100),
        openingBalanceDate: DateTime(2025, 4, 1),
      );
      ledger.saveParty(id: id, name: 'Dated', phone: '1', openingBalance: const Money.rupees(100));
      expect(ledger.getPartySummary(id)!.party.openingBalanceDate, DateTime(2025, 4, 1));
      final opening = ledger
          .getEntries(partyId: id, includeOpening: true)
          .singleWhere((e) => e.voucherType == VoucherType.opening);
      expect(opening.entryDate, DateTime(2025, 4, 1));

      // Changing only the amount keeps the as-of date too.
      ledger.saveParty(id: id, name: 'Dated', openingBalance: const Money.rupees(250));
      final changed = ledger
          .getEntries(partyId: id, includeOpening: true)
          .singleWhere((e) => e.voucherType == VoucherType.opening);
      expect(changed.entryDate, DateTime(2025, 4, 1));
      expect(changed.amount, const Money.rupees(250));
    });

    test('unspecified fields keep their values', () async {
      final ledger = await openLedger();
      final id = ledger.saveParty(
        name: 'Full',
        partyType: PartyType.supplier,
        phone: '111',
        secondaryPhones: '222',
        email: 'a@b.c',
        address: 'Bill St',
        shippingAddress: 'Ship St',
        city: 'Pune',
        stateCode: '29',
        gstin: '29AAGCB7383J1Z4',
        pan: 'AAGCB7383J',
        udyamNo: 'UDYAM-1',
        openingBalance: const Money.rupees(-75),
        creditLimit: const Money.rupees(9000),
        creditLimitAction: 'block',
        creditDays: 12,
        discountRate: const RateBps(250),
        partyGroup: 'VIP',
        tags: 'x',
        areaRoute: 'North',
        category: 'Wholesale',
        notes: 'n',
        photoBase64: 'cGg=',
        doNotRemind: true,
      );
      ledger.saveParty(id: id, name: 'Full Renamed');
      final p = ledger.getPartySummary(id)!.party;
      expect(p.name, 'Full Renamed');
      expect(p.partyType, PartyType.supplier);
      expect(p.phone, '111');
      expect(p.secondaryPhones, '222');
      expect(p.email, 'a@b.c');
      expect(p.address, 'Bill St');
      expect(p.shippingAddress, 'Ship St');
      expect(p.city, 'Pune');
      expect(p.stateCode, '29');
      expect(p.gstin, '29AAGCB7383J1Z4');
      expect(p.pan, 'AAGCB7383J');
      expect(p.udyamNo, 'UDYAM-1');
      expect(p.isMsme, isTrue);
      expect(p.creditLimit, const Money.rupees(9000));
      expect(p.creditLimitAction, 'block');
      expect(p.creditDays, 12);
      expect(p.discountRate.bps, 250);
      expect(p.partyGroup, 'VIP');
      expect(p.tags, 'x');
      expect(p.areaRoute, 'North');
      expect(p.category, 'Wholesale');
      expect(p.notes, 'n');
      expect(p.photoBase64, 'cGg=');
      expect(p.doNotRemind, isTrue);
      expect(balanceOf(ledger, id), const Money.rupees(-75));
    });

    test('a field sent as empty is cleared', () async {
      final ledger = await openLedger();
      final id = ledger.saveParty(name: 'P', phone: '111', tags: 'x');
      ledger.saveParty(id: id, name: 'P', phone: '', tags: '');
      final p = ledger.getPartySummary(id)!.party;
      expect(p.phone, '');
      expect(p.tags, '');
    });
  });

  group('6. Changing party type moves the whole party to the new control account', () {
    test('customer to supplier moves opening and entries, party balance unchanged', () async {
      final ledger = await openLedger();
      final id = ledger.saveParty(name: 'Flip', openingBalance: const Money.rupees(1000));
      ledger.addLedgerEntry(
        voucherType: VoucherType.youGave,
        partyId: id,
        amount: const Money.rupees(500),
      );
      expect(accountNet(ledger, SystemAccountCodes.sundryDebtors), 150000);

      ledger.saveParty(id: id, name: 'Flip', partyType: PartyType.supplier);
      expect(accountNet(ledger, SystemAccountCodes.sundryDebtors), 0);
      expect(accountNet(ledger, SystemAccountCodes.sundryCreditors), 150000);
      expect(balanceOf(ledger, id), const Money.rupees(1500));
      expect(ledger.getTrialBalance().isBalanced, isTrue);
    });

    test('lines in a locked period stay put and a transfer dated today moves their balance', () async {
      final ledger = await openLedger();
      final id = ledger.saveParty(
        name: 'Locked Flip',
        openingBalance: const Money.rupees(1000),
        openingBalanceDate: DateTime(2025, 4, 1),
      );
      ledger.addLedgerEntry(
        voucherType: VoucherType.youGave,
        partyId: id,
        amount: const Money.rupees(500),
        entryDate: DateTime(2026, 6, 1),
      );
      ledger.lockPeriodUntil(DateTime(2026, 3, 31));
      final openingId = ledger
          .getEntries(partyId: id, includeOpening: true)
          .singleWhere((e) => e.voucherType == VoucherType.opening)
          .id;
      final lockedBefore = ledger
          .getJournalLinesForVoucher(openingId)
          .map((l) => '${l.accountCode}:${l.debit.paise}:${l.credit.paise}')
          .toSet();

      ledger.saveParty(id: id, name: 'Locked Flip', partyType: PartyType.supplier);

      expect(
        ledger
            .getJournalLinesForVoucher(openingId)
            .map((l) => '${l.accountCode}:${l.debit.paise}:${l.credit.paise}')
            .toSet(),
        lockedBefore,
      );
      expect(accountNet(ledger, SystemAccountCodes.sundryDebtors), 0);
      expect(accountNet(ledger, SystemAccountCodes.sundryCreditors), 150000);
      expect(balanceOf(ledger, id), const Money.rupees(1500));
      expect(ledger.getTrialBalance().isBalanced, isTrue);
    });
  });
}
