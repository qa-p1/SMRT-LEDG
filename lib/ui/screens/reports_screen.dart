import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/models/money.dart';
import '../../core/models/report_models.dart';
import '../../core/state/ledger_controller.dart';
import '../../core/utils/date_helpers.dart';
import '../sheets/entry_detail_sheet.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';

/// Complete Indian Accounting & GST Reports Suite derived strictly from integer double-entry journal lines:
/// Daybook · Aging & Outstanding (0–30 / 31–60 / 61–90 / 90+) · Profit & Loss · Trial Balance · Balance Sheet · GST Summary.
class ReportsScreen extends StatefulWidget {
  const ReportsScreen({super.key});

  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabCtrl;
  final _daybookSearchCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _tabCtrl = TabController(length: 6, vsync: this);
  }

  @override
  void dispose() {
    _tabCtrl.dispose();
    _daybookSearchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final c = context.colors;

    String fmt(Money v) {
      if (ctrl.privacyMode) return '${ctrl.profile.currencySymbol} ••••••';
      return v.format(
        symbol: ctrl.profile.currencySymbol,
        indianGrouping: ctrl.profile.indianNumbering,
      );
    }

    return Column(
      children: [
        Container(
          color: c.surface,
          padding: EdgeInsets.fromLTRB(
            context.isMobile ? 14 : 24,
            12,
            context.isMobile ? 14 : 24,
            0,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text('Financial & GST Reports',
                        style: Theme.of(context).textTheme.headlineMedium),
                  ),
                  PopupMenuButton<String>(
                    tooltip: 'Export Reports',
                    onSelected: (key) async {
                      try {
                        String msg;
                        if (key == 'out_pdf') {
                          msg = await ctrl.exportOutstandingPdf();
                        } else if (key == 'daybook_csv') {
                          msg = await ctrl.exportDaybookCsv();
                        } else if (key == 'parties_csv') {
                          msg = await ctrl.exportPartiesCsv();
                        } else {
                          msg = await ctrl.exportGstSummaryCsv();
                        }
                        if (context.mounted) showSmrtSnack(context, msg);
                      } catch (e) {
                        if (context.mounted) {
                          showSmrtSnack(context, 'Export failed: $e',
                              isError: true);
                        }
                      }
                    },
                    itemBuilder: (_) => [
                      const PopupMenuItem(
                        value: 'out_pdf',
                        child: Text('Export Outstanding Report (PDF)'),
                      ),
                      const PopupMenuItem(
                        value: 'daybook_csv',
                        child: Text('Export Daybook Register (CSV)'),
                      ),
                      const PopupMenuItem(
                        value: 'parties_csv',
                        child: Text('Export All Parties (CSV)'),
                      ),
                      if (ctrl.gstEnabled)
                        const PopupMenuItem(
                          value: 'gst_csv',
                          child: Text('Export GST GSTR-1/ITC (CSV)'),
                        ),
                    ],
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: c.brandSoft,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(LucideIcons.download, size: 15, color: c.brand),
                          const SizedBox(width: 6),
                          Text(
                            'Export',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: c.brand,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              TabBar(
                controller: _tabCtrl,
                isScrollable: true,
                tabAlignment: TabAlignment.start,
                labelColor: c.brand,
                unselectedLabelColor: c.inkSecondary,
                indicatorColor: c.brand,
                dividerColor: c.border,
                tabs: [
                  const Tab(text: 'Daybook'),
                  const Tab(text: 'Aging & Outstanding'),
                  const Tab(text: 'Profit & Loss'),
                  const Tab(text: 'Trial Balance'),
                  const Tab(text: 'Balance Sheet'),
                  Tab(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text('GST Summary'),
                        const SizedBox(width: 5),
                        Container(
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(
                            color: ctrl.gstEnabled ? c.credit : c.inkMuted,
                            shape: BoxShape.circle,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        Expanded(
          child: TabBarView(
            controller: _tabCtrl,
            children: [
              _buildDaybookTab(context, ctrl, fmt),
              _buildAgingTab(context, ctrl, fmt),
              _buildProfitLossTab(context, ctrl, fmt),
              _buildTrialBalanceTab(context, ctrl, fmt),
              _buildBalanceSheetTab(context, ctrl, fmt),
              _buildGstSummaryTab(context, ctrl, fmt),
            ],
          ),
        ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // 1. Daybook Register
  // ---------------------------------------------------------------------------

  Widget _buildDaybookTab(
    BuildContext context,
    LedgerController ctrl,
    String Function(Money) fmt,
  ) {
    final c = context.colors;
    final entries = ctrl.queryEntries(searchQuery: _daybookSearchCtrl.text);
    final totalDr = entries.fold(Money.zero, (s, e) => s + e.debitAmount);
    final totalCr = entries.fold(Money.zero, (s, e) => s + e.creditAmount);

    return SingleChildScrollView(
      padding: EdgeInsets.all(context.isMobile ? 16 : 24),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1100),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _daybookSearchCtrl,
                      onChanged: (_) => setState(() {}),
                      decoration: const InputDecoration(
                        hintText:
                            'Filter by voucher no, party, category, notes...',
                        prefixIcon: Icon(LucideIcons.search, size: 17),
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  OutlinedButton.icon(
                    onPressed: () async {
                      final msg = await ctrl.exportDaybookCsv();
                      if (context.mounted) showSmrtSnack(context, msg);
                    },
                    icon: const Icon(LucideIcons.sheet, size: 15),
                    label: const Text('CSV'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: MetricCard(
                      label: 'Vouchers Shown',
                      value: '${entries.length}',
                      icon: LucideIcons.listChecks,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: MetricCard(
                      label: 'Total Debits (Dr)',
                      value: fmt(totalDr),
                      icon: LucideIcons.arrowUpRight,
                      accentColor: c.debit,
                      accentSoft: c.debitSoft,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: MetricCard(
                      label: 'Total Credits (Cr)',
                      value: fmt(totalCr),
                      icon: LucideIcons.arrowDownLeft,
                      accentColor: c.credit,
                      accentSoft: c.creditSoft,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              if (entries.isEmpty)
                const EmptyStateView(
                  icon: LucideIcons.bookOpen,
                  title: 'No vouchers found',
                  description:
                      'Adjust your search filter or post a new ledger entry.',
                )
              else
                SmrtSurface(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: ListView.separated(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: entries.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (context, idx) {
                      final e = entries[idx];
                      final isDr = e.isDebit;
                      return ListTile(
                        onTap: () => showSmrtSheet(
                          context: context,
                          builder: (_) => EntryDetailSheet(entry: e),
                        ),
                        title: Text(
                          '${e.voucherNo} · ${e.partyName ?? e.category}',
                          style: const TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 13.5,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          '${DateHelpers.shortDate.format(e.entryDate)} · ${e.voucherType.label} · ${e.paymentMode.label}'
                          '${e.narration.isNotEmpty ? " · ${e.narration}" : ""}',
                          style: Theme.of(context).textTheme.bodySmall,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(
                              fmt(e.amount),
                              style: SmrtTheme.numeric(
                                size: 14,
                                color: isDr ? c.debit : c.credit,
                              ),
                            ),
                            Text(
                              isDr ? 'Dr' : 'Cr',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: isDr ? c.debit : c.credit,
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // 2. Outstanding & Aging Buckets (0–30 / 31–60 / 61–90 / 90+)
  // ---------------------------------------------------------------------------

  Widget _buildAgingTab(
    BuildContext context,
    LedgerController ctrl,
    String Function(Money) fmt,
  ) {
    final c = context.colors;
    final rec = ctrl.getAgingReport(receivables: true);
    final pay = ctrl.getAgingReport(receivables: false);

    return SingleChildScrollView(
      padding: EdgeInsets.all(context.isMobile ? 16 : 24),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1140),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SectionHeader(
                title: 'Receivables Aging (To Collect)',
                subtitle: '${rec.length} parties owe you',
                trailing: OutlinedButton.icon(
                  onPressed: () async {
                    final msg = await ctrl.exportOutstandingPdf();
                    if (context.mounted) showSmrtSnack(context, msg);
                  },
                  icon: const Icon(LucideIcons.fileDown, size: 15),
                  label: const Text('Export PDF'),
                ),
              ),
              const SizedBox(height: 10),
              _agingTableCard(context, rec, c.credit, fmt),
              const SizedBox(height: 22),
              SectionHeader(
                title: 'Payables Aging (To Give)',
                subtitle: 'You owe ${pay.length} parties',
              ),
              const SizedBox(height: 10),
              _agingTableCard(context, pay, c.debit, fmt),
            ],
          ),
        ),
      ),
    );
  }

  Widget _agingTableCard(
    BuildContext context,
    List<AgingRow> rows,
    Color accent,
    String Function(Money) fmt,
  ) {
    final c = context.colors;
    if (rows.isEmpty) {
      return SmrtSurface(
        padding: const EdgeInsets.all(20),
        child: Text(
          'No outstanding balances in this category.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      );
    }

    return SmrtSurface(
      padding: const EdgeInsets.all(12),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: DataTable(
          headingRowHeight: 38,
          dataRowMinHeight: 42,
          dataRowMaxHeight: 52,
          columnSpacing: 20,
          columns: const [
            DataColumn(label: Text('Party')),
            DataColumn(label: Text('Current'), numeric: true),
            DataColumn(label: Text('1–30d'), numeric: true),
            DataColumn(label: Text('31–60d'), numeric: true),
            DataColumn(label: Text('61–90d'), numeric: true),
            DataColumn(label: Text('90+d'), numeric: true),
            DataColumn(label: Text('Total'), numeric: true),
          ],
          rows: rows.map((r) {
            return DataRow(
              cells: [
                DataCell(
                  Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        r.partySummary.party.name,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      if (r.maxOverdueDays > 0)
                        Text(
                          '${r.maxOverdueDays}d overdue',
                          style: TextStyle(fontSize: 11, color: c.warning),
                        ),
                    ],
                  ),
                ),
                DataCell(Text(fmt(r.currentAmount),
                    style:
                        SmrtTheme.numeric(size: 13, weight: FontWeight.w500))),
                DataCell(Text(fmt(r.days1To30),
                    style:
                        SmrtTheme.numeric(size: 13, weight: FontWeight.w500))),
                DataCell(Text(fmt(r.days31To60),
                    style: SmrtTheme.numeric(
                      size: 13,
                      weight: FontWeight.w500,
                      color: r.days31To60.isPositive ? c.warning : c.inkMuted,
                    ))),
                DataCell(Text(fmt(r.days61To90),
                    style: SmrtTheme.numeric(
                      size: 13,
                      weight: FontWeight.w600,
                      color: r.days61To90.isPositive ? c.warning : c.inkMuted,
                    ))),
                DataCell(Text(fmt(r.days90Plus),
                    style: SmrtTheme.numeric(
                      size: 13,
                      weight: FontWeight.w600,
                      color: r.days90Plus.isPositive ? c.debit : c.inkMuted,
                    ))),
                DataCell(Text(
                  fmt(r.partySummary.netBalance.abs()),
                  style: SmrtTheme.numeric(size: 13.5, color: accent),
                )),
              ],
            );
          }).toList(),
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // 3. Profit & Loss Statement
  // ---------------------------------------------------------------------------

  Widget _buildProfitLossTab(
    BuildContext context,
    LedgerController ctrl,
    String Function(Money) fmt,
  ) {
    final c = context.colors;
    final pnl = ctrl.getProfitAndLoss();
    final isProfit = pnl.netProfit.paise >= 0;

    return SingleChildScrollView(
      padding: EdgeInsets.all(context.isMobile ? 16 : 24),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 960),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SmrtSurface(
                color: isProfit ? c.creditSoft : c.debitSoft,
                padding: const EdgeInsets.all(20),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          isProfit ? 'NET PROFIT' : 'NET LOSS',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: isProfit ? c.credit : c.debit,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          fmt(pnl.netProfit.abs()),
                          style: SmrtTheme.numeric(
                            size: 28,
                            color: isProfit ? c.credit : c.debit,
                          ),
                        ),
                      ],
                    ),
                    StatusTag(
                      label: 'Margin ${pnl.netMarginBps.format()}',
                      fg: isProfit ? c.credit : c.debit,
                      bg: c.surface,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              SmrtSurface(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('INCOME',
                        style: Theme.of(context).textTheme.labelSmall),
                    const SizedBox(height: 8),
                    _pnlLine('Sales (Net of GST)', fmt(pnl.totalSales), c.credit),
                    _pnlLine('Direct Cash & Other Income', fmt(pnl.otherIncome),
                        c.credit),
                    const Divider(height: 20),
                    _pnlLine('Total Income', fmt(pnl.totalIncome), c.inkPrimary,
                        bold: true),
                    const SizedBox(height: 20),
                    Text('EXPENSES & COST OF GOODS',
                        style: Theme.of(context).textTheme.labelSmall),
                    const SizedBox(height: 8),
                    _pnlLine('Purchases (Net of GST)', fmt(pnl.totalPurchases),
                        c.debit),
                    _pnlLine('Operating & Cash Expenses',
                        fmt(pnl.operatingExpenses), c.debit),
                    const Divider(height: 20),
                    _pnlLine('Total Expenses', fmt(pnl.totalExpenses),
                        c.inkPrimary,
                        bold: true),
                  ],
                ),
              ),
              if (pnl.expenseByCategory.isNotEmpty) ...[
                const SizedBox(height: 16),
                SmrtSurface(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('EXPENSE BREAKDOWN BY CATEGORY',
                          style: Theme.of(context).textTheme.labelSmall),
                      const SizedBox(height: 10),
                      ...pnl.expenseByCategory.entries.map(
                        (e) => _pnlLine(e.key, fmt(e.value), c.inkSecondary),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _pnlLine(String label, String value, Color valueColor,
      {bool bold = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
                fontSize: bold ? 14.5 : 13.5,
              ),
            ),
          ),
          Text(
            value,
            style: SmrtTheme.numeric(
              size: bold ? 15 : 14,
              weight: bold ? FontWeight.w700 : FontWeight.w600,
              color: valueColor,
            ),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // 4. Trial Balance (Derived strictly from `journal_lines`)
  // ---------------------------------------------------------------------------

  Widget _buildTrialBalanceTab(
    BuildContext context,
    LedgerController ctrl,
    String Function(Money) fmt,
  ) {
    final c = context.colors;
    final tb = ctrl.getTrialBalance();

    return SingleChildScrollView(
      padding: EdgeInsets.all(context.isMobile ? 16 : 24),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 960),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('Trial Balance (Double-Entry)',
                      style: Theme.of(context).textTheme.titleMedium),
                  StatusTag(
                    label: tb.isBalanced
                        ? 'Books Balanced ✓ (Exact Paisa)'
                        : 'Out of Balance',
                    fg: tb.isBalanced ? c.credit : c.debit,
                    bg: tb.isBalanced ? c.creditSoft : c.debitSoft,
                  ),
                ],
              ),
              const SizedBox(height: 12),
              SmrtSurface(
                padding: const EdgeInsets.all(14),
                child: Column(
                  children: [
                    Row(
                      children: [
                        const Expanded(
                          flex: 5,
                          child: Text('Account Head',
                              style: TextStyle(
                                  fontWeight: FontWeight.w700, fontSize: 12.5)),
                        ),
                        Expanded(
                          flex: 3,
                          child: Text('Debit (Dr)',
                              textAlign: TextAlign.right,
                              style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 12.5,
                                  color: c.debit)),
                        ),
                        Expanded(
                          flex: 3,
                          child: Text('Credit (Cr)',
                              textAlign: TextAlign.right,
                              style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 12.5,
                                  color: c.credit)),
                        ),
                      ],
                    ),
                    const Divider(height: 16),
                    ...tb.rows.map(
                      (r) => Padding(
                        padding: const EdgeInsets.symmetric(vertical: 7),
                        child: Row(
                          children: [
                            Expanded(
                              flex: 5,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    r.accountCode.isNotEmpty
                                        ? '${r.accountCode} · ${r.accountName}'
                                        : r.accountName,
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w600),
                                  ),
                                  Text(
                                    r.groupName,
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodySmall
                                        ?.copyWith(fontSize: 11),
                                  ),
                                ],
                              ),
                            ),
                            Expanded(
                              flex: 3,
                              child: Text(
                                r.debit.isPositive ? fmt(r.debit) : '-',
                                textAlign: TextAlign.right,
                                style: SmrtTheme.numeric(
                                  size: 13.5,
                                  weight: FontWeight.w600,
                                  color: r.debit.isPositive
                                      ? c.inkPrimary
                                      : c.inkMuted,
                                ),
                              ),
                            ),
                            Expanded(
                              flex: 3,
                              child: Text(
                                r.credit.isPositive ? fmt(r.credit) : '-',
                                textAlign: TextAlign.right,
                                style: SmrtTheme.numeric(
                                  size: 13.5,
                                  weight: FontWeight.w600,
                                  color: r.credit.isPositive
                                      ? c.inkPrimary
                                      : c.inkMuted,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const Divider(height: 20),
                    Row(
                      children: [
                        const Expanded(
                          flex: 5,
                          child: Text('GRAND TOTAL',
                              style: TextStyle(fontWeight: FontWeight.w800)),
                        ),
                        Expanded(
                          flex: 3,
                          child: Text(
                            fmt(tb.totalDebit),
                            textAlign: TextAlign.right,
                            style: SmrtTheme.numeric(size: 15, color: c.brand),
                          ),
                        ),
                        Expanded(
                          flex: 3,
                          child: Text(
                            fmt(tb.totalCredit),
                            textAlign: TextAlign.right,
                            style: SmrtTheme.numeric(size: 15, color: c.brand),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // 5. Balance Sheet (Assets = Liabilities + Equity + Net P&L)
  // ---------------------------------------------------------------------------

  Widget _buildBalanceSheetTab(
    BuildContext context,
    LedgerController ctrl,
    String Function(Money) fmt,
  ) {
    final c = context.colors;
    final bs = ctrl.getBalanceSheet();

    return SingleChildScrollView(
      padding: EdgeInsets.all(context.isMobile ? 16 : 24),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1020),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('Balance Sheet (Assets = Liabilities + Equity)',
                      style: Theme.of(context).textTheme.titleMedium),
                  StatusTag(
                    label: bs.isBalanced ? 'Tallied ✓' : 'Imbalance Detected',
                    fg: bs.isBalanced ? c.credit : c.debit,
                    bg: bs.isBalanced ? c.creditSoft : c.debitSoft,
                  ),
                ],
              ),
              const SizedBox(height: 14),
              LayoutBuilder(
                builder: (context, constraints) {
                  final wide = constraints.maxWidth >= 720;
                  final assetsCard = SmrtSurface(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('ASSETS',
                            style: Theme.of(context).textTheme.labelSmall),
                        const SizedBox(height: 8),
                        if (bs.assets.isEmpty)
                          Text('No asset balances yet.',
                              style: Theme.of(context).textTheme.bodySmall)
                        else
                          ...bs.assets.map((row) => _pnlLine(
                              '${row.name} (${row.subGroup})',
                              fmt(row.amount),
                              c.inkPrimary)),
                        const Divider(height: 20),
                        _pnlLine('Total Assets', fmt(bs.totalAssets), c.brand,
                            bold: true),
                      ],
                    ),
                  );

                  final liabEqCard = SmrtSurface(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('LIABILITIES & CAPITAL / EQUITY',
                            style: Theme.of(context).textTheme.labelSmall),
                        const SizedBox(height: 8),
                        ...bs.liabilities.map((row) => _pnlLine(
                            '${row.name} (${row.subGroup})',
                            fmt(row.amount),
                            c.debit)),
                        ...bs.equity.map((row) => _pnlLine(
                            '${row.name} (${row.subGroup})',
                            fmt(row.amount),
                            c.inkPrimary)),
                        _pnlLine(
                          bs.netProfitOrLoss.paise >= 0
                              ? 'Current Period Net Profit'
                              : 'Current Period Net Loss',
                          fmt(bs.netProfitOrLoss),
                          bs.netProfitOrLoss.paise >= 0 ? c.credit : c.debit,
                        ),
                        const Divider(height: 20),
                        _pnlLine(
                          'Total Liabilities & Equity',
                          fmt(bs.totalLiabilitiesAndEquity),
                          c.brand,
                          bold: true,
                        ),
                      ],
                    ),
                  );

                  if (wide) {
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: assetsCard),
                        const SizedBox(width: 14),
                        Expanded(child: liabEqCard),
                      ],
                    );
                  }
                  return Column(
                    children: [
                      assetsCard,
                      const SizedBox(height: 14),
                      liabEqCard,
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // 6. GST Summary (GSTR-1 Outward, GSTR-2 ITC, Rate Slabs, HSN Summary)
  // ---------------------------------------------------------------------------

  Widget _buildGstSummaryTab(
    BuildContext context,
    LedgerController ctrl,
    String Function(Money) fmt,
  ) {
    final c = context.colors;
    final gst = ctrl.getGstSummary();

    return SingleChildScrollView(
      padding: EdgeInsets.all(context.isMobile ? 16 : 24),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1100),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (!ctrl.gstEnabled)
                Padding(
                  padding: const EdgeInsets.only(bottom: 16),
                  child: SmrtSurface(
                    color: c.warningSoft,
                    padding: const EdgeInsets.all(14),
                    child: Row(
                      children: [
                        Icon(LucideIcons.info, size: 18, color: c.warning),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'GST Mode is currently OFF for new bills. Historical GST records remain preserved below.',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: c.warning,
                            ),
                          ),
                        ),
                        FilledButton(
                          onPressed: () => ctrl.toggleGstMode(true),
                          child: const Text('Turn GST ON'),
                        ),
                      ],
                    ),
                  ),
                ),

              // Top GST Liability KPI Row
              Row(
                children: [
                  Expanded(
                    child: MetricCard(
                      label: 'Output GST (GSTR-1)',
                      value: fmt(gst.totalOutputTax),
                      subtitle:
                          '${gst.outwardInvoiceCount} ${gst.outwardInvoiceCount == 1 ? "sale" : "sales"} · Taxable ${fmt(gst.outwardTaxable)}',
                      icon: LucideIcons.arrowUpRight,
                      accentColor: c.debit,
                      accentSoft: c.debitSoft,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: MetricCard(
                      label: 'Input Tax Credit (ITC)',
                      value: fmt(gst.totalInputTax),
                      subtitle:
                          '${gst.inwardInvoiceCount} ${gst.inwardInvoiceCount == 1 ? "purchase" : "purchases"} · Taxable ${fmt(gst.inwardTaxable)}',
                      icon: LucideIcons.arrowDownLeft,
                      accentColor: c.credit,
                      accentSoft: c.creditSoft,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: MetricCard(
                      label: gst.netGstPayable.paise >= 0
                          ? 'Net GST Payable'
                          : 'ITC Carry Forward',
                      value: fmt(gst.netGstPayable.abs()),
                      subtitle:
                          'B2B: ${fmt(gst.b2bTaxable)} · B2C: ${fmt(gst.b2cTaxable)}',
                      icon: LucideIcons.landmark,
                      accentColor: gst.netGstPayable.paise >= 0
                          ? c.warning
                          : c.credit,
                      accentSoft: gst.netGstPayable.paise >= 0
                          ? c.warningSoft
                          : c.creditSoft,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),

              // Tax Component Breakup (CGST / SGST / IGST / Cess)
              SmrtSurface(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SectionHeader(
                      title: 'Tax Head Summary (CGST · SGST/UTGST · IGST · Cess)',
                      trailing: OutlinedButton.icon(
                        onPressed: () async {
                          final msg = await ctrl.exportGstSummaryCsv();
                          if (context.mounted) showSmrtSnack(context, msg);
                        },
                        icon: const Icon(LucideIcons.sheet, size: 15),
                        label: const Text('Export CSV'),
                      ),
                    ),
                    const SizedBox(height: 10),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: DataTable(
                        headingRowHeight: 38,
                        columns: const [
                          DataColumn(label: Text('Particulars')),
                          DataColumn(label: Text('Taxable'), numeric: true),
                          DataColumn(label: Text('CGST'), numeric: true),
                          DataColumn(label: Text('SGST/UTGST'), numeric: true),
                          DataColumn(label: Text('IGST'), numeric: true),
                          DataColumn(label: Text('Cess'), numeric: true),
                          DataColumn(label: Text('Total Tax'), numeric: true),
                        ],
                        rows: [
                          DataRow(cells: [
                            const DataCell(Text('Outward Sales (GSTR-1)',
                                style: TextStyle(fontWeight: FontWeight.w600))),
                            DataCell(Text(fmt(gst.outwardTaxable),
                                style: SmrtTheme.numeric(size: 13))),
                            DataCell(Text(fmt(gst.outwardCgst),
                                style: SmrtTheme.numeric(size: 13))),
                            DataCell(Text(fmt(gst.outwardSgst),
                                style: SmrtTheme.numeric(size: 13))),
                            DataCell(Text(fmt(gst.outwardIgst),
                                style: SmrtTheme.numeric(size: 13))),
                            DataCell(Text(fmt(gst.outwardCess),
                                style: SmrtTheme.numeric(size: 13))),
                            DataCell(Text(fmt(gst.totalOutputTax),
                                style: SmrtTheme.numeric(
                                    size: 13.5, color: c.debit))),
                          ]),
                          DataRow(cells: [
                            const DataCell(Text('Inward Purchases (ITC)',
                                style: TextStyle(fontWeight: FontWeight.w600))),
                            DataCell(Text(fmt(gst.inwardTaxable),
                                style: SmrtTheme.numeric(size: 13))),
                            DataCell(Text(fmt(gst.inwardCgst),
                                style: SmrtTheme.numeric(size: 13))),
                            DataCell(Text(fmt(gst.inwardSgst),
                                style: SmrtTheme.numeric(size: 13))),
                            DataCell(Text(fmt(gst.inwardIgst),
                                style: SmrtTheme.numeric(size: 13))),
                            DataCell(Text(fmt(gst.inwardCess),
                                style: SmrtTheme.numeric(size: 13))),
                            DataCell(Text(fmt(gst.totalInputTax),
                                style: SmrtTheme.numeric(
                                    size: 13.5, color: c.credit))),
                          ]),
                        ],
                      ),
                    ),
                  ],
                ),
              ),

              if (gst.hsnRows.isNotEmpty) ...[
                const SizedBox(height: 16),
                SmrtSurface(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const SectionHeader(
                        title: 'HSN / SAC Outward Summary',
                        subtitle: 'Ready for GSTR-1 Table 12 filing',
                      ),
                      const SizedBox(height: 10),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: DataTable(
                          headingRowHeight: 36,
                          columns: const [
                            DataColumn(label: Text('HSN / SAC')),
                            DataColumn(label: Text('Qty'), numeric: true),
                            DataColumn(label: Text('Taxable'), numeric: true),
                            DataColumn(label: Text('CGST'), numeric: true),
                            DataColumn(label: Text('SGST'), numeric: true),
                            DataColumn(label: Text('IGST'), numeric: true),
                            DataColumn(label: Text('Total Tax'), numeric: true),
                          ],
                          rows: gst.hsnRows
                              .map(
                                (h) => DataRow(cells: [
                                  DataCell(Text(h.hsnSac,
                                      style: SmrtTheme.mono(size: 12))),
                                  DataCell(
                                      Text('${h.quantity.format()} ${h.unit}')),
                                  DataCell(Text(fmt(h.taxableValue),
                                      style: SmrtTheme.numeric(size: 13))),
                                  DataCell(Text(fmt(h.cgst),
                                      style: SmrtTheme.numeric(size: 13))),
                                  DataCell(Text(fmt(h.sgst),
                                      style: SmrtTheme.numeric(size: 13))),
                                  DataCell(Text(fmt(h.igst),
                                      style: SmrtTheme.numeric(size: 13))),
                                  DataCell(Text(fmt(h.totalTax),
                                      style: SmrtTheme.numeric(
                                          size: 13, color: c.brand))),
                                ]),
                              )
                              .toList(),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
