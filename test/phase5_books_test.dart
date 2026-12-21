import 'package:flutter_test/flutter_test.dart';
import 'package:smrt_ledger/core/constants/accounting_constants.dart';
import 'package:smrt_ledger/core/database/ledger_database.dart';
import 'package:smrt_ledger/core/models/bank.dart';
import 'package:smrt_ledger/core/models/bill_draft.dart';
import 'package:smrt_ledger/core/models/books.dart';
import 'package:smrt_ledger/core/models/ledger_entry.dart';
import 'package:smrt_ledger/core/models/money.dart';
import 'package:smrt_ledger/core/services/bank_statement.dart';
import 'package:smrt_ledger/core/services/schedules.dart';
import 'package:smrt_ledger/core/storage/sqlite_engine.dart';

Money rs(num r) => Money.paise((r * 100).round());

/// Accounts, assets, loans, month-end work, approvals and banks (§4 Phase 5), on the real database.
void main() {
  late LedgerDatabase db;
  late String cash, bank, asha, mill;
  var today = DateTime(2026, 12, 21, 10);

  String account(String code) => db.getChartOfAccounts().firstWhere((a) => a.code == code).id;
  Money balance(String code) => db.getTrialBalance().rows.where((r) => r.accountCode == code).fold(
        Money.zero, (t, r) => t + r.debit - r.credit);
  Money money(String id) => db.getPaymentAccounts().firstWhere((a) => a.id == id).currentBalance;
  Money owes(String id) => db.getPartySummary(id)!.netBalance;
  List<LedgerEntry> entries() => [for (final e in db.getEntries()) if (e.narration != 'Start') e];
  void sound() {
    expect(db.getTrialBalance().isBalanced, isTrue);
    expect(db.getBalanceSheet().isBalanced, isTrue);
  }

  final refused = throwsA(isA<FinancialIntegrityException>());

  setUp(() async {
    final session = await SmrtSqliteEngine.openEmpty();
    addTearDown(session.disposeAndWipe);
    db = LedgerDatabase(session.db);
    today = DateTime(2026, 12, 21, 10);
    db.clock = () => today;
    db.initializeNewVault(businessName: 'Rao Traders', stateCode: '27');
    cash = account(SystemAccountCodes.cashDefault);
    bank = account(SystemAccountCodes.bankDefault);
    // What the owner put in, long before anything else here.
    db.saveOwnLines(type: VoucherType.cashIn, date: DateTime(2025, 4, 1), narration: 'Start', lines: [
      EntryLine(accountId: cash, debit: rs(100000)),
      EntryLine(accountId: account(SystemAccountCodes.capital), credit: rs(100000)),
    ]);
    asha = db.saveParty(name: 'Asha');
    mill = db.saveParty(name: 'Mill', partyType: PartyType.supplier);
  });

  group('Depreciation', () {
    FixedAsset asset({DepreciationMethod m = DepreciationMethod.wdv, bool half = false, DateTime? on, num scrap = 0}) =>
        FixedAsset(
          name: 'Van', boughtOn: on ?? DateTime(2024, 4, 1), usedFrom: on ?? DateTime(2024, 4, 1),
          cost: rs(100000), scrap: rs(scrap), method: m, rate: const RateBps(1500), halfYearRule: half, //
        );
    List<Money> charges(FixedAsset a, DateTime until) => [for (final y in Schedules.depreciation(a, until)) y.charge];

    test('on what is left each year', () {
      expect(charges(asset(), DateTime(2027, 3, 31)), [rs(15000), rs(12750), rs(10837.5)]);
    });
    test('the same each year, never below what it should still fetch', () {
      final c = charges(asset(m: DepreciationMethod.slm, scrap: 10000), DateTime(2035, 3, 31));
      expect(c.take(6), List.filled(6, rs(13500)));
      expect(c, hasLength(7));
      expect(c.fold(Money.zero, (t, m) => t + m), rs(90000));
    });
    test('half the rate below 180 days in the first year, the full rate from 180', () {
      // 3 October to 31 March is 180 days, 4 October 179.
      expect(charges(asset(half: true, on: DateTime(2025, 10, 3)), DateTime(2026, 3, 31)), [rs(15000)]);
      expect(charges(asset(half: true, on: DateTime(2025, 10, 4)), DateTime(2026, 3, 31)), [rs(7500)]);
    });
    test('by days in a part of a year', () {
      // 1 April to 30 June 2026: 91 of 365 days.
      expect(charges(asset(on: DateTime(2026, 4, 1)), DateTime(2026, 6, 30)), [rs(3739.73)]);
    });
  });

  group('Loan arithmetic', () {
    Loan loan(LoanMethod m, Money emi, {Money? left, int paid = 0}) => Loan(
          name: 'L', principal: rs(100000), rate: const RateBps(1200), method: m, months: 12, emi: emi,
          startedOn: DateTime(2026, 1, 31), firstDue: DateTime(2026, 1, 31), outstanding: left ?? rs(100000), paidCount: paid, //
        );
    test('the usual bank instalment', () {
      // 1,00,000 at 1% a month for 12 months is 8,884.88, to the next rupee 8,885.
      final emi = Schedules.emi(rs(100000), const RateBps(1200), 12, LoanMethod.reducing);
      expect(emi, rs(8885));
      final plan = Schedules.plan(loan(LoanMethod.reducing, emi));
      expect(plan, hasLength(12));
      expect(plan.first.interest, rs(1000));
      expect(plan.first.principal, rs(7885));
      expect(plan.fold(Money.zero, (t, i) => t + i.principal), rs(100000));
      expect(plan.last.left, Money.zero);
      expect(plan.last.total, lessThan(emi));
      expect(plan[1].due, DateTime(2026, 2, 28));
      expect(plan[2].due, DateTime(2026, 3, 31));
    });
    test('a part payment ends it sooner', () {
      expect(Schedules.plan(loan(LoanMethod.reducing, rs(8885), left: rs(40000), paid: 2)), hasLength(5));
    });
    test('flat, and interest only', () {
      expect(Schedules.emi(rs(100000), const RateBps(1200), 12, LoanMethod.flat), rs(9334));
      final flat = Schedules.plan(loan(LoanMethod.flat, rs(9334)));
      expect(flat, hasLength(12));
      expect(flat.every((i) => i.interest == rs(1000)), isTrue);
      expect(flat.last.left, Money.zero);
      final only = Schedules.plan(loan(LoanMethod.interestOnly, rs(1000)));
      expect(only.take(11).every((i) => i.principal.isZero && i.interest == rs(1000)), isTrue);
      expect(only.last.principal, rs(100000));
    });
  });

  group('Entries with several lines', () {
    test('a journal moves between accounts and parties', () {
      final id = db.saveOwnLines(type: VoucherType.journal, date: today, narration: 'Set off', lines: [
        EntryLine(accountId: account(SystemAccountCodes.sundryCreditors), partyId: mill, debit: rs(300)),
        EntryLine(accountId: account(SystemAccountCodes.sundryDebtors), partyId: asha, credit: rs(250)),
        EntryLine(accountId: account(SystemAccountCodes.directIncome), credit: rs(50)),
      ]);
      expect(owes(mill), rs(300));
      expect(owes(asha), rs(-250));
      expect(db.getEntries(partyId: asha).single.id, id);
      expect(db.getPartyLedgerRows(mill).last.runningBalance, rs(300));
      sound();

      db.saveOwnLines(id: id, type: VoucherType.journal, date: today, lines: [
        EntryLine(accountId: '', partyId: mill, debit: rs(100)),
        EntryLine(accountId: account(SystemAccountCodes.directIncome), credit: rs(100)),
      ]);
      expect(owes(mill), rs(100));
      expect(owes(asha), Money.zero);
      sound();
      db.deleteLedgerEntry(id);
      expect(owes(mill), Money.zero);
      db.restoreLedgerEntry(id);
      expect(owes(mill), rs(100));
      sound();
    });

    test('what does not add up or makes no sense is refused', () {
      final income = account(SystemAccountCodes.directIncome);
      void post(VoucherType t, List<EntryLine> l) => db.saveOwnLines(type: t, date: today, lines: l);
      expect(() => post(VoucherType.journal, [EntryLine(accountId: cash, debit: rs(5)), EntryLine(accountId: income, credit: rs(4))]), refused);
      expect(() => post(VoucherType.contra, [EntryLine(accountId: cash, debit: rs(5)), EntryLine(accountId: income, credit: rs(5))]), refused);
      expect(() => post(VoucherType.cashOut, [EntryLine(accountId: cash, debit: rs(5)), EntryLine(accountId: income, credit: rs(5))]), refused);
      expect(
        () => post(VoucherType.journal, [
          EntryLine(accountId: account(SystemAccountCodes.sundryDebtors), debit: rs(5)),
          EntryLine(accountId: income, credit: rs(5)),
        ]),
        refused,
      );
      db.lockPeriodUntil(DateTime(2026, 12, 21));
      expect(() => post(VoucherType.journal, [EntryLine(accountId: cash, debit: rs(5)), EntryLine(accountId: income, credit: rs(5))]),
          throwsA(isA<Exception>()));
      expect(entries().where((e) => e.hasOwnLines), isEmpty);
    });

    test('an ordinary edit cannot replace the lines', () {
      final id = db.saveOwnLines(type: VoucherType.cashOut, date: today, lines: [
        EntryLine(accountId: account(SystemAccountCodes.bankCharges), debit: rs(10)),
        EntryLine(accountId: account(SystemAccountCodes.purchases), debit: rs(90)),
        EntryLine(accountId: cash, credit: rs(100)),
      ]);
      expect(money(cash), rs(99900));
      expect(() => db.updateLedgerEntry(id: id, amount: rs(5), entryDate: today, paymentMode: PaymentMode.cash, referenceNo: '', category: '', narration: ''), refused);
      expect(db.getEntryLines(id), hasLength(3));
    });
  });

  group('Assets', () {
    String van({AssetSource source = AssetSource.paid, Money written = Money.zero}) => db.saveAsset(
          FixedAsset(
            name: 'Van', boughtOn: DateTime(2025, 4, 1), usedFrom: DateTime(2025, 4, 1), cost: rs(50000),
            rate: const RateBps(1500), openingWrittenOff: written,
            openingOn: source == AssetSource.opening ? DateTime(2026, 3, 31) : null, //
          ),
          source: source,
          moneyAccountId: cash,
        );

    test('bought, written off once, sold with its profit or loss, and the sale undone', () {
      final id = van();
      expect(money(cash), rs(50000));
      expect(db.getMonthEndWork().single.amount, rs(7500));
      expect(db.postMonthEndWork(), 1);
      expect(db.postMonthEndWork(), 0);
      expect(db.getAssets().single.bookValue, rs(42500));
      sound();

      db.sellAsset(id, on: DateTime(2026, 12, 21), amount: rs(40000), moneyAccountId: cash);
      expect(money(cash), rs(90000));
      expect(balance(SystemAccountCodes.accumulatedDepreciation), Money.zero);
      expect(balance(SystemAccountCodes.fixedAssets), Money.zero);
      // 42,500 less 265 of 365 days at 15% is 37,871.58.
      expect(balance(SystemAccountCodes.assetProfit), rs(-2128.42));
      sound();

      final dep = entries().firstWhere((e) => e.category == 'Depreciation');
      expect(() => db.deleteLedgerEntry(dep.id), refused);
      db.undoAssetSale(id);
      expect(money(cash), rs(50000));
      expect(db.getAssets().single.isSold, isFalse);
      sound();
    });

    test('an old asset comes in with what was written off, and can be removed as a whole', () {
      final id = van(source: AssetSource.opening, written: rs(7500));
      expect(money(cash), rs(100000));
      expect(db.getAssets().single.bookValue, rs(42500));
      expect(db.getMonthEndWork(), isEmpty);
      final first = entries().single;
      expect(() => db.deleteLedgerEntry(first.id), refused);
      db.setMadeForRemoved('asset:$id', removed: true);
      expect(db.getAssets(), isEmpty);
      expect(balance(SystemAccountCodes.fixedAssets), Money.zero);
      expect(() => db.restoreLedgerEntry(first.id), refused);
      sound();
      db.setMadeForRemoved(db.getRemoved('asset').single.madeFor, removed: false);
      expect(db.getAssets().single.bookValue, rs(42500));
      sound();
      db.setMadeForRemoved('asset:$id', removed: true);
      db.purgeFromRecycleBin(first.id);
      expect(db.getRemoved('asset'), isEmpty);
      sound();
    });

    test('the way it is worked out stays once something is written off', () {
      final id = van();
      db.postMonthEndWork();
      final a = db.getAssets().single;
      FixedAsset with_(RateBps r) => FixedAsset(
          id: id, name: 'White van', accountId: a.accountId, boughtOn: a.boughtOn, usedFrom: a.usedFrom, cost: a.cost, rate: r);
      expect(() => db.saveAsset(with_(const RateBps(2000))), refused);
      db.saveAsset(with_(a.rate));
      expect(db.getAssets().single.name, 'White van');
    });
  });

  group('Loans', () {
    Loan draft({bool taken = true}) => Loan(
          name: 'HDFC', isTaken: taken, moneyAccountId: bank, principal: rs(100000), rate: const RateBps(1200), months: 12,
          emi: rs(8885), startedOn: DateTime(2026, 10, 1), firstDue: DateTime(2026, 11, 5), //
        );
    test('comes in less charges, gets smaller with each instalment, and closes at nothing', () {
      final id = db.addLoan(draft(), charges: rs(1000));
      expect(money(bank), rs(99000));
      expect(db.getLoans().single.outstanding, rs(100000));
      final first = Schedules.plan(db.getLoans().single).first;
      final paid = db.payLoan(id, date: today, principal: first.principal, interest: first.interest, moneyAccountId: bank);
      var l = db.getLoans().single;
      expect(l.outstanding, rs(92115));
      expect(l.interestSoFar, rs(1000));
      expect(l.nextDue, DateTime(2026, 12, 5));
      expect(balance(SystemAccountCodes.interestPaid), rs(1000));
      sound();
      expect(() => db.closeLoan(id), refused);
      db.payLoan(id, date: today, principal: rs(92115), interest: Money.zero, moneyAccountId: bank, isExtra: true);
      db.closeLoan(id);
      l = db.getLoans().single;
      expect(l.paidCount, 1);
      expect(l.isClosed, isTrue);
      expect(() => db.payLoan(id, date: today, principal: rs(1), interest: Money.zero, moneyAccountId: bank), refused);
      db.deleteLedgerEntry(paid);
      expect(db.getLoans().single.outstanding, rs(7885));
      sound();
    });
    test('money lent earns interest', () {
      final id = db.addLoan(draft(taken: false));
      expect(money(bank), rs(-100000));
      db.payLoan(id, date: today, principal: rs(7885), interest: rs(1000), moneyAccountId: bank);
      expect(money(bank), rs(-91115));
      expect(db.getLoans().single.outstanding, rs(92115));
      expect(balance(SystemAccountCodes.interestIncome), rs(-1000));
      sound();
    });
    test('an instalment below the interest is refused', () {
      expect(
        () => db.addLoan(Loan(
            name: 'X', principal: rs(100000), moneyAccountId: bank, rate: const RateBps(1200), months: 12, emi: rs(900),
            startedOn: today, firstDue: today)),
        refused,
      );
    });
  });

  group('Costs of other months', () {
    test('insurance paid for a year counts month by month', () {
      final id = db.addSpreadCost(
        SpreadCost(name: 'Insurance', kind: SpreadKind.prepaid, category: 'Rent', total: rs(1000), firstMonth: DateTime(2026, 9), months: 12),
        paidOn: DateTime(2026, 9, 10), moneyAccountId: cash, //
      );
      expect(money(cash), rs(99000));
      expect(db.getProfitAndLoss().netProfit, Money.zero);
      expect(db.getMonthEndWork(), hasLength(3), reason: 'September, October and November are over');
      expect(db.postMonthEndWork(), 3);
      expect(db.postMonthEndWork(), 0);
      expect(db.getProfitAndLoss().netProfit, rs(-250));
      expect(db.getSpreadCosts().single.left, rs(750));

      // Deleting October's part makes exactly that month due again.
      final october = entries().firstWhere((e) => e.entryDate == DateTime(2026, 10, 31));
      db.deleteLedgerEntry(october.id);
      expect(db.getMonthEndWork().single.day, DateTime(2026, 10, 31));
      expect(db.postMonthEndWork(), 1);

      db.stopSpread(id, on: today);
      expect(db.getProfitAndLoss().netProfit, rs(-1000));
      expect(balance(SystemAccountCodes.prepaidExpenses), Money.zero);
      sound();
    });
    test('income received in advance', () {
      db.addSpreadCost(
        SpreadCost(name: 'Yearly service', kind: SpreadKind.incomeInAdvance, category: 'Service', total: rs(1200), firstMonth: DateTime(2026, 11), months: 12),
        paidOn: today, moneyAccountId: bank, //
      );
      expect(db.getProfitAndLoss().netProfit, Money.zero);
      db.postMonthEndWork();
      expect(db.getProfitAndLoss().netProfit, rs(100));
      sound();
    });
    test('electricity owed for November, paid in December with a little more', () {
      final id = db.addSpreadCost(SpreadCost(
          name: 'Electricity', kind: SpreadKind.accrued, category: 'Electricity', total: rs(500), firstMonth: DateTime(2026, 11)));
      expect(db.getProfitAndLoss(endDate: DateTime(2026, 11, 30)).netProfit, rs(-500));
      db.payAccrued(id, date: today, amount: rs(530), moneyAccountId: cash);
      expect(balance(SystemAccountCodes.accruedExpenses), Money.zero);
      expect(db.getProfitAndLoss().netProfit, rs(-530));
      expect(() => db.payAccrued(id, date: today, amount: rs(1), moneyAccountId: cash), refused);
      sound();
    });
  });

  group('Categories, cost centres and accounts', () {
    test('a sub-category uses the account chosen for it or for the one above', () {
      final own = db.saveLedgerAccount(code: db.nextAccountCode(AccountGroup.expenses), name: 'Vehicles', group: AccountGroup.expenses, subGroup: 'Indirect Expenses');
      final top = db.saveCategory(EntryCategory(name: 'Vehicle', accountId: own));
      db.saveCategory(EntryCategory(name: 'Tyres', parentId: top));
      expect(() => db.saveCategory(EntryCategory(name: 'tyres', parentId: top)), refused);
      final e = db.addLedgerEntry(voucherType: VoucherType.cashOut, amount: rs(700), entryDate: today, accountId: cash, category: 'Vehicle: Tyres');
      expect(db.getEntryLines(e).firstWhere((l) => l.debit.isPositive).accountId, own);
      db.saveCategory(EntryCategory(id: top, name: 'Transport', accountId: own));
      expect(entries().single.category, 'Transport: Tyres');
      expect(() => db.archiveAccount(own), refused);
      sound();
    });
    test('an entry counts for a cost centre, and tags are kept once', () {
      final c = db.saveCostCentre(name: 'Shop 2');
      expect(() => db.saveCostCentre(name: 'shop 2'), refused);
      final e = db.addLedgerEntry(voucherType: VoucherType.cashOut, amount: rs(7), entryDate: today, accountId: cash, category: 'Rent');
      db.setEntryMarks(e, costCentreId: c, tags: 'diwali, , fair,diwali');
      expect(entries().single.costCentreId, c);
      expect(db.getTags(), ['diwali', 'fair']);
    });
    test('each partner gets an account for capital and one for drawings', () {
      db.addPartner('Meera');
      expect(db.getChartOfAccounts().where((a) => a.name.startsWith('Meera')), hasLength(2));
    });
  });

  test('an expense that waits is not in the books until someone says yes', () {
    final id = db.askForExpense(amount: rs(400), day: today, category: 'Travel', accountId: cash);
    final no = db.askForExpense(amount: rs(999), day: today, category: 'Travel', accountId: cash);
    expect(money(cash), rs(100000));
    expect(db.getPendingExpenses(), hasLength(2));
    db.answerExpense(id, approve: true);
    db.answerExpense(no, approve: false, answer: 'No bill');
    expect(money(cash), rs(99600));
    expect(() => db.answerExpense(id, approve: true), refused);
    expect(db.getPendingExpenses(), isEmpty);
    expect(db.getPendingExpenses(onlyWaiting: false).map((p) => p.status).toSet(), {'approved', 'refused'});
    sound();
  });

  test('bills of small suppliers: 15 days, or as agreed up to 45', () {
    db.db.execute("UPDATE parties SET is_msme = 1, msme_kind = 'micro' WHERE id = ?;", [mill]);
    db.saveBill(BillDraft(
      type: VoucherType.purchaseBill, partyId: mill, date: DateTime(2026, 12, 1), dueDate: DateTime(2027, 2, 1), number: 'M1',
      lines: [BillLine(name: 'Flour', quantity: QtyMilli.one, rate: rs(500))], //
    ));
    expect(db.getMsmeBills().single.lastDay, DateTime(2026, 12, 16));
    expect(db.getMsmeBills().single.daysLeft(today), -5);
    db.db.execute('UPDATE parties SET msme_agreement = 1 WHERE id = ?;', [mill]);
    expect(db.getMsmeBills().single.lastDay, DateTime(2027, 1, 15));
    db.db.execute("UPDATE parties SET msme_kind = 'medium' WHERE id = ?;", [mill]);
    expect(db.getMsmeBills(), isEmpty);
  });

  group('Reading a statement', () {
    BankStatement read(List<List<String>> rows) {
      final t = BankStatementReader.findTable(rows)!;
      return BankStatementReader.read(rows.skip(t.row + 1).toList(), t.columns);
    }

    test('separate columns for money out and in, with lines above the table', () {
      final s = read([
        ['HDFC BANK Ltd.', '', '', '', '', '', ''],
        ['Date', 'Narration', 'Chq./Ref.No.', 'Value Dt', 'Withdrawal Amt.', 'Deposit Amt.', 'Closing Balance'],
        ['01/12/26', 'UPI-ASHA-asha@ok', '0000634512', '01/12/26', '', '1,250.50', '11,250.50'],
        ['', 'PAYMENT FOR RICE', '', '', '', '', ''],
        ['02/12/26', 'NEFT DR MILL', 'N1', '02/12/26', '250.50', '', '11,000.00'],
        ['Statement summary', '', '', '', '', '', ''],
      ]);
      expect(s.problems, isEmpty);
      expect(s.lines.map((l) => l.amount), [rs(1250.5), rs(-250.5)]);
      expect(s.lines.first.description, 'UPI-ASHA-asha@ok PAYMENT FOR RICE');
      expect(s.lines.first.day, DateTime(2026, 12));
      expect(s.lines.last.balance, rs(11000));
    });
    test('one amount with Dr or Cr, the newest first', () {
      final s = read([
        ['Txn Date', 'Description', 'Amount', 'Dr / Cr', 'Balance'],
        ['03-Dec-2026', 'SMS CHGS', '17.70', 'DR', '982.30 Cr'],
        ['01-Dec-2026', 'BY CASH', '1,000.00', 'CR', '1,000.00 Cr'],
      ]);
      expect(s.lines.map((l) => l.amount), [rs(1000), rs(-17.7)]);
      expect(s.lines.last.balance, rs(982.3));
    });
    test('dates and amounts in the ways banks write them', () {
      expect(BankStatementReader.day('2026-11-03'), DateTime(2026, 11, 3));
      expect(BankStatementReader.day('3 Nov 2026'), DateTime(2026, 11, 3));
      expect(BankStatementReader.day('46329'), DateTime(2026, 11, 3));
      expect(BankStatementReader.day('31/02/2026'), isNull);
      expect(BankStatementReader.day('Total'), isNull);
      expect(BankStatementReader.amount('(300.00)').money, rs(-300));
      expect(BankStatementReader.amount('-₹1,250').money, rs(-1250));
      expect(BankStatementReader.amount('500.00 Dr').isCredit, isFalse);
      expect(BankStatementReader.amount('Rs. 1,00,000.00').money, rs(100000));
    });
  });

  group('Bank and books', () {
    BankLine line(int d, String text, num amount, {num? balance, String ref = ''}) => BankLine(
        id: '', day: DateTime(2026, 12, d), description: text, reference: ref, amount: rs(amount), balance: balance == null ? null : rs(balance));
    String got(int d, num amount, {String ref = '', String? from}) => db.addLedgerEntry(
        voucherType: VoucherType.youGot, amount: rs(amount), entryDate: DateTime(2026, 12, d), partyId: from ?? asha, accountId: bank, referenceNo: ref);

    test('the same statement twice adds nothing, two equal lines in one stay two', () {
      final lines = [line(1, 'TEA', -10), line(1, 'TEA', -10), line(2, 'X', 5)];
      expect(db.importBankLines(bank, lines), (added: 3, known: 0));
      expect(db.importBankLines(bank, [...lines, line(3, 'NEW', 7)]), (added: 1, known: 3));
      db.undoLastImport(bank);
      expect(db.getBankLines(bank), hasLength(3));
    });

    test('matches by reference first, is unsure when two fit, and follows changes of the entry', () {
      final a = got(1, 500, ref: 'UTR12345');
      final b = got(2, 500);
      got(3, 80);
      got(4, 80, from: mill);
      db.importBankLines(bank, [line(2, 'NEFT UTR12345', 500), line(3, 'CASH DEP', 500), line(5, 'UPI', 80)]);
      final s = db.suggestBankMatches(bank);
      final lines = {for (final l in db.getBankLines(bank)) l.description: l.id};
      expect(s[lines['NEFT UTR12345']]!.entry!.voucherId, a);
      expect(s[lines['NEFT UTR12345']]!.isSure, isTrue);
      expect(s[lines['UPI']]!.isSure, isFalse);
      db.autoMatchBankLines(bank);
      expect(db.getUnmatchedMovements(bank).map((m) => m.voucherId), isNot(contains(a)));

      db.matchBankLine(lines['CASH DEP']!, [b]);
      expect(() => db.matchBankLine(lines['UPI']!, [b]), refused);
      db.updateLedgerEntry(id: b, amount: rs(499), entryDate: DateTime(2026, 12, 2), accountId: bank, paymentMode: PaymentMode.cash, referenceNo: '', category: '', narration: '');
      expect(db.getBankLines(bank).firstWhere((l) => l.description == 'CASH DEP').isMatched, isFalse);
      db.deleteLedgerEntry(a);
      expect(db.getBankLines(bank).any((l) => l.isMatched), isFalse);
    });

    test('one line can stand for several entries', () {
      final a = got(1, 300), b = got(1, 200, from: mill);
      db.importBankLines(bank, [line(2, 'BULK', 500)]);
      final id = db.getBankLines(bank).single.id;
      expect(() => db.matchBankLine(id, [a]), refused);
      db.matchBankLine(id, [a, b]);
      expect(db.getBankLines(bank).single.matches, hasLength(2));
      expect(() => db.undoLastImport(bank), refused);
    });

    test('makes the entry from the line, and knows the next one', () {
      db.importBankLines(bank, [line(1, 'ACH RENT SHARMA', -900), line(2, 'INT PD', 12), line(3, 'ATM', -100), line(4, 'UPI ASHA RAO', 50)]);
      final lines = {for (final l in db.getBankLines(bank)) l.description: l.id};
      expect(db.suggestBankMatches(bank)[lines['INT PD']]!.category, 'Bank interest');
      expect(db.suggestBankMatches(bank)[lines['UPI ASHA RAO']]!.partyId, asha);
      db.entryFromBankLine(lines['ACH RENT SHARMA']!, category: 'Rent', remember: 'rent sharma');
      db.entryFromBankLine(lines['INT PD']!, category: 'Bank interest');
      db.entryFromBankLine(lines['ATM']!, otherAccountId: cash);
      db.entryFromBankLine(lines['UPI ASHA RAO']!, partyId: asha);
      expect(balance(SystemAccountCodes.interestIncome), rs(-12));
      expect(money(cash), rs(100100));
      expect(money(bank), rs(-938));
      expect(owes(asha), rs(-50));
      expect(db.getBankLines(bank).every((l) => l.isMatched), isTrue);
      db.importBankLines(bank, [line(20, 'ACH RENT SHARMA JAN', -900)]);
      expect(db.suggestBankMatches(bank).values.single.category, 'Rent');
      sound();
    });

    test('the reconciliation explains the difference', () {
      got(1, 1000, ref: 'UTR777');
      db.addLedgerEntry(voucherType: VoucherType.youGave, amount: rs(300), entryDate: DateTime(2026, 12, 3), partyId: mill, accountId: bank, paymentMode: PaymentMode.cheque, referenceNo: '000111');
      db.importBankLines(bank, [line(1, 'NEFT UTR777', 1000, balance: 1000), line(4, 'SMS CHGS', -18, balance: 982)]);
      db.autoMatchBankLines(bank);
      final p = db.getBankPosition(bank, today);
      expect(p.books, rs(700));
      expect(p.moneyOutNotAtBank, rs(300));
      expect(p.notInBooks, rs(-18));
      expect(p.bank, rs(982));
      expect(p.difference, Money.zero);
    });
  });
}
