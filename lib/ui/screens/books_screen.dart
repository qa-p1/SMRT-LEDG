import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/models/report_table.dart';
import '../../core/state/ledger_controller.dart';
import '../../core/utils/date_helpers.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';
import '../widgets/page_frame.dart';
import 'accounts_setup_screen.dart';
import 'approvals_screen.dart';
import 'assets_screen.dart';
import 'bank_screen.dart';
import 'journal_screen.dart';
import 'loans_screen.dart';
import 'month_end_screen.dart';
import 'report_page.dart';

/// Bills of small suppliers with the last day the law allows.
void openMsmeBills(BuildContext context) => openPage<void>(
      context,
      ReportTablePage(
        emptyText: 'No unpaid bill of a micro or small enterprise. Mark such suppliers in their details with their Udyam number.',
        (ctrl) {
          final now = DateTime.now();
          return ReportTable(
            title: 'Small suppliers to pay in time',
            about: 'As on ${DateHelpers.shortDate.format(now)}',
            columns: const [
              ReportColumn('Supplier', flex: 1.6), ReportColumn('Bill'), ReportColumn('Bill date', kind: ColumnKind.date),
              ReportColumn('Last day', kind: ColumnKind.date), ReportColumn('Days left', kind: ColumnKind.number),
              ReportColumn('Unpaid', kind: ColumnKind.money), //
            ],
            rows: [
              for (final b in ctrl.msmeBills)
                [b.partyName, b.billNo, b.billDate, b.lastDay, b.daysLeft(now), b.unpaid],
            ],
            ids: [for (final b in ctrl.msmeBills) 'bill:${b.billId}'],
          );
        },
      ),
      maxWidth: 1080,
    );

/// Everything beyond who owes what: banks, assets, loans, month end, and how the books are set up.
class BooksScreen extends StatelessWidget {
  const BooksScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final c = context.colors;
    void page(Widget w) => openPage<void>(context, w, maxWidth: 1000);
    Widget row(IconData icon, String title, String about, VoidCallback onTap, {String? tag, bool urgent = false}) => ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 14),
          leading: Icon(icon, size: 20, color: c.brand),
          title: Text(title),
          subtitle: Text(about),
          trailing: tag == null
              ? const Icon(LucideIcons.chevronRight, size: 16)
              : StatusTag(label: tag, fg: urgent ? c.debit : c.brass, bg: urgent ? c.debitSoft : c.brassSoft),
          onTap: onTap,
        );
    Widget group(String title, List<Widget> rows) => Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: SmrtSurface(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 6, 14, 4),
                  child: Text(title, style: Theme.of(context).textTheme.titleSmall?.copyWith(color: c.inkSecondary)),
                ),
                ...rows,
              ],
            ),
          ),
        );

    final waiting = ctrl.pendingExpenses().length;
    final due = ctrl.monthEndWork.length;
    final msme = ctrl.msmeBills;
    final lateBills = msme.where((b) => b.daysLeft(DateTime.now()) < 0).length;
    final openLoans = [for (final l in ctrl.loans) if (!l.isClosed) l];
    final lateLoans = openLoans.where((l) => l.nextDue?.isBefore(DateTime.now()) ?? false).length;

    final left = [
      group('Money', [
        row(LucideIcons.landmark, 'Bank statements', 'Import a statement and match it with the books', () => page(const BankScreen())),
        row(LucideIcons.badgeCheck, 'Approvals', 'Expenses that wait for a yes', () => page(const ApprovalsScreen()),
            tag: waiting == 0 ? null : '$waiting'),
        row(LucideIcons.clockAlert, 'Small suppliers', 'Micro and small enterprises to pay within 45 days', () => openMsmeBills(context),
            tag: msme.isEmpty ? null : (lateBills > 0 ? '$lateBills late' : '${msme.length}'), urgent: lateBills > 0),
      ]),
      group('What we have and owe', [
        row(LucideIcons.truck, 'Assets', 'Vans, machines, computers and their depreciation', () => page(const AssetsScreen())),
        row(LucideIcons.handCoins, 'Loans', 'Taken or given, with instalments and interest', () => page(const LoansScreen()),
            tag: lateLoans > 0 ? '$lateLoans due' : null, urgent: true),
        row(LucideIcons.calendarClock, 'Month end', 'Costs paid in advance or not billed yet, depreciation', () => page(const MonthEndScreen()),
            tag: due == 0 ? null : '$due to post'),
      ]),
    ];
    final right = [
      group('For the accountant', [
        row(LucideIcons.squarePen, 'Journal entries', 'Payment, receipt, contra and journal with several lines', () => page(const JournalScreen())),
        row(LucideIcons.listTree, 'Accounts', 'The chart of accounts, capital and drawings of partners', () => page(const ChartOfAccountsScreen())),
      ]),
      group('Set up', [
        row(LucideIcons.tags, 'Categories', 'Your own kinds of expense and income', () => page(const CategoriesScreen())),
        row(LucideIcons.folderKanban, 'Cost centres', 'Projects, shops or people a cost counts for', () => page(const CostCentresScreen())),
      ]),
    ];

    return ListView(
      padding: EdgeInsets.fromLTRB(context.isMobile ? 16 : 28, context.isMobile ? 12 : 24, context.isMobile ? 16 : 28, 60),
      children: [
        Text('Accounts', style: Theme.of(context).textTheme.headlineMedium),
        const SizedBox(height: 14),
        LayoutBuilder(
          builder: (context, box) => box.maxWidth < 760
              ? Column(children: [...left, ...right])
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: Column(children: left)),
                    const SizedBox(width: 14),
                    Expanded(child: Column(children: right)),
                  ],
                ),
        ),
      ],
    );
  }
}
