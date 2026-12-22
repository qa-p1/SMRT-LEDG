import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/models/money.dart';
import '../../core/models/report_table.dart';
import '../../core/state/ledger_controller.dart';
import '../../core/utils/date_helpers.dart';
import '../widgets/common_widgets.dart';
import '../widgets/favourite_button.dart';
import '../widgets/page_frame.dart';
import '../widgets/party_picker.dart';
import '../widgets/report_view.dart';
import '../widgets/sheet_parts.dart';
import 'report_page.dart';

enum BookStatement {
  ownDayBook('Day book'),
  moneyBook('Cash book and bank book'),
  ledger('Ledger'),
  profit('Profit and loss', compares: true),
  balanceSheet('Balance sheet', onOneDay: true, compares: true),
  trial('Trial balance', onOneDay: true),
  cashFlow('Cash flow'),
  undone('Cancelled and deleted'),
  party('Statement of a party'),
  balances('All balances', isNow: true),
  toCollect('To collect, by age', isNow: true),
  toPay('To pay, by age', isNow: true);

  final String title;

  /// For one day, not from one day to another.
  final bool onOneDay;

  /// As it is now; there is no date to choose.
  final bool isNow;
  final bool compares;
  const BookStatement(this.title, {this.onOneDay = false, this.isNow = false, this.compares = false});
}

enum _Compare {
  no('Nothing'),
  before('The time before'),
  lastYear('The year before');

  final String label;
  const _Compare(this.label);
}

/// The time just before [r], as long as it: the month before a month, the quarter before a quarter.
DateTimeRange timeBefore(DateTimeRange r) {
  final s = r.start, e = r.end;
  final wholeMonths = s.day == 1 && DateTime(e.year, e.month, e.day + 1).day == 1;
  if (wholeMonths) {
    final months = (e.year - s.year) * 12 + e.month - s.month + 1;
    return DateTimeRange(start: DateTime(s.year, s.month - months), end: DateTime(s.year, s.month, 0));
  }
  final days = DateTime.utc(e.year, e.month, e.day).difference(DateTime.utc(s.year, s.month, s.day)).inDays + 1;
  return DateTimeRange(start: DateTime(s.year, s.month, s.day - days), end: DateTime(s.year, s.month, s.day - 1));
}

DateTimeRange yearBefore(DateTimeRange r) {
  DateTime back(DateTime d) {
    final last = DateTime(d.year - 1, d.month + 1, 0).day;
    final wasLast = DateTime(d.year, d.month + 1, 0).day == d.day;
    return DateTime(d.year - 1, d.month, wasLast || d.day > last ? last : d.day);
  }

  final s = back(r.start);
  return DateTimeRange(start: r.start.day == 1 ? DateTime(r.start.year - 1, r.start.month) : s, end: back(r.end));
}

/// Statements and books that are not lists of records.
class StatementPage extends StatefulWidget {
  final BookStatement kind;
  final String? accountId;
  final String? partyId;
  final DateTimeRange? range;
  const StatementPage(this.kind, {super.key, this.accountId, this.partyId, this.range});

  @override
  State<StatementPage> createState() => _StatementPageState();
}

class _StatementPageState extends State<StatementPage> {
  late ReportPeriod _period = widget.range == null
      ? (widget.kind == BookStatement.profit || widget.kind == BookStatement.party ? ReportPeriod.year : ReportPeriod.month)
      : ReportPeriod.custom;
  DateTimeRange? _range;
  DateTime _day = DateTime.now();
  _Compare _compare = _Compare.no;
  late String? _account = widget.accountId;
  late String? _party = widget.partyId;

