import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:smrt_ledger/core/constants/accounting_constants.dart';
import 'package:smrt_ledger/core/database/ledger_database.dart';
import 'package:smrt_ledger/core/database/open_items.dart';
import 'package:smrt_ledger/core/database/phase2_khata_ops.dart';
import 'package:smrt_ledger/core/models/ledger_entry.dart';
import 'package:smrt_ledger/core/models/money.dart';
import 'package:smrt_ledger/core/services/reminder_service.dart';
import 'package:smrt_ledger/core/storage/sqlite_engine.dart';

import 'support/app_harness.dart';

void main() {
  late LedgerDatabase db;
  late DateTime today;

  setUp(() async {
    final session = await SmrtSqliteEngine.openEmpty();
    addTearDown(session.disposeAndWipe);
    db = LedgerDatabase(session.db)..initializeNewVault(businessName: 'Rao', stateCode: '27');
    final now = DateTime.now();
    today = DateTime(now.year, now.month, now.day);
  });

  DateTime ago(int days) => DateTime(today.year, today.month, today.day - days);

  String gave(String party, int rupees, {required int daysAgo, int? dueAgo}) => db.addLedgerEntry(
        voucherType: VoucherType.youGave,
        partyId: party,
        amount: Money.rupees(rupees),
        entryDate: ago(daysAgo),
        dueDate: dueAgo == null ? null : ago(dueAgo),
      );
  String got(String party, int rupees, {required int daysAgo}) => db.addLedgerEntry(
        voucherType: VoucherType.youGot,
        partyId: party,
        amount: Money.rupees(rupees),
        entryDate: ago(daysAgo),
      );

  group('What is overdue (bug 15)', () {
    test('a paid bill no longer counts as overdue', () {
      final p = db.saveParty(name: 'Asha');
      gave(p, 1000, daysAgo: 60, dueAgo: 40);
      got(p, 1000, daysAgo: 35);
      gave(p, 500, daysAgo: 5, dueAgo: -10);

      final s = db.getPartySummary(p)!;
      expect(s.hasOverdue, isFalse);
      expect(s.oldestUnpaidDueDate, ago(-10));
      expect(s.overdueAmount, Money.zero);
      expect(db.getCollectTodayList().single.overdueDays, 0);
      expect(db.getDashboardStats().overdueParties, isEmpty);
    });

    test('a payment settles the oldest bill first', () {
      final p = db.saveParty(name: 'Asha');
      gave(p, 1000, daysAgo: 60, dueAgo: 40);
      gave(p, 700, daysAgo: 30, dueAgo: 12);
      gave(p, 300, daysAgo: 3, dueAgo: -20);
      got(p, 1200, daysAgo: 1);

      final s = db.getPartySummary(p)!;
      expect(s.netBalance, const Money.rupees(800));
      expect(s.oldestUnpaidDueDate, ago(12));
      expect(s.overdueAmount, const Money.rupees(500));
      final open = db.getOpenItems(p);
      expect(open.map((o) => o.unpaid), [const Money.rupees(500), const Money.rupees(300)]);
      expect(db.getCollectTodayList().single.overdueDays, 12);
    });

    test('a payment recorded against a bill settles that bill, not an older one', () {
      final p = db.saveParty(name: 'Asha');
      gave(p, 1000, daysAgo: 60, dueAgo: 40);
      final newer = db.createInvoice(
        invoiceType: VoucherType.saleInvoice,
        partyId: p,
        invoiceDate: ago(30),
        dueDate: ago(15),
        placeOfSupplyCode: '27',
        gstApplied: false,
        isInterstate: false,
        items: [riceLine(const Money.rupees(400))],
        paidAmount: const Money.rupees(400),
      );
      expect(newer, isNotEmpty);
      expect(db.getPartySummary(p)!.oldestUnpaidDueDate, ago(40));
      expect(db.getOpenItems(p).single.unpaid, const Money.rupees(1000));
    });

    test('an opening balance is the oldest debt', () {
      final p = db.saveParty(
        name: 'Asha',
        creditDays: 10,
        openingBalance: const Money.rupees(900),
        openingBalanceDate: ago(100),
      );
      gave(p, 500, daysAgo: 20, dueAgo: 5);
      got(p, 300, daysAgo: 2);
      final open = db.getOpenItems(p);
      expect(open.first.unpaid, const Money.rupees(600));
      expect(open.first.dueDate, ago(90), reason: 'no due date given, so credit days count');
      expect(db.getPartySummary(p)!.overdueAmount, const Money.rupees(1100));
    });

    test('money I owe is aged the same way', () {
      final p = db.saveParty(name: 'Supplier', partyType: PartyType.supplier);
      db.addLedgerEntry(
        voucherType: VoucherType.youGot,
        partyId: p,
        amount: const Money.rupees(800),
        entryDate: ago(50),
        dueDate: ago(45),
      );
      gave(p, 300, daysAgo: 10);
      final row = db.getAgingReport(receivables: false).single;
      expect(row.days31To60, const Money.rupees(500));
      expect(row.maxOverdueDays, 45);
    });

    test('aging counts what is really unpaid and adds up to the balance', () {
      final p = db.saveParty(
        name: 'Asha',
        creditDays: 0,
        openingBalance: const Money.rupees(100),
        openingBalanceDate: ago(200),
      );
      gave(p, 1000, daysAgo: 95, dueAgo: 95);
      gave(p, 1000, daysAgo: 70, dueAgo: 70);
      gave(p, 1000, daysAgo: 10, dueAgo: 10);
      gave(p, 1000, daysAgo: 0, dueAgo: -5);
      got(p, 1600, daysAgo: 0);
      final row = db.getAgingReport(receivables: true).single;
      expect(row.days90Plus, Money.zero);
      expect(row.days61To90, const Money.rupees(500));
      expect(row.days1To30, const Money.rupees(1000));
      expect(row.currentAmount, const Money.rupees(1000));
    });

    test('a cancelled or deleted entry is not a debt', () {
      final p = db.saveParty(name: 'Asha');
      final old = gave(p, 1000, daysAgo: 60, dueAgo: 40);
      gave(p, 200, daysAgo: 3, dueAgo: -5);
      db.deleteLedgerEntry(old);
      expect(db.getPartySummary(p)!.hasOverdue, isFalse);
    });

    test('a reminder does not say "due since" for a date still to come', () {
      final p = db.saveParty(name: 'Asha');
      gave(p, 500, daysAgo: 2, dueAgo: -10);
      String text() => ReminderService.buildReminderMessage(
            business: db.getBusinessProfile(),
            partySummary: db.getPartySummary(p)!,
          );
      expect(text(), isNot(contains('Due since')));
      gave(p, 500, daysAgo: 20, dueAgo: 10);
      expect(text(), contains('Due since'));
    });

    test('the payment score includes the opening balance', () {
      final p = db.saveParty(
        name: 'Asha',
        creditDays: 10,
        openingBalance: const Money.rupees(500),
        openingBalanceDate: ago(60),
      );
      got(p, 500, daysAgo: 40);
      final score = db.getPartyPaymentScore(p);
      expect(score.evaluatedBills, 1);
      expect(score.avgDelayDays, 10);
    });

    test('for any mix of entries, open items add up to the balance and nothing older is skipped', () {
      final rnd = Random(7);
      for (var round = 0; round < 25; round++) {
        final p = db.saveParty(name: 'P$round', creditDays: rnd.nextInt(3) * 15);
        for (var i = 0; i < 14; i++) {
          final amount = 1 + rnd.nextInt(900), day = rnd.nextInt(120);
          rnd.nextBool() ? gave(p, amount, daysAgo: day) : got(p, amount, daysAgo: day);
        }
        final s = db.getPartySummary(p)!;
        final open = db.getOpenItems(p);
        expect(
          open.fold(Money.zero, (t, o) => t + o.unpaid),
          s.netBalance.abs(),
          reason: 'round $round',
        );
        expect(open.skip(1).every((o) => o.unpaid == o.amount), isTrue,
            reason: 'only the oldest open item can be partly paid');
        expect(s.oldestUnpaidDueDate, open.isEmpty ? null : open.map((o) => o.dueDate).reduce((a, b) => a.isBefore(b) ? a : b));
        expect(
          s.overdueAmount,
          open.where((o) => o.dueDate.isBefore(today)).fold(Money.zero, (Money t, o) => t + o.unpaid),
        );
      }
    });
  });

  group('Recurring entries (bug 16)', () {
    late String party;
    setUp(() => party = db.saveParty(name: 'Milk home'));

    String rule(DateTime first, String frequency, {DateTime? end, String title = 'Milk'}) =>
        db.saveRecurringKhataRule(
          title: title,
          partyId: party,
          voucherType: VoucherType.youGave,
          amount: const Money.rupees(60),
          frequency: frequency,
          nextRunDate: first,
          endDate: end,
        );
    List<String> dates() => [
          for (final e in db.getEntries(partyId: party).reversed)
            e.entryDate.toIso8601String().substring(0, 10),
        ];

    test('the 31st stays the last day of each month', () {
      rule(DateTime(2025, 1, 31), 'monthly');
      db.postDueRecurringKhataRules(asOfDate: DateTime(2025, 5, 1));
      expect(dates(), ['2025-01-31', '2025-02-28', '2025-03-31', '2025-04-30']);
      expect(db.getRecurringKhataRules().single.nextRunDate, DateTime(2025, 5, 31));
    });

    test('every missed occurrence is posted, once', () {
      rule(DateTime(2025, 3, 1), 'daily');
      final first = db.postDueRecurringKhataRules(asOfDate: DateTime(2025, 3, 5));
      expect(first.posted.length, 5);
      expect(db.postDueRecurringKhataRules(asOfDate: DateTime(2025, 3, 5)).posted, isEmpty);
      expect(dates().length, 5);
    });

    test('posting again after the date was not moved on does not post twice', () {
      final id = rule(DateTime(2025, 3, 1), 'weekly');
      db.postDueRecurringKhataRules(asOfDate: DateTime(2025, 3, 1));
      // As if the app had stopped before moving the date on, in an older version.
      db.db.execute('UPDATE recurring_khata SET next_run_date = ? WHERE id = ?;',
          [DateTime(2025, 3, 1).toIso8601String(), id]);
      final again = db.postDueRecurringKhataRules(asOfDate: DateTime(2025, 3, 1));
      expect(again.posted, isEmpty);
      expect(dates(), ['2025-03-01']);
      expect(db.getRecurringKhataRules().single.nextRunDate, DateTime(2025, 3, 8));
    });

    test('a rule that cannot be posted posts nothing, says why, and does not stop the others', () {
      rule(DateTime(2025, 3, 30), 'daily', title: 'Blocked');
      rule(DateTime(2025, 4, 1), 'daily', title: 'Fine');
      db.lockPeriodUntil(DateTime(2025, 3, 31));
      final result = db.postDueRecurringKhataRules(asOfDate: DateTime(2025, 4, 2));
      expect(result.posted.length, 2);
      expect(result.failed.single.rule.title, 'Blocked');
      expect(result.failed.single.reason, contains('locked'));
      expect(db.getRecurringKhataRules().firstWhere((r) => r.title == 'Blocked').nextRunDate,
          DateTime(2025, 3, 30));
    });

    test('a rule stops after its end date', () {
      rule(DateTime(2025, 3, 1), 'weekly', end: DateTime(2025, 3, 15));
      db.postDueRecurringKhataRules(asOfDate: DateTime(2025, 6, 1));
      expect(dates(), ['2025-03-01', '2025-03-08', '2025-03-15']);
      expect(db.getRecurringKhataRules().single.isActive, isFalse);
    });

    test('editing a rule keeps its month-end day unless the date is changed', () {
      final id = rule(DateTime(2025, 1, 31), 'monthly');
      db.postDueRecurringKhataRules(asOfDate: DateTime(2025, 2, 1)); // next: Feb 28
      final r = db.getRecurringKhataRules().single;
      db.saveRecurringKhataRule(
        id: id,
        title: 'Milk, 2 L',
        partyId: party,
        voucherType: r.voucherType,
        amount: const Money.rupees(120),
        frequency: r.frequency,
        nextRunDate: r.nextRunDate,
      );
      db.postDueRecurringKhataRules(asOfDate: DateTime(2025, 3, 31));
      expect(dates(), ['2025-01-31', '2025-02-28', '2025-03-31']);
    });

    test('the payment mode of the rule is used', () {
      final cash = db.getPaymentAccounts().first;
      db.saveRecurringKhataRule(
        title: 'Collection',
        partyId: party,
        voucherType: VoucherType.youGot,
        amount: const Money.rupees(60),
        frequency: 'monthly',
        nextRunDate: DateTime(2025, 1, 1),
        paymentMode: PaymentMode.upi,
        accountId: cash.id,
      );
      db.postDueRecurringKhataRules(asOfDate: DateTime(2025, 1, 1));
      final LedgerEntry e = db.getEntries(partyId: party).single;
      expect(e.paymentMode, PaymentMode.upi);
      expect(e.accountId, cash.id);
    });
  });
}
