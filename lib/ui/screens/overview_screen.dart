import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/constants/accounting_constants.dart';
import '../../core/models/forecast.dart';
import '../../core/models/ledger_entry.dart';
import '../../core/models/money.dart';
import '../../core/models/party.dart';
import '../../core/models/report_models.dart';
import '../../core/models/app_part.dart';
import '../../core/state/ledger_controller.dart';
import '../../core/utils/date_helpers.dart';
import '../l10n/material.dart';
import '../sheets/entry_detail_sheet.dart';
import '../sheets/party_form_sheet.dart';
import '../sheets/quick_entry_sheet.dart';
import '../sheets/recurring_sheets.dart';
import '../sheets/vault_security_sheets.dart';
import '../app_section.dart';
import '../sheets/recurring_bill_sheet.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';
import '../widgets/page_frame.dart';
import 'approvals_screen.dart';
import 'backups_screen.dart';
import 'bill_editor_screen.dart';
import 'books_screen.dart';
import 'collect_today_screen.dart';
import 'items_screen.dart';
import 'loans_screen.dart';
import 'month_end_screen.dart';
import 'statement_page.dart';

class OverviewScreen extends StatelessWidget {
  final ValueChanged<AppSection> onOpen;
  final void Function(String partyId) onOpenParty;

  const OverviewScreen({
    super.key,
    required this.onOpen,
    required this.onOpenParty,
  });

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final c = context.colors;
    final stats = ctrl.dashboardStats;
    final profile = ctrl.profile;
    final isWide = MediaQuery.sizeOf(context).width >= 960;

