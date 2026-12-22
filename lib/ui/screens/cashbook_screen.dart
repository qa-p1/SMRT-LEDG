import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/constants/accounting_constants.dart';
import '../../core/models/ledger_entry.dart';
import '../../core/models/money.dart';
import '../../core/state/ledger_controller.dart';
import '../../core/utils/date_helpers.dart';
import '../sheets/entry_detail_sheet.dart';
import '../sheets/quick_entry_sheet.dart';
import '../sheets/vault_security_sheets.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';
import '../widgets/page_frame.dart';
import 'bank_screen.dart';

enum _CashPeriod { today, week, month, all }

/// Daily Cashbook & Bank Book Register across multiple Cash, Bank, and UPI accounts.
class CashbookScreen extends StatefulWidget {
  const CashbookScreen({super.key});

  @override
  State<CashbookScreen> createState() => _CashbookScreenState();
}

class _CashbookScreenState extends State<CashbookScreen> {
  String? _selectedAccountId; // null = All Accounts
  _CashPeriod _period = _CashPeriod.month;
  int _shown = 100;

  DateTime? _periodStart() {
    final now = DateTime.now();
    switch (_period) {
      case _CashPeriod.today:
        return DateTime(now.year, now.month, now.day);
      case _CashPeriod.week:
        return now.subtract(const Duration(days: 7));
      case _CashPeriod.month:
        return DateTime(now.year, now.month, 1);
      case _CashPeriod.all:
        return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final c = context.colors;
    final accounts = ctrl.accounts;
    final start = _periodStart();

    // By what moved, not by the kind of entry: a loan instalment or a journal moves money too.
    final moved = ctrl.moneyByEntry(from: start, accountId: _selectedAccountId);
    final entries = [for (final e in ctrl.queryEntries(startDate: start)) if (moved.containsKey(e.id)) e];
    var periodIn = Money.zero;
    var periodOut = Money.zero;
    for (final e in entries) {
      final m = moved[e.id]!;
      if (m.isNegative) {
        periodOut += m.abs();
      } else {
        periodIn += m;
      }
    }

    final totalLiquid = accounts.fold(Money.zero, (s, a) => s + a.currentBalance);
    final netFlow = periodIn - periodOut;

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
          constraints: const BoxConstraints(maxWidth: 1180),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Header + Actions
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Cashbook & Bank Register',
                            style: Theme.of(context).textTheme.headlineMedium),
                        Text(
                          'Combined Balance: ${bal(totalLiquid)} across ${accounts.length} accounts',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  if (ctrl.canUseBooks) ...[
                    IconButton(
                      tooltip: 'Bank statements',
                      onPressed: () => openPage<void>(context, const BankScreen(), maxWidth: 1000),
                      icon: const Icon(LucideIcons.landmark, size: 18),
                    ),
                    const SizedBox(width: 4),
                  ],
                  if (ctrl.canEdit) OutlinedButton.icon(
                    onPressed: () => showSmrtSheet(
                      context: context,
                      builder: (_) => const PaymentAccountSheet(),
                    ),
                    icon: const Icon(LucideIcons.plus, size: 15),
                    label: const Text('Account'),
                  ),
                ],
              ),
              const SizedBox(height: 16),