  ReportTable? _table(LedgerController ctrl, DateTimeRange r) {
    ({DateTime from, DateTime to}) span(DateTimeRange r) => (from: r.start, to: r.end);
    switch (widget.kind) {
      case BookStatement.ownDayBook:
        final list = ctrl.queryEntries(startDate: r.start, endDate: r.end).reversed.toList();
        return ReportTable(
          title: 'Day book',
          about: '${DateHelpers.shortDate.format(r.start)} – ${DateHelpers.shortDate.format(r.end)}',
          columns: const [
            ReportColumn('Date', kind: ColumnKind.date), ReportColumn('Number'), ReportColumn('Kind'),
            ReportColumn('Party', flex: 1.5), ReportColumn('Note', flex: 1.5), ReportColumn('Amount', kind: ColumnKind.money), //
          ],
          rows: [
            for (final e in list) [e.entryDate, e.voucherNo, e.voucherType.label, e.partyName ?? '', e.narration, e.amount],
          ],
          ids: [for (final e in list) 'entry:${e.id}'],
        );
      case BookStatement.moneyBook || BookStatement.ledger:
        final id = _account;
        return id == null ? null : ctrl.getAccountBook(accountId: id, from: r.start, to: r.end);
      case BookStatement.party:
        final id = _party;
        return id == null ? null : ctrl.getAccountBook(partyId: id, from: r.start, to: r.end);
      case BookStatement.profit:
        return ctrl.getProfitTable([
          span(r),
          if (_compare != _Compare.no) span(_compare == _Compare.before ? timeBefore(r) : yearBefore(r)),
        ]);
      case BookStatement.balanceSheet:
        final one = DateTimeRange(start: _day, end: _day);
        return ctrl.getBalanceSheetTable([
          _day,
          if (_compare == _Compare.lastYear) yearBefore(one).end,
          if (_compare == _Compare.before) DateTime(_day.year, _day.month, 0),
        ]);
      case BookStatement.trial:
        return ctrl.getTrialBalanceTable(_day);
      case BookStatement.cashFlow:
        return ctrl.getCashFlow(r.start, r.end);
      case BookStatement.undone:
        return ctrl.getUndoneTable(r.start, r.end);
      case BookStatement.toCollect || BookStatement.toPay:
        return ctrl.getAgeingTable(receivables: widget.kind == BookStatement.toCollect);
      case BookStatement.balances:
        final list = [...ctrl.parties]..sort((a, b) => a.party.name.toLowerCase().compareTo(b.party.name.toLowerCase()));
        final net = list.fold(0, (t, s) => t + s.netBalance.paise);
        return ReportTable(
          title: 'All balances',
          about: DateHelpers.shortDate.format(DateTime.now()),
          columns: const [
            ReportColumn('Party', flex: 1.8), ReportColumn('Kind'), ReportColumn('Phone'), ReportColumn('Town'),
            ReportColumn('Area'), ReportColumn('To collect', kind: ColumnKind.money),
            ReportColumn('To pay', kind: ColumnKind.money), //
          ],
          rows: [
            for (final s in list)
              [
                s.party.name, s.party.partyType.label, s.party.phone, s.party.city, s.party.areaRoute,
                s.isReceivable ? s.netBalance : null, s.isPayable ? s.netBalance.abs() : null, //
              ],
          ],
          totals: [
            net >= 0 ? 'More to collect than to pay' : 'More to pay than to collect', null, null, null, null,
            list.where((s) => s.isReceivable).fold<Money>(Money.zero, (t, s) => t + s.netBalance),
            list.where((s) => s.isPayable).fold<Money>(Money.zero, (t, s) => t + s.netBalance.abs()), //
          ],
          ids: [for (final s in list) 'party:${s.party.id}'],
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final kind = widget.kind;
    final range = _range ??= widget.range ?? _period.range(DateTime.now(), ctrl.profile.fyStartMonth);
    if (kind == BookStatement.moneyBook) _account ??= ctrl.accounts.firstOrNull?.id;
    final table = _table(ctrl, range);
    final waits = (kind == BookStatement.ledger && _account == null) || (kind == BookStatement.party && _party == null);

    return PageFrame(
      title: table != null && !waits ? table.title : kind.title,
      actions: [FavouriteButton('report:${kind.name}'), if (table != null) ReportExportButton(table)],
      children: [
        if (!kind.isNow) FieldRow(minWidth: 200, children: [
          if (kind == BookStatement.party)
            PartyPickerField(partyId: _party, onChanged: (id) => setState(() => _party = id)),
          if (kind == BookStatement.moneyBook)
            DropdownButtonFormField<String>(
              initialValue: _account,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Account'),
              items: [
                for (final a in ctrl.accounts)
                  DropdownMenuItem(value: a.id, child: Text(a.name, overflow: TextOverflow.ellipsis)),
              ],
              onChanged: (v) => setState(() => _account = v),
            ),
          if (kind == BookStatement.ledger)
            DropdownButtonFormField<String>(
              initialValue: ctrl.chartOfAccounts.any((a) => a.id == _account) ? _account : null,
              isExpanded: true,
              menuMaxHeight: 400,
              decoration: const InputDecoration(labelText: 'Account'),
              items: [
                for (final a in ctrl.chartOfAccounts)
                  DropdownMenuItem(value: a.id, child: Text('${a.code} ${a.name}', overflow: TextOverflow.ellipsis)),
              ],
              onChanged: (v) => setState(() => _account = v),
            ),
          if (kind.onOneDay)
            DateButton(label: 'As on', date: _day, onPicked: (d) => setState(() => _day = d))
          else
            PeriodField(
              period: _period,
              range: range,
              onChanged: (p, r) => setState(() {
                _period = p;
                _range = r;
              }),
            ),
          if (kind.compares)
            DropdownButtonFormField<_Compare>(
              initialValue: _compare,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Next to'),
              items: [
                for (final v in _Compare.values)
                  DropdownMenuItem(
                    value: v,
                    child: Text(
                      kind == BookStatement.balanceSheet && v == _Compare.before ? 'The end of the month before' : v.label,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: (v) => setState(() => _compare = v ?? _compare),
            ),
        ]),
        if (!kind.isNow) const SizedBox(height: 14),
        if (waits)
          EmptyStateView(
            icon: LucideIcons.bookOpen,
            title: kind == BookStatement.party ? 'Choose a party' : 'Choose an account',
            description: 'Everything on it is shown here with the balance after each entry.',
          )
        else if (table == null)
          RestrictedView(what: '${kind.title} is')
        else if (table.rows.isEmpty)
          const EmptyStateView(
            icon: LucideIcons.chartColumn,
            title: 'Nothing to show',
            description: 'There is nothing for these dates.',
          )
        else
          ReportTableView(table, onOpen: (id) => openReportRow(context, id, range)),
      ],
    );
  }
}
