import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/constants/accounting_constants.dart';
import '../../core/models/ledger_entry.dart';
import '../../core/models/money.dart';
import '../../core/models/party.dart';
import '../../core/state/ledger_controller.dart';
import '../../core/utils/date_helpers.dart';
import '../sheets/entry_detail_sheet.dart';
import '../sheets/invoice_builder_sheet.dart';
import '../sheets/party_form_sheet.dart';
import '../sheets/quick_entry_sheet.dart';
import '../sheets/vault_security_sheets.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';

/// Party Khata Detail Statement (Running Balance Ledger + Sticky YOU GAVE / YOU GOT bar).
/// Renders cleanly both as a full-screen route on Mobile and as a Master-Detail pane on Desktop.
class PartyDetailScreen extends StatelessWidget {
  final String partyId;
  final bool embedded;
  final VoidCallback? onDeleted;

  const PartyDetailScreen({
    super.key,
    required this.partyId,
    this.embedded = false,
    this.onDeleted,
  });

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final summary = ctrl.getPartySummary(partyId);
    final c = context.colors;

    if (summary == null) {
      return const EmptyStateView(
        icon: LucideIcons.userX,
        title: 'Party not selected',
        description:
            'Select a party from the list to inspect their full khata statement.',
      );
    }

    final party = summary.party;
    final rows = ctrl.getPartyLedgerRows(partyId);
    final profile = ctrl.profile;
    final showOpening = ctrl.canViewBalances && !party.openingBalance.isZero;

    final fmt = ctrl.formatMoney;
    final bal = ctrl.formatBalance;

    final body = Column(
      children: [
        // Top Header (for embedded mode or mobile appbar actions)
        _buildPartyHeroHeader(context, ctrl, summary, bal),
        const Divider(height: 1),

        // Running Ledger Entries List
        Expanded(
          child: rows.isEmpty && !showOpening
              ? EmptyStateView(
                  icon: LucideIcons.bookOpenText,
                  title: 'No transactions with ${party.name} yet',
                  description:
                      'Tap "You Gave" or "You Got" below, or raise a Sale/Purchase bill to start this khata.',
                )
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
                  itemCount:
                      rows.length + (showOpening ? 1 : 0),
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, idx) {
                    if (idx == rows.length) {
                      return _openingBalanceTile(context, party, bal);
                    }
                    return _runningLedgerCard(context, rows[idx], c, fmt, ctrl.canViewBalances);
                  },
                ),
        ),