              // Payment Account Cards Row
              SizedBox(
                height: 112,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: accounts.length + 1,
                  separatorBuilder: (_, _) => const SizedBox(width: 10),
                  itemBuilder: (context, idx) {
                    if (idx == 0) {
                      final sel = _selectedAccountId == null;
                      return _accountCard(
                        context,
                        title: 'All Accounts',
                        subtitle: '${accounts.length} Cash & Bank',
                        balance: bal(totalLiquid),
                        icon: LucideIcons.layers,
                        selected: sel,
                        onTap: () => setState(() => _selectedAccountId = null),
                      );
                    }
                    final acct = accounts[idx - 1];
                    final sel = _selectedAccountId == acct.id;
                    return _accountCard(
                      context,
                      title: acct.name,
                      subtitle: acct.overdraftLimit.isPositive
                          ? '${bal(acct.currentBalance + acct.overdraftLimit)} left with overdraft'
                          : acct.accountType.label,
                      balance: bal(acct.currentBalance),
                      icon: acct.accountType == AccountType.cash ||
                              acct.accountType == AccountType.pettyCash
                          ? LucideIcons.banknote
                          : acct.accountType == AccountType.upi
                              ? LucideIcons.smartphone
                              : LucideIcons.landmark,
                      selected: sel,
                      onTap: () => setState(() => _selectedAccountId = acct.id),
                      onLongPress: !ctrl.canEdit
                          ? null
                          : () => showSmrtSheet(
                                context: context,
                                builder: (_) => PaymentAccountSheet(existing: acct),
                              ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 16),

              // Quick Cash In / Cash Out / Contra Bar
              if (ctrl.canCreate) Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: c.credit,
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 14),
                      ),
                      onPressed: () => showSmrtSheet(
                        context: context,
                        builder: (_) => const QuickEntrySheet(
                          initialType: VoucherType.cashIn,
                        ),
                      ),
                      icon: const Icon(LucideIcons.plus, size: 16),
                      label: const Text('Cash In'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: c.debit,
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 14),
                      ),
                      onPressed: () => showSmrtSheet(
                        context: context,
                        builder: (_) => const QuickEntrySheet(
                          initialType: VoucherType.cashOut,
                        ),
                      ),
                      icon: const Icon(LucideIcons.minus, size: 16),
                      label: const Text('Cash Out'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    onPressed: () => showSmrtSheet(
                      context: context,
                      builder: (_) => const QuickEntrySheet(
                        initialType: VoucherType.contra,
                      ),
                    ),
                    icon: const Icon(LucideIcons.arrowLeftRight, size: 16),
                    label: const Text('Contra'),
                  ),
                ],
              ),
              const SizedBox(height: 16),

              // Period Filter + In/Out Summary Bar
              SmrtSurface(
                padding: const EdgeInsets.all(14),
                child: Column(
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              children: [
                                _periodChip('Today', _CashPeriod.today),
                                _periodChip('7 Days', _CashPeriod.week),
                                _periodChip('This Month', _CashPeriod.month),
                                _periodChip('All Time', _CashPeriod.all),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                    const Divider(height: 20),
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('TOTAL IN',
                                  style: Theme.of(context).textTheme.labelSmall),
                              const SizedBox(height: 2),
                              Text(bal(periodIn),
                                  style: SmrtTheme.numeric(
                                      size: 16, color: c.credit)),
                            ],
                          ),
                        ),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('TOTAL OUT',
                                  style: Theme.of(context).textTheme.labelSmall),
                              const SizedBox(height: 2),
                              Text(bal(periodOut),
                                  style: SmrtTheme.numeric(
                                      size: 16, color: c.debit)),
                            ],
                          ),
                        ),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Text('NET FLOW',
                                  style: Theme.of(context).textTheme.labelSmall),
                              const SizedBox(height: 2),
                              Text(
                                bal(netFlow),
                                style: SmrtTheme.numeric(
                                  size: 16,
                                  color: netFlow.paise >= 0 ? c.brand : c.debit,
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
              const SizedBox(height: 16),

              // Cashbook Entries List
              SectionHeader(
                title: 'Cashbook Entries (${entries.length})',
                subtitle: 'Tap any row to inspect, view edit history, or move to Recycle Bin',
              ),
              const SizedBox(height: 10),
              if (entries.isEmpty)
                const EmptyStateView(
                  icon: LucideIcons.wallet,
                  title: 'No cash or bank entries in this period',
                  description:
                      'Record daily counter sales, rent, salaries, party payments, or bank transfers.',
                )
              else
                SmrtSurface(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: ListView.separated(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: entries.length < _shown ? entries.length : _shown,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (context, idx) =>
                        _cashRow(context, entries[idx], moved[entries[idx].id]!, c, fmt),
                  ),
                ),
              if (entries.length > _shown)
                Center(
                  child: TextButton(
                    onPressed: () => setState(() => _shown += 100),
                    child: Text('Show more (${entries.length - _shown} left)'),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _accountCard(
    BuildContext context, {
    required String title,
    required String subtitle,
    required String balance,
    required IconData icon,
    required bool selected,
    required VoidCallback onTap,
    VoidCallback? onLongPress,
  }) {
    final c = context.colors;
    return Material(
      color: selected ? c.brand : c.surface,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          width: 196,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: selected ? c.brand : c.border,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Icon(icon, size: 16, color: selected ? c.brandOn : c.brand),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      title,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: selected ? c.brandOn : c.inkPrimary,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      balance,
                      style: SmrtTheme.numeric(
                        size: 18,
                        color: selected ? c.brandOn : c.inkPrimary,
                      ),
                    ),
                  ),
                  Text(
                    subtitle,
                    style: TextStyle(
                      fontSize: 11,
                      color: selected
                          ? c.brandOn.withValues(alpha: 0.78)
                          : c.inkMuted,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _periodChip(String label, _CashPeriod value) {
    final c = context.colors;
    final sel = _period == value;
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: ChoiceChip(
        label: Text(label),
        selected: sel,
        visualDensity: VisualDensity.compact,
        selectedColor: c.brandSoft,
        labelStyle: TextStyle(
          fontSize: 12,
          fontWeight: sel ? FontWeight.w700 : FontWeight.w500,
          color: sel ? c.brand : c.inkSecondary,
        ),
        onSelected: (_) => setState(() => _period = value),
      ),
    );
  }

  Widget _cashRow(
    BuildContext context,
    LedgerEntry e,
    Money moved,
    SmrtColors c,
    String Function(Money) fmt,
  ) {
    final isIn = moved.isPositive;
    final isContra = moved.isZero;
    final color = isContra ? c.brand : (isIn ? c.credit : c.debit);

    return ListTile(
      onTap: () => openEntry(context, e),
      leading: Container(
        width: 36,
        height: 36,
        decoration: BoxDecoration(
          color: isContra
              ? c.brandSoft
              : (isIn ? c.creditSoft : c.debitSoft),
          borderRadius: BorderRadius.circular(9),
        ),
        child: Icon(
          isContra
              ? LucideIcons.arrowLeftRight
              : (isIn ? LucideIcons.arrowDownLeft : LucideIcons.arrowUpRight),
          size: 16,
          color: color,
        ),
      ),
      title: Text(
        e.partyName?.isNotEmpty == true
            ? e.partyName!
            : (e.narration.isNotEmpty ? e.narration : e.category),
        style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        '${DateHelpers.shortDate.format(e.entryDate)} · ${e.accountName ?? e.paymentMode.label}'
        '${isContra && e.toAccountName != null ? " → ${e.toAccountName}" : ""} · ${e.category}',
        style: Theme.of(context).textTheme.bodySmall?.copyWith(fontSize: 11.5),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: Text(
        '${isContra ? "" : (isIn ? "+" : "-")}${fmt(isContra ? e.amount : moved.abs())}',
        style: SmrtTheme.numeric(size: 14.5, color: color),
      ),
    );
  }
}
