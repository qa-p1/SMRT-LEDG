import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/models/item.dart';
import '../../core/models/money.dart';
import '../../core/models/report_table.dart';
import '../../core/state/ledger_controller.dart';
import '../../core/utils/date_helpers.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';
import '../widgets/page_frame.dart';
import '../widgets/report_view.dart';
import 'item_detail_screen.dart';

enum StockReport {
  summary('In and out', 'What was there, came in, went out and is left', needsPeriod: true, byGodown: true),
  value('What it is worth', 'What is there now and what it cost', costs: true, byGodown: true),
  profit('Profit by item', 'Sales less what the goods cost', costs: true, needsPeriod: true),
  fast('Best sellers', 'By how many were sold', costs: true, needsPeriod: true),
  idle('Not selling', 'Goods that are there but were not sold for 90 days', costs: true),
  low('To buy', 'At or below the level you set'),
  expiry('Expiring', 'Batches that expire within 90 days');

  final String label;
  final String about;
  final bool costs, needsPeriod, byGodown;
  const StockReport(this.label, this.about, {this.costs = false, this.needsPeriod = false, this.byGodown = false});
}

/// Makes the table of one stock report.
ReportTable stockReport(LedgerController ctrl, StockReport report, DateTimeRange range, {String? godownId}) {
  const item = ReportColumn('Item', flex: 1.7);
  const money = ColumnKind.money, qty = ColumnKind.quantity;
  Money sum(Iterable<Money> m) => m.fold(Money.zero, (t, v) => t + v);
  final period = '${DateHelpers.shortDate.format(range.start)} to ${DateHelpers.shortDate.format(range.end)}';
  final place = godownId == null ? '' : ctrl.godownName(godownId);
  final today = 'on ${DateHelpers.shortDate.format(DateTime.now())}';
  String about(String when) => [when, if (place.isNotEmpty) place].join(' · ');

  switch (report) {
    case StockReport.summary:
      final rows = ctrl.getStockSummary(range.start, range.end, godownId: godownId);
      return ReportTable(
        title: 'Stock in and out',
        about: about(period),
        columns: const [
          item, ReportColumn('Unit', flex: 0.6), ReportColumn('At the start', kind: qty), ReportColumn('Bought', kind: qty),
          ReportColumn('Sold', kind: qty), ReportColumn('Other', kind: qty), ReportColumn('Left', kind: qty), //
        ],
        rows: [for (final r in rows) [r.item.name, r.item.unit, r.opening, r.bought, r.sold, r.other, r.closing]],
        ids: [for (final r in rows) r.item.id],
      );
    case StockReport.value:
      final rows = ctrl.getStockValue(godownId: godownId);
      return ReportTable(
        title: 'Stock value',
        about: about('$today · ${ctrl.stockValuation.label}'),
        columns: const [
          item, ReportColumn('Category'), ReportColumn('Left', kind: qty), ReportColumn('Unit', flex: 0.6),
          ReportColumn('Cost of one', kind: money), ReportColumn('Worth', kind: money), //
        ],
        rows: [for (final r in rows) [r.item.name, r.item.category, r.quantity, r.item.unit, r.averageCost, r.value]],
        totals: ['Total', null, null, null, null, sum(rows.map((r) => r.value))],
        ids: [for (final r in rows) r.item.id],
      );
    case StockReport.profit || StockReport.fast:
      final rows = ctrl.getItemProfits(range.start, range.end);
      if (report == StockReport.fast) rows.sort((a, b) => b.quantity.milli.compareTo(a.quantity.milli));
      final sales = sum(rows.map((r) => r.sales)), cost = sum(rows.map((r) => r.cost));
      return ReportTable(
        title: report == StockReport.fast ? 'Best sellers' : 'Profit by item',
        about: period,
        columns: const [
          item, ReportColumn('Sold', kind: qty), ReportColumn('Unit', flex: 0.6), ReportColumn('Sales', kind: money),
          ReportColumn('Cost', kind: money), ReportColumn('Profit', kind: money), ReportColumn('Margin', kind: ColumnKind.percent), //
        ],
        rows: [for (final r in rows) [r.name, r.quantity, r.unit, r.sales, r.cost, r.profit, r.margin]],
        totals: [
          'Total', null, null, sales, cost, sales - cost,
          sales.isZero ? RateBps.zero : RateBps(((sales - cost).paise * 10000 / sales.paise).round()), //
        ],
        ids: [for (final r in rows) r.itemId],
      );
    case StockReport.idle:
      final rows = ctrl.getIdleStock(90);
      return ReportTable(
        title: 'Goods that do not sell',
        about: 'Nothing sold for 90 days, $today',
        columns: const [
          item, ReportColumn('Left', kind: qty), ReportColumn('Unit', flex: 0.6), ReportColumn('Worth', kind: money),
          ReportColumn('Last sold', kind: ColumnKind.date), //
        ],
        rows: [for (final r in rows) [r.stock.item.name, r.stock.onHand, r.stock.item.unit, r.value, r.lastSold]],
        totals: ['Total', null, null, sum(rows.map((r) => r.value)), null],
        ids: [for (final r in rows) r.stock.item.id],
      );
    case StockReport.low:
      final rows = [for (final s in ctrl.items) if (s.isLow) s];
      return ReportTable(
        title: 'To buy',
        about: today,
        columns: const [
          item, ReportColumn('Left', kind: qty), ReportColumn('Warn at', kind: qty), ReportColumn('Buy', kind: qty),
          ReportColumn('Unit', flex: 0.6), //
        ],
        rows: [for (final s in rows) [s.item.name, s.onHand, s.item.reorderLevel, s.item.reorderQty, s.item.unit]],
        ids: [for (final s in rows) s.item.id],
      );
    case StockReport.expiry:
      final now = DateTime.now();
      final rows = ctrl.getExpiringBatches(DateTime(now.year, now.month, now.day + 90));
      return ReportTable(
        title: 'Expiring batches',
        about: 'Within 90 days, $today',
        columns: const [
          item, ReportColumn('Batch'), ReportColumn('Expires', kind: ColumnKind.date), ReportColumn('Left', kind: qty),
          ReportColumn('Unit', flex: 0.6), //
        ],
        rows: [for (final (i, b) in rows) [i.name, b.batchNo, b.expiry, b.onHand, i.unit]],
        ids: [for (final (i, _) in rows) i.id],
      );
  }
}

