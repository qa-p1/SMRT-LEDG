part of 'ledger_controller.dart';

/// Reports and what the first page shows. They cover the whole business; what it earns needs the
/// permission to see profit.
extension ReportActions on LedgerController {
  static const _totals = Access(balances: true, wholeBusiness: true);
  static const _profit = Access(balances: true, profit: true, wholeBusiness: true);

  bool get canSeeProfitReports => canViewProfit && canViewBusinessTotals;

  static Access _needs(ReportSource s) => s == ReportSource.accounts ? _profit : _totals;

  ReportTable? runReport(ReportSpec spec, {DateTime? from, DateTime? to}) =>
      _reader(_needs(spec.source))?.runReport(spec, from: from, to: to);

  List<String> getFieldValues(ReportSource source, ReportField field) =>
      _reader(_needs(source))?.getFieldValues(source, field) ?? const [];

  List<ReportSpec> get savedReports => canViewBusinessTotals
      ? [
          for (final s in _reader(_totals)?.getSavedReports() ?? const <ReportSpec>[])
            if (s.source != ReportSource.accounts || canViewProfit) s,
        ]
      : const [];

  Future<String> saveReport(ReportSpec s) => _commitMutation((_) => _needs(s.source), (db) => db.saveReport(s));
  Future<void> deleteReport(String id) => _commitMutation((_) => _totals, (db) => db.deleteReport(id));

  ReportTable? getAccountBook({String? accountId, String? partyId, DateTime? from, DateTime? to}) =>
      _reader(partyId == null ? _totals : Access(balances: true, partyIds: [partyId]))
          ?.getAccountBook(accountId: accountId, partyId: partyId, from: from, to: to);

  ReportTable? getTrialBalanceTable(DateTime day) => _reader(_profit)?.getTrialBalanceTable(day);
  ReportTable? getProfitTable(List<({DateTime from, DateTime to})> periods) =>
      _reader(_profit)?.getProfitTable(periods);
  ReportTable? getBalanceSheetTable(List<DateTime> days) => _reader(_profit)?.getBalanceSheetTable(days);
  ReportTable? getCashFlow(DateTime from, DateTime to) => _reader(_totals)?.getCashFlow(from, to);
  ReportTable? getAgeingTable({required bool receivables}) =>
      _reader(_totals)?.getAgeingTable(receivables: receivables);
  ReportTable? getUndoneTable(DateTime from, DateTime to) => _reader(_totals)?.getUndoneTable(from, to);

  List<ForecastStep> get forecast =>
      _forecastCache ??= canViewBusinessTotals ? _reader(_totals)?.getForecast() ?? const [] : const [];

  /// What needs a look today. Somebody who may not see the whole business gets none.
  List<BookAlert> get alerts => _alertsCache ??= [
        if (isOwner && needsCopyElsewhere)
          BookAlert(
            'backup',
            'Your books are only on this device',
            _lastCopyTaken == null ? 'Save a copy somewhere else' : 'The last copy elsewhere is from ${DateHelpers.compactDate.format(_lastCopyTaken!)}',
          ),
        for (final a in canViewBusinessTotals ? _reader(_totals)?.getAlerts() ?? const <BookAlert>[] : const <BookAlert>[])
          if (switch (a.kind) {
            'approval' => canApprove,
            // These open a page of the accounts.
            'loan' || 'msme' || 'month_end' => canUseBooks,
            _ => true,
          })
            a,
      ];
}
