import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/models/report_spec.dart';
import '../../core/state/ledger_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';
import '../widgets/page_frame.dart';
import 'report_builder_screen.dart';
import 'report_page.dart';
import 'statement_page.dart';
import 'stock_reports_view.dart';

/// Every report of the app, and the person's own.
class ReportsScreen extends StatefulWidget {
  final VoidCallback onOpenTax;
  const ReportsScreen({super.key, required this.onOpenTax});

  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen> {
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final c = context.colors;
    final all = ctrl.canViewBusinessTotals;
    final profit = ctrl.canSeeProfitReports;
    final query = _search.text.trim().toLowerCase();

    void statement(BookStatement s) => openPage<void>(context, StatementPage(s), maxWidth: 1080);
    void report(ReportSpec s) => openReport(context, s);

    final own = ctrl.savedReports;
    List<(String, VoidCallback)> presets(List<ReportSpec> list) => [
          for (final s in list)
            if (ctrl.gstEnabled ? s : s.withoutGst case final spec?) (spec.title, () => report(spec)),
        ];
    final groups = <(String, IconData, List<(String, VoidCallback)>)>[
      if (own.isNotEmpty)
        ('My reports', LucideIcons.star, [for (final s in own) (s.title, () => report(s))]),
      (
        'Books',
        LucideIcons.bookOpen,
        [
          ('Day book', () => all ? report(ReportPresets.dayBook) : statement(BookStatement.ownDayBook)),
          if (all) ...[
            ('Cash book and bank book', () => statement(BookStatement.moneyBook)),
            if (profit) ('Ledger of one account', () => statement(BookStatement.ledger)),
          ],
          if (profit) ...[
            ('Profit and loss', () => statement(BookStatement.profit)),
            ('Balance sheet', () => statement(BookStatement.balanceSheet)),
            ('Trial balance', () => statement(BookStatement.trial)),
          ],
          if (all) ('Cash flow', () => statement(BookStatement.cashFlow)),
          if (all) ('Cancelled and deleted', () => statement(BookStatement.undone)),
        ],
      ),
      (
        'Parties',
        LucideIcons.users,
        [
          if (ctrl.canViewBalances) ('Statement of one party', () => statement(BookStatement.party)),
          if (ctrl.canViewBalances) ('All balances', () => statement(BookStatement.balances)),
          if (all) ('To collect, by age', () => statement(BookStatement.toCollect)),
          if (all) ('To pay, by age', () => statement(BookStatement.toPay)),
        ],
      ),
      if (all) ('Sales', LucideIcons.receiptText, presets(ReportPresets.sales)),
      if (all)
        ('Purchases', LucideIcons.shoppingBag, presets(ReportPresets.purchases)),
      if (profit) ('Expenses', LucideIcons.wallet, presets(ReportPresets.expenses)),
      if (ctrl.usesItems)
        (
          'Stock',
          LucideIcons.package,
          [
            for (final r in StockReport.values)
              if (!r.costs || ctrl.canSeeCosts)
                (r.label, () => openPage<void>(context, StockReportPage(r), maxWidth: 1080)),
          ],
        ),
      if (ctrl.gstEnabled && all) ('Tax', LucideIcons.landmark, [('GST returns, TDS and TCS', widget.onOpenTax)]),
    ];
    final shown = [
      for (final (title, icon, rows) in groups)
        if ([for (final r in rows) if (query.isEmpty || r.$1.toLowerCase().contains(query) || title.toLowerCase().contains(query)) r]
            case final left when left.isNotEmpty)
          (title, icon, left),
    ];

    return ListView(
      padding: EdgeInsets.fromLTRB(context.isMobile ? 16 : 28, context.isMobile ? 12 : 24, context.isMobile ? 16 : 28, 60),
      children: [
        Row(
          children: [
            Expanded(child: Text('Reports', style: Theme.of(context).textTheme.headlineMedium)),
            if (all)
              OutlinedButton.icon(
                onPressed: () async {
                  final made = await openPage<ReportSpec>(context, const ReportBuilderScreen());
                  if (made != null && context.mounted) openReport(context, made);
                },
                icon: const Icon(LucideIcons.plus, size: 15),
                label: const Text('New report'),
              ),
          ],
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _search,
          onChanged: (_) => setState(() {}),
          decoration: const InputDecoration(
            hintText: 'Find a report',
            prefixIcon: Icon(LucideIcons.search, size: 17),
            isDense: true,
          ),
        ),
        const SizedBox(height: 14),
        if (shown.isEmpty)
          const EmptyStateView(
            icon: LucideIcons.chartColumn,
            title: 'No report with that name',
            description: 'Try another word, or put your own report together with "New report".',
          )
        else
          LayoutBuilder(
            builder: (context, box) {
              final columns = box.maxWidth >= 1000 ? 3 : (box.maxWidth >= 640 ? 2 : 1);
              final width = (box.maxWidth - 14 * (columns - 1)) / columns;
              // Each card goes to the column with the least in it, so that there are no holes.
              final lists = List.generate(columns, (_) => <Widget>[]);
              final heights = List.filled(columns, 0);
              for (final (title, icon, rows) in shown) {
                final at = heights.indexOf(heights.reduce((a, b) => a < b ? a : b));
                heights[at] += rows.length + 2;
                lists[at].add(Padding(
                  padding: const EdgeInsets.only(bottom: 14),
                  child: SmrtSurface(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(14, 4, 14, 6),
                          child: Row(
                            children: [
                              Icon(icon, size: 17, color: c.brand),
                              const SizedBox(width: 9),
                              Text(title, style: Theme.of(context).textTheme.titleMedium),
                            ],
                          ),
                        ),
                        for (final (name, open) in rows)
                          InkWell(
                            onTap: open,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                              child: Row(
                                children: [
                                  Expanded(child: Text(name)),
                                  Icon(LucideIcons.chevronRight, size: 15, color: c.inkMuted),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ));
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (var i = 0; i < columns; i++) ...[
                    if (i > 0) const SizedBox(width: 14),
                    SizedBox(width: width, child: Column(children: lists[i])),
                  ],
                ],
              );
            },
          ),
      ],
    );
  }
}