/// Everything that came in and went out of one item, oldest first, with what was left after it.
ReportTable stockLedger(LedgerController ctrl, Item item) {
  var there = 0;
  return ReportTable(
    title: 'Stock ledger ${item.name}',
    about: 'In ${item.unit}, on ${DateHelpers.shortDate.format(DateTime.now())}',
    columns: const [
      ReportColumn('Date', kind: ColumnKind.date), ReportColumn('Number'), ReportColumn('What', flex: 1.6),
      ReportColumn('Batch'), ReportColumn('In', kind: ColumnKind.quantity), ReportColumn('Out', kind: ColumnKind.quantity),
      ReportColumn('Left', kind: ColumnKind.quantity), //
    ],
    rows: [
      for (final m in ctrl.getStockMoves(item.id))
        [
          m.day, m.docNo, [m.kind.label, if (m.about.isNotEmpty) m.about].join(' · '), m.batchNo,
          m.quantity.milli > 0 ? m.quantity : null, m.quantity.milli < 0 ? QtyMilli(-m.quantity.milli) : null,
          QtyMilli(there += m.quantity.milli), //
        ],
    ],
  );
}

/// The stock part of the reports.
class StockReportsView extends StatefulWidget {
  const StockReportsView({super.key});

  @override
  State<StockReportsView> createState() => _StockReportsViewState();
}

class _StockReportsViewState extends State<StockReportsView> {
  StockReport _report = StockReport.summary;
  ReportPeriod _period = ReportPeriod.year;
  DateTimeRange? _range;
  String? _godown;

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final range = _range ??= _period.range(DateTime.now(), ctrl.profile.fyStartMonth);
    final many = ctrl.godowns.length > 1 && _report.byGodown;
    final hidden = _report.costs && !ctrl.canSeeCosts;
    final table = hidden ? null : stockReport(ctrl, _report, range, godownId: many ? _godown : null);

    return ListView(
      padding: EdgeInsets.all(context.isMobile ? 16 : 24),
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final r in StockReport.values)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: Text(r.label),
                    selected: r == _report,
                    onSelected: (_) => setState(() => _report = r),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: !_report.needsPeriod && !many
                  ? Text(_report.about, style: Theme.of(context).textTheme.bodySmall)
                  : FieldRow(children: [
                      if (_report.needsPeriod)
                        PeriodField(
                          period: _period,
                          range: range,
                          onChanged: (p, r) => setState(() {
                            _period = p;
                            _range = r;
                          }),
                        ),
                      if (many)
                        DropdownButtonFormField<String>(
                          initialValue: _godown ?? '',
                          isExpanded: true,
                          decoration: const InputDecoration(labelText: 'Where'),
                          items: [
                            const DropdownMenuItem(value: '', child: Text('Everywhere')),
                            for (final g in ctrl.godowns)
                              DropdownMenuItem(value: g.id, child: Text(g.name, overflow: TextOverflow.ellipsis)),
                          ],
                          onChanged: (v) => setState(() => _godown = (v ?? '').isEmpty ? null : v),
                        ),
                    ]),
            ),
            const SizedBox(width: 10),
            if (table != null) ReportExportButton(table),
          ],
        ),
        const SizedBox(height: 14),
        if (table == null)
          const RestrictedView(what: 'What goods cost is')
        else if (table.rows.isEmpty)
          EmptyStateView(
            icon: LucideIcons.package,
            title: 'Nothing to show',
            description: _report.about,
          )
        else
          ReportTableView(table, onOpen: (id) => openItem(context, id)),
      ],
    );
  }
}
