import 'package:flutter_test/flutter_test.dart';
import 'package:smrt_ledger/core/constants/accounting_constants.dart';
import 'package:smrt_ledger/core/database/ledger_database.dart';
import 'package:smrt_ledger/core/models/bill_draft.dart';
import 'package:smrt_ledger/core/models/books.dart';
import 'package:smrt_ledger/core/models/item.dart';
import 'package:smrt_ledger/core/models/money.dart';
import 'package:smrt_ledger/core/models/report_spec.dart';
import 'package:smrt_ledger/core/models/report_table.dart';
import 'package:smrt_ledger/core/services/gst_dates.dart';
import 'package:smrt_ledger/core/storage/sqlite_engine.dart';

Money rs(num r) => Money.paise((r * 100).round());

/// Registers, statements, own reports, forecast and alerts (§4 Phase 5), on the real database.
void main() {
  late LedgerDatabase db;
  late String cash, bank, asha, bala, mill, tea;
  // The open items count days from the real clock, so everything here is dated around it.
  final now = DateTime.now();
  DateTime ago(int days) => DateTime(now.year, now.month, now.day - days);

  String account(String code) => db.getChartOfAccounts().firstWhere((a) => a.code == code).id;

  String bill(VoucherType type, String party, num qty, num rate, DateTime day, {String no = '', num discount = 0, DateTime? due, String? item}) =>
      db.saveBill(BillDraft(
        type: type, partyId: party, date: day, dueDate: due, number: no, roundOff: false,
        lines: [BillLine(itemId: item ?? tea, name: 'Tea', quantity: QtyMilli((qty * 1000).round()), rate: rs(rate), discountFlat: rs(discount), gstRate: const RateBps(500))], //
      ));

  /// The rows with the first cell [name].
  List<Object?> row(ReportTable t, String name) => t.rows.firstWhere((r) => '${r.first}'.trim() == name);

  setUp(() async {
    final session = await SmrtSqliteEngine.openEmpty();
    addTearDown(session.disposeAndWipe);
    db = LedgerDatabase(session.db);
    db.initializeNewVault(businessName: 'Rao Traders', stateCode: '27', gstEnabled: true, openingCashBalance: rs(5000));
    cash = account(SystemAccountCodes.cashDefault);
    bank = account(SystemAccountCodes.bankDefault);
    asha = db.saveParty(name: 'Asha', stateCode: '27', areaRoute: 'North');
    bala = db.saveParty(name: 'Bala', stateCode: '27', areaRoute: 'South');
    mill = db.saveParty(name: 'Mill', partyType: PartyType.supplier, stateCode: '27');
    tea = db.saveItem(Item(name: 'Tea', salePrice: rs(100), gstRate: const RateBps(500)));
    bill(VoucherType.purchaseBill, mill, 100, 60, now, no: 'M1');
    final first = bill(VoucherType.saleInvoice, asha, 10, 100, now, discount: 100);
    bill(VoucherType.saleInvoice, bala, 5, 100, now);
    db.saveBill(BillDraft(
      type: VoucherType.salesReturn, partyId: asha, date: now, sourceId: first, roundOff: false,
      lines: [BillLine(itemId: tea, name: 'Tea', quantity: const QtyMilli(2000), rate: rs(90), gstRate: const RateBps(500))], //
    ));
    db.addLedgerEntry(voucherType: VoucherType.youGot, amount: rs(300), entryDate: now, partyId: bala, accountId: bank);
    db.addLedgerEntry(voucherType: VoucherType.cashOut, amount: rs(250), entryDate: now, accountId: cash, category: 'Rent & Utilities');
  });

  ReportSpec preset(List<ReportSpec> l, String title) => l.firstWhere((s) => s.title == title);

  test('the sales register counts returns as less, and adds up to the books', () {
    final t = db.runReport(preset(ReportPresets.sales, 'Sales register'), from: ago(1), to: now);
    expect(t.rows, hasLength(3));
    final before = t.columns.indexWhere((c) => c.title == 'Before tax'), total = t.columns.indexWhere((c) => c.title == 'Total');
    // 900 + 500 − 180.
    expect(t.totals![before], rs(1220));
    expect(t.totals![total], rs(1281));
    expect(db.getProfitAndLoss().totalSales, rs(1220));
    expect(t.ids.every((i) => i!.startsWith('bill:')), isTrue);
  });

  test('by item, party and area, largest first, and a line opens into its records', () {
    final items = db.runReport(preset(ReportPresets.sales, 'Sales by item'), from: ago(1), to: now);
    expect(items.rows.single.take(4), ['Tea', 3, const QtyMilli(13000), 'PCS']);
    final area = db.runReport(preset(ReportPresets.sales, 'Sales by area'), from: ago(1), to: now);
    expect(area.rows.map((r) => r.first), ['North', 'South']);
    final open = ReportSpec.fromJson('', 'x', const ReportSpec(title: 'x', source: ReportSource.sales, columns: [ReportField.number]).toJson());
    expect(open.columns, [ReportField.number]);
    expect(area.ids.first, contains('North'));
    final staff = db.runReport(preset(ReportPresets.sales, 'Sales by staff'), from: ago(1), to: now);
    expect(staff.rows.single.first, isNotEmpty);
  });

  test('filters, order, and saving a report of one’s own', () {
    const spec = ReportSpec(
      title: 'Big bills', source: ReportSource.sales, columns: [ReportField.party, ReportField.total],
      filters: [ReportFilter(ReportField.total, FilterRule.atLeast, '500'), ReportFilter(ReportField.party, FilterRule.isNot, 'Bala')],
      sortBy: ReportField.total, descending: true, period: 'year', //
    );
    expect(db.runReport(spec, from: ago(1), to: now).rows.single, ['Asha', rs(945)]);
    final id = db.saveReport(spec);
    final back = db.getSavedReports().single;
    expect(back.toJson(), spec.toJson());
    expect(back.title, 'Big bills');
    db.saveReport(back.copyWith(title: 'Bigger bills'));
    expect(db.getSavedReports().single.title, 'Bigger bills');
    db.deleteReport(id);
    expect(db.getSavedReports(), isEmpty);
    expect(() => db.saveReport(spec.copyWith(title: ' ')), throwsA(isA<FinancialIntegrityException>()));
  });

  test('tags and cost centres can be filtered and grouped', () {
    final shop = db.saveCostCentre(name: 'Shop 2');
    final e = db.getEntries().firstWhere((e) => e.voucherType == VoucherType.cashOut);
    db.setEntryMarks(e.id, costCentreId: shop, tags: 'fair, stall');
    final t = db.runReport(preset(ReportPresets.expenses, 'Expenses by cost centre'), from: ago(1), to: now);
    expect(t.rows.firstWhere((r) => r.first == 'Shop 2').last, rs(250));
    const tagged = ReportSpec(
        title: 't', source: ReportSource.entries, columns: [ReportField.number, ReportField.moneyOut], filters: [ReportFilter(ReportField.tags, FilterRule.isExactly, 'stall')]);
    expect(db.runReport(tagged, from: ago(1), to: now).rows.single.last, rs(250));
    expect(db.getFieldValues(ReportSource.entries, ReportField.tags), ['fair', 'stall']);
  });

  test('cash book, bank book and statement run from the opening to the closing balance', () {
    final book = db.getAccountBook(accountId: cash, from: ago(0), to: now);
    expect(book.totals!.last, db.getPaymentAccounts().firstWhere((a) => a.id == cash).currentBalance);
    expect(book.rows.last[4], rs(250));
    final statement = db.getAccountBook(partyId: asha, from: ago(5), to: now);
    expect(statement.rows.first.last, Money.zero);
    expect(statement.totals!.last, db.getPartySummary(asha)!.netBalance);
    expect(statement.rows, hasLength(3));
    final later = db.getAccountBook(partyId: asha, from: DateTime(now.year, now.month, now.day + 1), to: DateTime(now.year + 1));
    expect(later.rows.single.last, db.getPartySummary(asha)!.netBalance);
    final sales = db.getAccountBook(accountId: account(SystemAccountCodes.sales), to: now);
    expect(sales.totals!.last, rs(1400));
  });

  test('profit and loss next to the time before, with the same result as the books', () {
    final t = db.getProfitTable([(from: ago(0), to: now), (from: ago(30), to: ago(1))]);
    final p = db.getProfitAndLoss(startDate: ago(0), endDate: now);
    expect(t.totals, ['Net profit', p.netProfit, Money.zero, p.netProfit]);
    expect(row(t, 'Sales')[1], rs(1220));
    expect(row(t, 'Gross profit')[1], p.grossProfit);
    expect(row(t, 'Expenses')[1], rs(250));
  });

  test('the balance sheet is the same on both sides', () {
    final t = db.getBalanceSheetTable([now, ago(400)]);
    expect(row(t, 'What the business has')[1], t.totals![1]);
    expect(row(t, 'What the business has')[2], Money.zero);
    final trial = db.getTrialBalanceTable(now);
    expect(trial.totals![3], trial.totals![4]);
  });

  test('cash flow explains the change in cash and bank', () {
    db.saveAsset(
      FixedAsset(name: 'Van', boughtOn: ago(0), usedFrom: ago(0), cost: rs(1000), rate: const RateBps(1500)),
      moneyAccountId: cash,
    );
    db.addLoan(
      Loan(name: 'HDFC', moneyAccountId: bank, principal: rs(2000), rate: const RateBps(1200), months: 12, emi: rs(180), startedOn: ago(0), firstDue: DateTime(now.year, now.month, now.day + 3)),
    );
    final t = db.getCashFlow(ago(0), now);
    Money sum(String n) => row(t, n)[1]! as Money;
    expect(sum('Received from customers'), rs(300));
    expect(sum('From buying and selling assets'), rs(-1000));
    expect(sum('Loan: HDFC'), rs(2000));
    final change = [for (final i in t.bold.skip(1)) t.rows[i][1]! as Money].fold(Money.zero, (a, b) => a + b);
    expect(sum('Cash and bank at the start') + change, t.totals![1]);
    expect(t.totals![1], db.getPaymentAccounts().fold<Money>(Money.zero, (a, b) => a + b.currentBalance));
  });

  test('what was cancelled or deleted, with the reason', () {
    final e = db.getEntries().firstWhere((e) => e.voucherType == VoucherType.cashOut);
    db.deleteLedgerEntry(e.id, reason: 'Entered twice');
    final t = db.getUndoneTable(ago(1), now);
    expect(t.rows.single[5], 'Deleted');
    expect(t.rows.single.last, 'Entered twice');
  });

  test('today on the first page counts money, not kinds of entries', () {
    db.saveOwnLines(type: VoucherType.cashIn, date: now, lines: [
      EntryLine(accountId: cash, debit: rs(40)),
      EntryLine(accountId: account(SystemAccountCodes.interestIncome), credit: rs(40)),
    ]);
    db.addLedgerEntry(voucherType: VoucherType.contra, amount: rs(500), entryDate: now, accountId: cash, toAccountId: bank);
    final s = db.getDashboardStats();
    expect(s.todayCollections, rs(340));
    expect(s.todayExpenses, rs(250));
    expect(s.monthInflow, rs(340));
    expect(s.monthOutflow, rs(250));
  });

  test('the forecast takes what is due, loans and regular costs on their day', () {
    bill(VoucherType.saleInvoice, asha, 1, 100, ago(40), due: ago(10));
    db.addLoan(
      Loan(name: 'L', moneyAccountId: bank, principal: rs(1200), rate: RateBps.zero, months: 12, emi: rs(100), startedOn: ago(1), firstDue: DateTime(now.year, now.month, now.day + 8)),
    );
    final f = db.getForecast();
    expect(f, hasLength(4));
    expect(f.first.moneyIn, rs(105));
    expect(f[1].moneyOut, rs(100));
    final have = db.getDashboardStats().totalCashAndBank;
    expect(f.last.left, f.fold<Money>(have, (t, s) => t + s.moneyIn - s.moneyOut));
  });

  test('alerts say what needs a look', () {
    bill(VoucherType.saleInvoice, asha, 1, 100, ago(40), due: ago(10));
    db.askForExpense(amount: rs(9), day: now, category: 'Travel');
    final kinds = {for (final a in db.getAlerts()) a.kind};
    expect(kinds, containsAll(['overdue', 'approval']));
    expect(kinds, isNot(contains('loan')));
  });

  test('GST last days', () {
    List<String> due(DateTime d, {bool composition = false, bool quarterly = false, String state = '27', int days = 31}) => [
          for (final g in GstDates.upcoming(d, days: days, composition: composition, quarterly: quarterly, stateCode: state))
            '${g.name} ${g.lastDay.month}-${g.lastDay.day}',
        ];
    expect(due(DateTime(2026, 12, 1), days: 30), ['GSTR-1 12-11', 'GSTR-3B 12-20', 'GSTR-9 12-31']);
    expect(due(DateTime(2027, 1, 12), quarterly: true, days: 15), ['GSTR-1 1-13', 'GSTR-3B 1-22']);
    expect(due(DateTime(2027, 1, 14), quarterly: true, state: '07', days: 15), ['GSTR-3B 1-24']);
    expect(due(DateTime(2027, 2, 1), quarterly: true, days: 27), ['PMT-06 2-25']);
    expect(due(DateTime(2027, 1, 1), composition: true, days: 30), ['CMP-08 1-18']);
    expect(due(DateTime(2027, 6, 1), composition: true, days: 29), ['GSTR-4 6-30']);
    expect(GstDates.upcoming(DateTime(2027, 1, 12), composition: false, quarterly: true, stateCode: '27').first.about, 'Sales of October to December 2026');
  });
}
