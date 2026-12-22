import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../core/models/app_part.dart';
import '../core/models/report_spec.dart';
import '../core/state/ledger_controller.dart';
import 'screens/report_page.dart';
import 'screens/statement_page.dart';
import 'screens/stock_reports_view.dart';
import 'widgets/page_frame.dart';

/// One report in the list of reports, in the search and among the favourites.
class ReportLink {
  final String title;
  final void Function(BuildContext context) open;
  final String _id;
  const ReportLink(this.title, this.open, {String id = ''}) : _id = id;

  String get favouriteKey => 'report:${_id.isEmpty ? title : _id}';
}

String reportFavouriteKey(ReportSpec s) => 'report:${s.id.isEmpty ? s.title : s.id}';

/// Every report the profile in use may see, by subject.
List<(String, IconData, List<ReportLink>)> reportMenu(LedgerController ctrl, {required VoidCallback onOpenTax}) {
  final all = ctrl.canViewBusinessTotals;
  final profit = ctrl.canSeeProfitReports;
  ReportLink statement(BookStatement s, [String? title]) =>
      ReportLink(title ?? s.title, (context) => openPage<void>(context, StatementPage(s), maxWidth: 1080), id: s.name);
  ReportLink report(ReportSpec s) => ReportLink(s.title, (context) => openReport(context, s), id: s.id);
  List<ReportLink> presets(List<ReportSpec> list) => [
        for (final s in list)
          if (ctrl.gstEnabled ? s : s.withoutGst case final spec?) report(spec),
      ];

  final own = ctrl.savedReports;
  return [
    if (own.isNotEmpty) ('My reports', LucideIcons.star, [for (final s in own) report(s)]),
    (
      'Books',
      LucideIcons.bookOpen,
      [
        all ? report(ReportPresets.dayBook) : statement(BookStatement.ownDayBook),
        if (all) statement(BookStatement.moneyBook),
        if (all && profit) statement(BookStatement.ledger, 'Ledger of one account'),
        if (profit) ...[
          statement(BookStatement.profit),
          statement(BookStatement.balanceSheet),
          statement(BookStatement.trial),
        ],
        if (all) statement(BookStatement.cashFlow),
        if (all) statement(BookStatement.undone),
      ],
    ),
    (
      'Parties',
      LucideIcons.users,
      [
        if (ctrl.canViewBalances) statement(BookStatement.party, 'Statement of one party'),
        if (ctrl.canViewBalances) statement(BookStatement.balances),
        if (all) statement(BookStatement.toCollect),
        if (all) statement(BookStatement.toPay),
      ],
    ),
    if (all) ('Sales', LucideIcons.receiptText, presets(ReportPresets.sales)),
    if (all) ('Purchases', LucideIcons.shoppingBag, presets(ReportPresets.purchases)),
    if (profit) ('Expenses', LucideIcons.wallet, presets(ReportPresets.expenses)),
    if (ctrl.usesItems && ctrl.shows(AppPart.items))
      (
        'Stock',
        LucideIcons.package,
        [
          for (final r in StockReport.values)
            if (!r.costs || ctrl.canSeeCosts)
              ReportLink(r.label, (context) => openPage<void>(context, StockReportPage(r), maxWidth: 1080), id: r.name),
        ],
      ),
    if (ctrl.gstEnabled && all) ('Tax', LucideIcons.landmark, [ReportLink('GST returns, TDS and TCS', (_) => onOpenTax())]),
  ];
}