        // Sticky Khatabook Action Bar (YOU GAVE / YOU GOT / + BILL)
        if (ctrl.canCreate) Container(
          padding: EdgeInsets.fromLTRB(
            14,
            10,
            14,
            embedded ? 12 : MediaQuery.paddingOf(context).bottom + 10,
          ),
          decoration: BoxDecoration(
            color: c.surface,
            border: Border(top: BorderSide(color: c.border)),
          ),
          child: Row(
            children: [
              Expanded(
                flex: 3,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: c.debit,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 13),
                  ),
                  onPressed: () => showSmrtSheet(
                    context: context,
                    builder: (_) => QuickEntrySheet(
                      initialType: VoucherType.youGave,
                      preselectedPartyId: partyId,
                      lockParty: true,
                    ),
                  ),
                  icon: const Icon(LucideIcons.arrowUpRight, size: 16),
                  label: Text('YOU GAVE ${profile.currencySymbol}'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 3,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: c.credit,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 13),
                  ),
                  onPressed: () => showSmrtSheet(
                    context: context,
                    builder: (_) => QuickEntrySheet(
                      initialType: VoucherType.youGot,
                      preselectedPartyId: partyId,
                      lockParty: true,
                    ),
                  ),
                  icon: const Icon(LucideIcons.arrowDownLeft, size: 16),
                  label: Text('YOU GOT ${profile.currencySymbol}'),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 13,
                  ),
                ),
                onPressed: () => showSmrtSheet(
                  context: context,
                  maxDialogWidth: 680,
                  builder: (_) => InvoiceBuilderSheet(
                    initialType: party.partyType == PartyType.supplier
                        ? VoucherType.purchaseBill
                        : VoucherType.saleInvoice,
                    preselectedPartyId: partyId,
                  ),
                ),
                icon: const Icon(LucideIcons.filePlus, size: 16),
                label: const Text('Bill'),
              ),
            ],
          ),
        ),
      ],
    );

    if (embedded) {
      return Container(color: c.canvas, child: body);
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(party.name, overflow: TextOverflow.ellipsis),
        actions: _headerMenuActions(context, ctrl, summary),
      ),
      body: body,
    );
  }

  List<Widget> _headerMenuActions(
    BuildContext context,
    LedgerController ctrl,
    PartySummary summary,
  ) {
    final c = context.colors;
    final canHardDelete = ctrl.canDelete && summary.entryCount == 0 &&
        summary.isSettled &&
        summary.party.openingBalance.isZero;

    final canSettle = ctrl.canCreate && ctrl.canViewBalances && !summary.isSettled;
    return [
      if (ctrl.canExport && ctrl.canViewBalances) IconButton(
        tooltip: 'Export Party Statement PDF',
        onPressed: () async {
          try {
            final msg = await ctrl.exportPartyStatementPdf(partyId);
            if (context.mounted) showSmrtSnack(context, msg);
          } catch (e) {
            if (context.mounted) {
              showSmrtSnack(context, 'PDF export error: $e', isError: true);
            }
          }
        },
        icon: const Icon(LucideIcons.fileDown, size: 19),
      ),
      if (ctrl.canViewBalances) IconButton(
        tooltip: 'Payment Reminder',
        onPressed: () => showSmrtSheet(
          context: context,
          builder: (_) => PaymentReminderSheet(partySummary: summary),
        ),
        icon: const Icon(LucideIcons.send, size: 18),
      ),
      if (ctrl.canEdit || canSettle || canHardDelete) PopupMenuButton<String>(
        icon: const Icon(LucideIcons.ellipsisVertical, size: 18),
        onSelected: (action) async {
          if (action == 'edit') {
            await showSmrtSheet(
              context: context,
              builder: (_) => PartyFormSheet(existing: summary.party),
            );
          } else if (action == 'settle' && !summary.isSettled) {
            await showSmrtSheet(
              context: context,
              builder: (_) => QuickEntrySheet(
                initialType: summary.isReceivable
                    ? VoucherType.youGot
                    : VoucherType.youGave,
                preselectedPartyId: partyId,
                prefillAmount: summary.netBalance.abs(),
                prefillNarration: 'Full & final balance settlement',
                lockParty: true,
              ),
            );
          } else if (action == 'archive') {
            final ok = await showDialog<bool>(
              context: context,
              builder: (dCtx) => AlertDialog(
                title: Text('Archive ${summary.party.name}?'),
                content: const Text(
                  'Archived parties are hidden from active lists while preserving all ledger history, invoices, and financial reports intact.',
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(dCtx, false),
                    child: const Text('Cancel'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.pop(dCtx, true),
                    child: const Text('Archive Party'),
                  ),
                ],
              ),
            );
            if (ok == true && context.mounted) {
              final done = await runWithFeedback(
                context,
                () => ctrl.archiveParty(partyId, archived: true),
                success: '${summary.party.name} archived.',
              );
              if (!done) return;
              if (embedded) {
                onDeleted?.call();
              } else if (context.mounted) {
                Navigator.of(context).pop();
              }
            }
          } else if (action == 'delete') {
            final ok = await showDialog<bool>(
              context: context,
              builder: (dCtx) => AlertDialog(
                title: Text('Delete ${summary.party.name}?'),
                content: const Text(
                  'This unused party has zero entries and zero balance. Deleting removes them permanently.',
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(dCtx, false),
                    child: const Text('Cancel'),
                  ),
                  FilledButton(
                    style: FilledButton.styleFrom(backgroundColor: c.debit),
                    onPressed: () => Navigator.pop(dCtx, true),
                    child: const Text('Delete'),
                  ),
                ],
              ),
            );
            if (ok == true && context.mounted) {
              try {
                await ctrl.deleteParty(partyId);
                if (embedded) {
                  onDeleted?.call();
                } else if (context.mounted) {
                  Navigator.of(context).pop();
                }
              } catch (e) {
                if (context.mounted) showSmrtSnack(context, '$e', isError: true);
              }
            }
          }
        },
        itemBuilder: (_) => [
          if (ctrl.canEdit)
            const PopupMenuItem(value: 'edit', child: Text('Edit Party Details')),
          if (canSettle)
            const PopupMenuItem(
              value: 'settle',
              child: Text('Settle Full Balance'),
            ),
          if (ctrl.canEdit) const PopupMenuItem(
            value: 'archive',
            child: Text('Archive Party (Preserve History)'),
          ),
          if (canHardDelete)
            PopupMenuItem(
              value: 'delete',
              child: Text('Delete Unused Party', style: TextStyle(color: c.debit)),
            ),
        ],
      ),
    ];
  }

  Widget _buildPartyHeroHeader(
    BuildContext context,
    LedgerController ctrl,
    PartySummary s,
    String Function(Money) fmt,
  ) {
    final c = context.colors;
    final p = s.party;
    final showBalances = ctrl.canViewBalances;
    final netColor = !showBalances
        ? c.inkSecondary
        : s.isReceivable
        ? c.credit
        : (s.isPayable ? c.debit : c.inkSecondary);
    final netBg = !showBalances
        ? c.surfaceSubtle
        : s.isReceivable
        ? c.creditSoft
        : (s.isPayable ? c.debitSoft : c.surfaceSubtle);

    final utilPercent = (p.creditLimit.isPositive && s.netBalance.isPositive)
        ? ((s.netBalance.paise * 100) ~/ p.creditLimit.paise).clamp(0, 999)
        : 0;
    final utilFraction = (p.creditLimit.isPositive && s.netBalance.isPositive)
        ? (s.netBalance.paise / p.creditLimit.paise).clamp(0.0, 1.0)
        : 0.0;

    return Container(
      color: c.surface,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (embedded) ...[
            Row(
              children: [
                PartyAvatar(initials: p.initials, seed: p.id, size: 42),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        p.name,
                        style: Theme.of(context).textTheme.headlineSmall,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        [
                          p.partyType.label,
                          if (p.phone.isNotEmpty) p.phone,
                          if (p.city.isNotEmpty) p.city,
                          if (ctrl.gstEnabled && p.gstin.isNotEmpty)
                            'GSTIN: ${p.gstin}',
                        ].join(' · '),
                        style: Theme.of(context).textTheme.bodySmall,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                ..._headerMenuActions(context, ctrl, s),
              ],
            ),
            const SizedBox(height: 12),
          ] else if (p.phone.isNotEmpty ||
              (ctrl.gstEnabled && p.gstin.isNotEmpty) ||
              p.city.isNotEmpty) ...[
            Wrap(
              spacing: 10,
              runSpacing: 4,
              children: [
                StatusTag(
                  label: p.partyType.label,
                  fg: c.brand,
                  bg: c.brandSoft,
                ),
                if (p.phone.isNotEmpty)
                  Text(p.phone, style: Theme.of(context).textTheme.bodySmall),
                if (p.city.isNotEmpty)
                  Text(p.city, style: Theme.of(context).textTheme.bodySmall),
                if (ctrl.gstEnabled && p.gstin.isNotEmpty)
                  Text(
                    'GSTIN: ${p.gstin}',
                    style: SmrtTheme.mono(size: 11, color: c.inkSecondary),
                  ),
              ],
            ),
            const SizedBox(height: 10),
          ],

          // Running Balance Banner
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: netBg,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: netColor.withValues(alpha: 0.25)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        !showBalances
                            ? 'BALANCE HIDDEN FOR THIS PROFILE'
                            : s.isReceivable
                            ? 'YOU WILL GET (DR)'
                            : s.isPayable
                                ? 'YOU WILL GIVE (CR)'
                                : 'ACCOUNT SETTLED',
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          color: netColor,
                          letterSpacing: 0.4,
                        ),
                      ),
                      const SizedBox(height: 2),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          fmt(s.netBalance.abs()),
                          style: SmrtTheme.numeric(size: 24, color: netColor),
                        ),
                      ),
                    ],
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      'Gave (Dr): ${fmt(s.totalDebit)}',
                      style: SmrtTheme.numeric(
                        size: 12,
                        weight: FontWeight.w600,
                        color: c.debit,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Got (Cr): ${fmt(s.totalCredit)}',
                      style: SmrtTheme.numeric(
                        size: 12,
                        weight: FontWeight.w600,
                        color: c.credit,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),

          // Credit Limit Bar if set
          if (showBalances && p.creditLimit.isPositive && s.netBalance.isPositive) ...[
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Credit Limit Utilization',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                Text(
                  '$utilPercent% of ${fmt(p.creditLimit)}',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: s.isOverCreditLimit ? c.debit : c.inkSecondary,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: utilFraction,
                minHeight: 5,
                backgroundColor: c.surfaceSubtle,
                color: s.isOverCreditLimit ? c.debit : c.brand,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _runningLedgerCard(
    BuildContext context,
    RunningLedgerRow row,
    SmrtColors c,
    String Function(Money) fmt,
    bool showBalances,
  ) {
    final e = row.entry;
    final isDr = e.isDebit;
    final balColor = row.runningBalance.isPositive
        ? c.credit
        : (row.runningBalance.isNegative ? c.debit : c.inkMuted);

    return SmrtSurface(
      onTap: () => showSmrtSheet(
        context: context,
        builder: (_) => EntryDetailSheet(entry: e),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        children: [
          Expanded(
            flex: 5,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      DateHelpers.shortDate.format(e.entryDate),
                      style: Theme.of(context)
                          .textTheme
                          .bodySmall
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    StatusTag(
                      label: e.voucherType.label,
                      fg: isDr ? c.debit : c.credit,
                      bg: isDr ? c.debitSoft : c.creditSoft,
                    ),
                    if (e.gstApplied)
                      StatusTag(
                        label: 'GST',
                        fg: c.brand,
                        bg: c.brandSoft,
                      ),
                    if (e.version > 1)
                      StatusTag(
                        label: 'Edited ${e.version - 1}×',
                        fg: c.warning,
                        bg: c.warningSoft,
                      ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  e.narration.isNotEmpty
                      ? e.narration
                      : '${e.voucherNo} · ${e.paymentMode.label}',
                  style: Theme.of(context).textTheme.bodyMedium,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                Text(
                  '${e.voucherNo} · ${e.paymentMode.label}${e.referenceNo.isNotEmpty ? " · Ref: ${e.referenceNo}" : ""}',
                  style: SmrtTheme.mono(size: 10.5, color: c.inkMuted),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                isDr ? 'Dr ${fmt(e.debitAmount)}' : 'Cr ${fmt(e.creditAmount)}',
                style: SmrtTheme.numeric(
                  size: 15,
                  color: isDr ? c.debit : c.credit,
                ),
              ),
              const SizedBox(height: 3),
              if (showBalances) Text(
                'Bal ${fmt(row.runningBalance.abs())} ${row.runningBalance.paise >= 0 ? "Dr" : "Cr"}',
                style: SmrtTheme.numeric(
                  size: 11.5,
                  weight: FontWeight.w600,
                  color: balColor,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _openingBalanceTile(
    BuildContext context,
    Party party,
    String Function(Money) fmt,
  ) {
    final c = context.colors;
    return SmrtSurface(
      color: c.surfaceSubtle.withValues(alpha: 0.6),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Opening Balance b/f',
                    style: Theme.of(context).textTheme.titleSmall),
                Text(
                  'Brought forward into this khata',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Text(
            '${fmt(party.openingBalance.abs())} ${party.openingBalance.paise >= 0 ? "Dr" : "Cr"}',
            style: SmrtTheme.numeric(
              size: 14,
              color: party.openingBalance.paise >= 0 ? c.credit : c.debit,
            ),
          ),
        ],
      ),
    );
  }
}