    final fmt = ctrl.formatMoney;
    final bal = ctrl.formatBalance;

    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        context.isMobile ? 16 : 28,
        context.isMobile ? 12 : 24,
        context.isMobile ? 16 : 28,
        96,
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1240),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildHeroBar(context, ctrl),
              const SizedBox(height: 18),

              if (stats != null) ...[
              LayoutBuilder(
                builder: (context, constraints) {
                  final cols = constraints.maxWidth >= 820 ? 4 : 2;
                  const gap = 12.0;
                  final tileW = (constraints.maxWidth - gap * (cols - 1)) / cols;
                  return Wrap(
                    spacing: gap,
                    runSpacing: gap,
                    children: [
                      SizedBox(
                        width: tileW,
                        child: MetricCard(
                          label: 'To Collect',
                          value: bal(stats.totalReceivable),
                          subtitle:
                              'From ${stats.receivablePartyCount} ${stats.receivablePartyCount == 1 ? "party" : "parties"}',
                          icon: LucideIcons.arrowDownLeft,
                          accentColor: c.credit,
                          accentSoft: c.creditSoft,
                          onTap: () => onOpen(AppSection.parties),
                        ),
                      ),
                      SizedBox(
                        width: tileW,
                        child: MetricCard(
                          label: 'To Pay',
                          value: bal(stats.totalPayable),
                          subtitle:
                              'To ${stats.payablePartyCount} ${stats.payablePartyCount == 1 ? "party" : "parties"}',
                          icon: LucideIcons.arrowUpRight,
                          accentColor: c.debit,
                          accentSoft: c.debitSoft,
                          onTap: () => onOpen(AppSection.parties),
                        ),
                      ),
                      SizedBox(
                        width: tileW,
                        child: MetricCard(
                          label: 'Cash & Bank',
                          value: bal(stats.totalCashAndBank),
                          subtitle: '${ctrl.accounts.length} active accounts',
                          icon: LucideIcons.landmark,
                          accentColor: c.brand,
                          accentSoft: c.brandSoft,
                          onTap: () => onOpen(AppSection.cashbook),
                        ),
                      ),
                      SizedBox(
                        width: tileW,
                        child: MetricCard(
                          label: 'Net Position',
                          value: bal(stats.netPosition.abs()),
                          subtitle: !stats.netPosition.isNegative
                              ? 'Net Receivable · FY ${profile.financialYear}'
                              : 'Net Payable · FY ${profile.financialYear}',
                          icon: LucideIcons.scale,
                          accentColor:
                              !stats.netPosition.isNegative ? c.credit : c.debit,
                          accentSoft: !stats.netPosition.isNegative
                              ? c.creditSoft
                              : c.debitSoft,
                          onTap: () => onOpen(AppSection.reports),
                        ),
                      ),
                    ],
                  );
                },
              ),
              const SizedBox(height: 12),
              _buildToday(context, stats, bal),
              const SizedBox(height: 18),

              ],
              if (ctrl.alerts.isNotEmpty) ...[
                _AlertsCard(onOpen: onOpen),
                const SizedBox(height: 14),
              ],
              if (ctrl.canCreate && dueRecurringRules(ctrl).isNotEmpty) ...[
                _buildRecurringDue(context, ctrl),
                const SizedBox(height: 14),
              ],
              if (ctrl.canCreate && dueRecurringBills(ctrl).isNotEmpty) ...[
                _dueBanner(
                  context,
                  dueRecurringBills(ctrl).length == 1
                      ? '"${dueRecurringBills(ctrl).single.title}" is due to be billed'
                      : '${dueRecurringBills(ctrl).length} recurring bills are due',
                  review: const RecurringBillsSheet(),
                  action: 'Make',
                  onAction: () => makeDueBills(context),
                ),
                const SizedBox(height: 14),
              ],
              if (itemsRunningLow(ctrl) case final low when low.isNotEmpty && ctrl.alerts.isEmpty && ctrl.shows(AppPart.items)) ...[
                _dueBanner(
                  context,
                  low.length == 1 ? '${low.single.item.name} is running low' : '${low.length} items are running low',
                  icon: LucideIcons.package,
                  action: 'See',
                  onAction: () => onOpen(AppSection.items),
                ),
                const SizedBox(height: 14),
              ],
              if (ctrl.canCreate) ...[
                _buildQuickActions(context, ctrl),
                const SizedBox(height: 22),
              ],

              if (stats == null)
                _buildRecentActivityCard(context, ctrl, fmt)
              else if (isWide)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      flex: 6,
                      child: Column(
                        children: [
                          _buildCashflowCard(context, ctrl, stats, bal),
                          const SizedBox(height: 16),
                          const _ForecastCard(),
                          const SizedBox(height: 16),
                          _buildRecentActivityCard(context, ctrl, fmt),
                        ],
                      ),
                    ),
                    const SizedBox(width: 18),
                    Expanded(
                      flex: 4,
                      child: Column(
                        children: [
                          if (ctrl.gstEnabled) ...[
                            _buildGstSnapshotCard(context, stats, fmt),
                            const SizedBox(height: 16),
                          ],
                          _buildOverdueRemindersCard(
                              context, stats.overdueParties, fmt),
                          const SizedBox(height: 16),
                          _buildAccountsSnapshot(context, ctrl, bal),
                        ],
                      ),
                    ),
                  ],
                )
              else ...[
                if (ctrl.gstEnabled) ...[
                  _buildGstSnapshotCard(context, stats, fmt),
                  const SizedBox(height: 14),
                ],
                if (stats.overdueParties.isNotEmpty) ...[
                  _buildOverdueRemindersCard(context, stats.overdueParties, fmt),
                  const SizedBox(height: 14),
                ],
                const _ForecastCard(),
                const SizedBox(height: 14),
                _buildCashflowCard(context, ctrl, stats, bal),
                const SizedBox(height: 14),
                _buildAccountsSnapshot(context, ctrl, bal),
                const SizedBox(height: 14),
                _buildRecentActivityCard(context, ctrl, fmt),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildToday(BuildContext context, DashboardStats stats, String Function(Money) fmt) {
    final c = context.colors;
    return SmrtSurface(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          for (final (label, value, color) in [
            ("Today's sales", stats.todaySales, c.brand),
            ('Money in today', stats.todayCollections, c.credit),
            ("Today's expenses", stats.todayExpenses, c.debit),
          ])
            Expanded(child: _miniStat(context, label, fmt(value), color)),
        ],
      ),
    );
  }

  Widget _buildHeroBar(BuildContext context, LedgerController ctrl) {
    final c = context.colors;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              PlainText(
                ctrl.profile.businessName,
                style: Theme.of(context).textTheme.headlineMedium,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 2),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(LucideIcons.shieldCheck, size: 13.5, color: c.credit),
                      const SizedBox(width: 4),
                      Text(
                        ctrl.activeVaultRef?.fileName ?? 'Encrypted Vault',
                        style: SmrtTheme.mono(size: 11.5, color: c.inkSecondary),
                      ),
                    ],
                  ),
                  Text('·', style: TextStyle(color: c.inkMuted)),
                  Text(
                    'FY ${ctrl.profile.financialYear}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  if (ctrl.profile.periodLockedUntil != null) ...[
                    Text('·', style: TextStyle(color: c.inkMuted)),
                    StatusTag(
                      label:
                          'Locked ≤ ${DateHelpers.compactDate.format(ctrl.profile.periodLockedUntil!)}',
                      fg: c.warning,
                      bg: c.warningSoft,
                      icon: LucideIcons.lock,
                    ),
                  ],
                  if (ctrl.branches.isNotEmpty)
                    PopupMenuButton<String>(
                      tooltip: 'Choose a branch',
                      initialValue: ctrl.activeBranchId ?? '',
                      onSelected: (id) => ctrl.setActiveBranch(id.isEmpty ? null : id),
                      itemBuilder: (_) => [
                        const PopupMenuItem(value: '', child: Text('All branches')),
                        for (final b in ctrl.branches)
                          PopupMenuItem(value: b.id, child: PlainText(b.name)),
                      ],
                      child: StatusTag(
                        icon: LucideIcons.store,
                        label: ctrl.branches
                                .where((b) => b.id == ctrl.activeBranchId)
                                .firstOrNull
                                ?.name ??
                            'All branches',
                        fg: c.brand,
                        bg: c.brandSoft,
                      ),
                    ),
                  if (ctrl.gstEnabled && ctrl.profile.gstin.isNotEmpty) ...[
                    Text('·', style: TextStyle(color: c.inkMuted)),
                    Text(
                      'GSTIN ${ctrl.profile.gstin}',
                      style: SmrtTheme.mono(size: 11, color: c.inkSecondary),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
        if (!context.isMobile)
          Row(
            children: [
              if (ctrl.canExport) ...[
                OutlinedButton.icon(
                  onPressed: () => runWithFeedback(context, ctrl.exportEncryptedVaultCopy),
                  icon: const Icon(LucideIcons.download, size: 15),
                  label: const Text('Backup .smrtledg'),
                ),
                const SizedBox(width: 8),
              ],
              if (ctrl.canCreate && ctrl.shows(AppPart.bills)) FilledButton.icon(
                onPressed: () => openBillEditor(context),
                icon: const Icon(LucideIcons.receiptText, size: 16),
                label: const Text('New bill'),
              ),
            ],
          ),
      ],
    );
  }

  Widget _buildRecurringDue(BuildContext context, LedgerController ctrl) {
    final due = dueRecurringRules(ctrl);
    return _dueBanner(
      context,
      due.length == 1 ? '"${due.single.title}" is due' : '${due.length} recurring entries are due',
      review: const RecurringAndTemplatesSheet(),
      action: 'Add',
      onAction: () => postDueRecurring(context),
    );
  }

  Widget _dueBanner(
    BuildContext context,
    String text, {
    Widget? review,
    IconData icon = LucideIcons.repeat,
    required String action,
    required VoidCallback onAction,
  }) {
    final c = context.colors;
    return SmrtSurface(
      color: c.brassSoft,
      padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
      child: Row(
        children: [
          Icon(icon, size: 17, color: c.brass),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            ),
          ),
          if (review != null)
            TextButton(
              onPressed: () => showSmrtSheet<void>(context: context, builder: (_) => review),
              child: const Text('Review'),
            ),
          FilledButton(onPressed: onAction, child: Text(action)),
        ],
      ),
    );
  }

  Widget _buildQuickActions(BuildContext context, LedgerController ctrl) {
    final c = context.colors;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          _quickBtn(
            context,
            label: 'You gave',
            icon: LucideIcons.arrowUpRight,
            fg: c.debit,
            bg: c.debitSoft,
            onTap: () => showSmrtSheet(
              context: context,
              builder: (_) => const QuickEntrySheet(
                initialType: VoucherType.youGave,
              ),
            ),
          ),
          const SizedBox(width: 8),
          _quickBtn(
            context,
            label: 'You got',
            icon: LucideIcons.arrowDownLeft,
            fg: c.credit,
            bg: c.creditSoft,
            onTap: () => showSmrtSheet(
              context: context,
              builder: (_) => const QuickEntrySheet(
                initialType: VoucherType.youGot,
              ),
            ),
          ),
          const SizedBox(width: 8),
          if (ctrl.shows(AppPart.bills)) ...[
          _quickBtn(
            context,
            label: 'Sale bill',
            icon: LucideIcons.filePlus,
            fg: c.brand,
            bg: c.brandSoft,
            onTap: () => openBillEditor(context),
          ),
          const SizedBox(width: 8),
          _quickBtn(
            context,
            label: 'Purchase bill',
            icon: LucideIcons.shoppingBag,
            fg: c.brass,
            bg: c.brassSoft,
            onTap: () => openBillEditor(context, type: VoucherType.purchaseBill),
          ),
          const SizedBox(width: 8),
          ],
          _quickBtn(
            context,
            label: 'Add Party',
            icon: LucideIcons.userPlus,
            fg: c.inkPrimary,
            bg: c.surface,
            bordered: true,
            onTap: () => showSmrtSheet(
              context: context,
              builder: (_) => const PartyFormSheet(),
            ),
          ),
          const SizedBox(width: 8),
          _quickBtn(
            context,
            label: 'Cash Out / Expense',
            icon: LucideIcons.wallet,
            fg: c.inkPrimary,
            bg: c.surface,
            bordered: true,
            onTap: () => showSmrtSheet(
              context: context,
              builder: (_) => const QuickEntrySheet(
                initialType: VoucherType.cashOut,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _quickBtn(
    BuildContext context, {
    required String label,
    required IconData icon,
    required Color fg,
    required Color bg,
    bool bordered = false,
    required VoidCallback onTap,
  }) {
    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(11),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(11),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(11),
            border: Border.all(
              color: bordered
                  ? context.colors.border
                  : fg.withValues(alpha: 0.22),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 15, color: fg),
              const SizedBox(width: 7),
              Text(
                label,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: fg,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCashflowCard(
    BuildContext context,
    LedgerController ctrl,
    DashboardStats stats,
    String Function(Money) fmt,
  ) {
    final c = context.colors;
    return SmrtSurface(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionHeader(
            title: '6-Month Cashflow Trend',
            subtitle:
                'This month: In ${fmt(stats.monthInflow)} · Out ${fmt(stats.monthOutflow)}',
            trailing: TextButton(
              onPressed: () => onOpen(AppSection.reports),
              child: const Text('Full Reports'),
            ),
          ),
          const SizedBox(height: 14),
          CashflowBarChart(
            points: stats.cashflowHistory,
            formatAmount: fmt,
          ),
          const SizedBox(height: 14),
          Divider(color: c.border),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: _miniStat(
                  context,
                  'This Month Sales',
                  fmt(stats.monthSales),
                  c.credit,
                ),
              ),
              Expanded(
                child: _miniStat(
                  context,
                  'This Month Purchases',
                  fmt(stats.monthPurchases),
                  c.debit,
                ),
              ),
              Expanded(
                child: _miniStat(
                  context,
                  'Monthly Net Cash',
                  fmt(stats.netMonthCashflow),
                  !stats.netMonthCashflow.isNegative ? c.brand : c.debit,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _miniStat(
    BuildContext context,
    String label,
    String value,
    Color color,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 2),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(value, style: SmrtTheme.numeric(size: 15, color: color)),
        ),
      ],
    );
  }

  Widget _buildGstSnapshotCard(
    BuildContext context,
    DashboardStats stats,
    String Function(Money) fmt,
  ) {
    final c = context.colors;
    final netGst = stats.netGstPayable;
    return SmrtSurface(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionHeader(
            title: 'Monthly GST Summary',
            trailing: TextButton(
              onPressed: () => onOpen(AppSection.tax),
              child: const Text('GST returns'),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Output GST',
                        style: Theme.of(context).textTheme.bodySmall),
                    const SizedBox(height: 2),
                    Text(
                      fmt(stats.outputGstThisMonth),
                      style: SmrtTheme.numeric(size: 16, color: c.inkPrimary),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Input ITC',
                        style: Theme.of(context).textTheme.bodySmall),
                    const SizedBox(height: 2),
                    Text(
                      fmt(stats.inputGstThisMonth),
                      style: SmrtTheme.numeric(size: 16, color: c.credit),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      !netGst.isNegative ? 'Net Payable' : 'ITC Surplus',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      fmt(netGst.abs()),
                      style: SmrtTheme.numeric(
                        size: 16,
                        color: !netGst.isNegative ? c.warning : c.credit,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildOverdueRemindersCard(
    BuildContext context,
    List<PartySummary> overdue,
    String Function(Money) fmt,
  ) {
    final c = context.colors;
    return SmrtSurface(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionHeader(
            title: 'Payment Reminders (${overdue.length})',
            subtitle: 'Late payments and parties near their limit',
            trailing: TextButton(
              onPressed: () => CollectTodayScreen.open(context),
              child: const Text('Collect today'),
            ),
          ),
          const SizedBox(height: 10),
          if (overdue.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Row(
                children: [
                  Icon(LucideIcons.circleCheck, size: 17, color: c.credit),
                  const SizedBox(width: 8),
                  Text(
                    'All party dues are on schedule.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            )
          else
            ...overdue.map((s) {
              final days = DateHelpers.daysOverdue(s.oldestUnpaidDueDate);
              return Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Row(
                  children: [
                    PartyAvatar(
                      initials: s.party.initials,
                      seed: s.party.id,
                      size: 36,
                      photoBase64: s.party.photoBase64,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: InkWell(
                        onTap: () => onOpenParty(s.party.id),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            PlainText(
                              s.party.name,
                              style: Theme.of(context)
                                  .textTheme
                                  .bodyMedium
                                  ?.copyWith(fontWeight: FontWeight.w600),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            Text(
                              days > 0
                                  ? 'Overdue by $days days'
                                  : 'Credit limit exceeded',
                              style: TextStyle(
                                fontSize: 11.5,
                                color: c.warning,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          fmt(s.netBalance),
                          style: SmrtTheme.numeric(size: 13.5, color: c.credit),
                        ),
                        InkWell(
                          onTap: () => showSmrtSheet(
                            context: context,
                            builder: (_) =>
                                PaymentReminderSheet(partySummary: s),
                          ),
                          child: Text(
                            'Remind →',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: c.brand,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              );
            }),
        ],
      ),
    );
  }

  Widget _buildAccountsSnapshot(
    BuildContext context,
    LedgerController ctrl,
    String Function(Money) fmt,
  ) {
    final c = context.colors;
    return SmrtSurface(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionHeader(
            title: 'Cash & Bank Accounts',
            trailing: TextButton(
              onPressed: () => onOpen(AppSection.cashbook),
              child: const Text('Cashbook'),
            ),
          ),
          const SizedBox(height: 8),
          ...ctrl.accounts.map(
            (a) => Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                children: [
                  Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: c.surfaceSubtle,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Icon(
                      a.accountType == AccountType.cash
                          ? LucideIcons.banknote
                          : a.accountType == AccountType.upi
                              ? LucideIcons.smartphone
                              : LucideIcons.landmark,
                      size: 15,
                      color: c.brand,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(a.name,
                            style: const TextStyle(fontWeight: FontWeight.w600)),
                        Text(a.accountType.label,
                            style: Theme.of(context).textTheme.bodySmall),
                      ],
                    ),
                  ),
                  Text(
                    fmt(a.currentBalance),
                    style: SmrtTheme.numeric(
                      size: 14.5,
                      color: !a.currentBalance.isNegative ? c.inkPrimary : c.debit,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRecentActivityCard(
    BuildContext context,
    LedgerController ctrl,
    String Function(Money) fmt,
  ) {
    final c = context.colors;
    final entries = ctrl.recentEntries.take(8).toList();

    return SmrtSurface(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionHeader(
            title: 'Recent Ledger Activity',
            subtitle: 'Latest double-entry vouchers across all parties & accounts',
            trailing: TextButton(
              onPressed: () => onOpen(AppSection.reports),
              child: const Text('View Daybook'),
            ),
          ),
          const SizedBox(height: 10),
          if (entries.isEmpty)
            EmptyStateView(
              icon: LucideIcons.bookOpen,
              title: 'No ledger entries yet',
              description:
                  'Record your first You Gave / You Got entry or create a Sale Bill.',
              actionLabel: ctrl.canCreate ? 'Add First Entry' : null,
              onAction: () => showSmrtSheet(
                context: context,
                builder: (_) => const QuickEntrySheet(),
              ),
            )
          else
            ...entries.map((e) => _entryRow(context, e, c, fmt)),
        ],
      ),
    );
  }

  Widget _entryRow(
    BuildContext context,
    LedgerEntry e,
    SmrtColors c,
    String Function(Money) fmt,
  ) {
    final isDr = e.isDebit;
    final color = e.voucherType == VoucherType.contra
        ? c.brand
        : (isDr ? c.debit : c.credit);
    final bg = e.voucherType == VoucherType.contra
        ? c.brandSoft
        : (isDr ? c.debitSoft : c.creditSoft);

    return InkWell(
      onTap: () => openEntry(context, e),
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 4),
        child: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: bg,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(
                e.voucherType == VoucherType.contra
                    ? LucideIcons.arrowLeftRight
                    : e.voucherType.isInvoice
                        ? LucideIcons.fileText
                        : (isDr
                            ? LucideIcons.arrowUpRight
                            : LucideIcons.arrowDownLeft),
                size: 16,
                color: color,
              ),
            ),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    e.partyName?.isNotEmpty == true
                        ? e.partyName!
                        : (e.narration.isNotEmpty
                            ? e.narration
                            : e.voucherType.label),
                    style: const TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 13.5,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${e.voucherType.label} · ${e.voucherNo} · ${DateHelpers.relativeLabel(e.entryDate)}'
                    '${e.hasEditHistory ? " · Edited ${e.version - 1}×" : ""}',
                    style: Theme.of(context)
                        .textTheme
                        .bodySmall
                        ?.copyWith(fontSize: 11.5),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  '${isDr ? "-" : "+"}${fmt(e.amount)}',
                  style: SmrtTheme.numeric(size: 14, color: color),
                ),
                Text(
                  e.paymentMode.label,
                  style: TextStyle(fontSize: 11, color: c.inkMuted),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// What needs a look today, each with a way to it.
class _AlertsCard extends StatelessWidget {
  final ValueChanged<AppSection> onOpen;
  const _AlertsCard({required this.onOpen});

  void _open(BuildContext context, BookAlert a) {
    void page(Widget w) => openPage<void>(context, w, maxWidth: 1000);
    switch (a.kind) {
      case 'overdue':
        CollectTodayScreen.open(context);
      case 'backup':
        page(const BackupsScreen());
      case 'to_pay':
        page(const StatementPage(BookStatement.toPay));
      case 'approval':
        page(const ApprovalsScreen());
      case 'msme':
        openMsmeBills(context);
      case 'loan':
        page(const LoansScreen());
      case 'month_end':
        page(const MonthEndScreen());
      case 'gst':
        onOpen(AppSection.tax);
      case 'low_stock':
        onOpen(AppSection.items);
      case 'overdraft':
        onOpen(AppSection.cashbook);
      default:
        onOpen(AppSection.parties);
    }
  }

  static const _icons = {
    'overdue': LucideIcons.clockAlert,
    'to_pay': LucideIcons.clockAlert,
    'backup': LucideIcons.hardDriveDownload,
    'approval': LucideIcons.badgeCheck,
    'msme': LucideIcons.truck,
    'loan': LucideIcons.handCoins,
    'month_end': LucideIcons.calendarClock,
    'gst': LucideIcons.landmark,
    'low_stock': LucideIcons.package,
    'overdraft': LucideIcons.triangleAlert,
    'credit_limit': LucideIcons.gauge,
  };

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final c = context.colors;
    final alerts = [...ctrl.alerts]..sort((a, b) => (b.isUrgent ? 1 : 0).compareTo(a.isUrgent ? 1 : 0));
    return SmrtSurface(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: Text('Needs a look', style: Theme.of(context).textTheme.titleMedium),
          ),
          for (final a in alerts)
            InkWell(
              onTap: () => _open(context, a),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                child: Row(
                  children: [
                    Icon(_icons[a.kind] ?? LucideIcons.info, size: 17, color: a.isUrgent ? c.debit : c.brass),
                    const SizedBox(width: 11),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            ctrl.privacyMode ? a.title.replaceAll(RegExp(r'[₹\d][\d,.]*\d'), '••••') : a.title,
                            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
                          ),
                          if (a.about.isNotEmpty)
                            Text(
                              ctrl.privacyMode ? a.about.replaceAll(RegExp(r'[₹\d][\d,.]*\d'), '••••') : a.about,
                              style: Theme.of(context).textTheme.bodySmall,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                        ],
                      ),
                    ),
                    Icon(LucideIcons.chevronRight, size: 15, color: c.inkMuted),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Cash and bank over the next four weeks if everything is paid on its day.
class _ForecastCard extends StatelessWidget {
  const _ForecastCard();

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final c = context.colors;
    final steps = ctrl.forecast;
    if (steps.isEmpty) return const SizedBox.shrink();
    final short = steps.where((s) => s.left.isNegative).firstOrNull;
    Widget cell(String t, {Color? color, bool bold = false}) => Expanded(
          flex: 3,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerRight,
            child: Text(t, style: SmrtTheme.numeric(size: 13, color: color, weight: bold ? FontWeight.w700 : FontWeight.w500)),
          ),
        );
    Widget head(String t) => Expanded(
          flex: 3,
          child: Text(t, textAlign: TextAlign.right, style: Theme.of(context).textTheme.bodySmall),
        );
    const gap = SizedBox(width: 8);
    return SmrtSurface(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionHeader(
            title: 'Money in the next 4 weeks',
            subtitle: short == null
                ? 'If bills, loans and regular costs are paid on their day'
                : 'It may run short by ${DateHelpers.compactDate.format(short.until)}',
          ),
          const SizedBox(height: 12),
          Row(children: [const Expanded(flex: 4, child: SizedBox()), head('In'), gap, head('Out'), gap, head('Left')]),
          for (final s in steps)
            Padding(
              padding: const EdgeInsets.only(top: 9),
              child: Row(
                children: [
                  Expanded(
                    flex: 4,
                    child: Text(s.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)),
                  ),
                  cell(ctrl.formatBalance(s.moneyIn), color: s.moneyIn.isZero ? c.inkMuted : c.credit),
                  gap,
                  cell(ctrl.formatBalance(s.moneyOut), color: s.moneyOut.isZero ? c.inkMuted : c.debit),
                  gap,
                  cell(ctrl.formatBalance(s.left), color: s.left.isNegative ? c.debit : c.inkPrimary, bold: true),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
