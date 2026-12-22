import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/constants/accounting_constants.dart';
import '../../core/models/money.dart';
import '../../core/models/party.dart';
import '../../core/models/app_part.dart';
import '../../core/models/custom_field.dart';
import '../../core/state/ledger_controller.dart';
import '../../core/utils/date_helpers.dart';
import '../l10n/material.dart';
import '../sheets/khata_tools_sheets.dart';
import '../sheets/party_form_sheet.dart';
import '../sheets/quick_entry_sheet.dart';
import '../sheets/recurring_sheets.dart';
import '../sheets/vault_security_sheets.dart';
import '../theme/app_theme.dart';
import '../sheets/payment_sheet.dart';
import '../widgets/bill_widgets.dart';
import 'bill_editor_screen.dart';
import '../widgets/common_widgets.dart';
import '../widgets/favourite_button.dart';
import '../widgets/khata_views.dart';
import '../widgets/sheet_parts.dart';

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
    final showOpening = ctrl.canViewBalances && !party.openingBalance.isZero;

    final bal = ctrl.formatBalance;

    final body = Column(
      children: [
        // Top Header (for embedded mode or mobile appbar actions)
        _buildPartyHeroHeader(context, ctrl, summary, bal),
        const Divider(height: 1),

        Expanded(
          child: rows.isEmpty && !showOpening
              ? EmptyStateView(
                  icon: LucideIcons.bookOpenText,
                  title: 'No entries with ${party.name} yet',
                  description: 'Tap "You gave" or "You got" below, or make a bill.',
                )
              : KhataView(
                  rows: rows,
                  opening: showOpening ? party.openingBalance : null,
                  openingDate: party.openingBalanceDate,
                ),
        ),

        // Sticky Khatabook Action Bar (YOU GAVE / YOU GOT / + BILL)
        if (ctrl.canCreate && !party.isArchived) Container(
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
                  label: const FittedBox(child: Text('You gave')),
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
                  label: const FittedBox(child: Text('You got')),
                ),
              ),
              if (ctrl.shows(AppPart.bills)) ...[
              const SizedBox(width: 8),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 13,
                  ),
                ),
                onPressed: () => openBillEditor(
                  context,
                  type: party.partyType == PartyType.supplier
                      ? VoucherType.purchaseBill
                      : VoucherType.saleInvoice,
                  partyId: partyId,
                ),
                icon: const Icon(LucideIcons.filePlus, size: 16),
                label: const Text('Bill'),
              ),
              ],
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
        title: PlainText(party.name, overflow: TextOverflow.ellipsis),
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
    final canCharge = ctrl.canCreate && ctrl.canViewBalances && summary.isReceivable;
    return [
      FavouriteButton('party:$partyId'),
      if (ctrl.canExport && ctrl.canViewBalances) IconButton(
        tooltip: 'Statement PDF',
        onPressed: () =>
            runWithFeedback(context, () => ctrl.exportPartyStatementPdf(partyId)),
        icon: const Icon(LucideIcons.fileDown, size: 19),
      ),
      if (ctrl.canViewBalances) IconButton(
        tooltip: 'Send a reminder',
        onPressed: () => showSmrtSheet(
          context: context,
          builder: (_) => PaymentReminderSheet(partySummary: summary),
        ),
        icon: const Icon(LucideIcons.send, size: 18),
      ),
      if (ctrl.canEdit || ctrl.canCreate || canHardDelete) PopupMenuButton<String>(
        icon: const Icon(LucideIcons.ellipsisVertical, size: 18),
        onSelected: (action) async {
          Future<void> sheet(Widget child) =>
              showSmrtSheet<void>(context: context, builder: (_) => child);
          if (action == 'edit') {
            await sheet(PartyFormSheet(existing: summary.party));
          } else if (action == 'payment') {
            await sheet(PaymentSheet(
              partyId: partyId,
              received: summary.party.partyType != PartyType.supplier,
            ));
          } else if (action == 'document') {
            await chooseAndMakeDocument(context, partyId: partyId);
          } else if (action == 'followup') {
            await sheet(PartyFollowupSheet(summary: summary));
          } else if (action == 'interest') {
            await sheet(OverdueInterestSheet(summary: summary));
          } else if (action == 'writeoff') {
            await sheet(WriteOffSheet(summary: summary));
          } else if (action == 'recurring') {
            await sheet(RecurringRuleSheet(partyId: partyId));
          } else if (action == 'merge') {
            await sheet(MergePartiesSheet(keep: summary));
          } else if (action == 'unarchive') {
            await runWithFeedback(
              context,
              () => ctrl.archiveParty(partyId, archived: false),
              success: '${summary.party.name} is back in your list.',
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
                prefillNarration: 'Account settled',
                lockParty: true,
              ),
            );
          } else if (action == 'archive') {
            final ok = await confirmAction(
              context,
              title: 'Archive ${summary.party.name}?',
              message: 'They leave your list, but every entry and bill stays in your books. You '
                  'can bring them back from the Archived filter.',
              action: 'Archive',
            );
            if (ok && context.mounted) {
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
            final ok = await confirmAction(
              context,
              title: 'Delete ${summary.party.name}?',
              message: 'They have no entries and no balance, so nothing in your books changes.',
              action: 'Delete',
              danger: true,
            );
            if (ok && context.mounted) {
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
          if (ctrl.canEdit) const PopupMenuItem(value: 'edit', child: Text('Edit details')),
          if (canSettle)
            const PopupMenuItem(value: 'settle', child: Text('Settle the full balance')),
          if (ctrl.canCreate && !summary.party.isArchived) ...[
            const PopupMenuItem(value: 'payment', child: Text('Payment for certain bills')),
            if (ctrl.shows(AppPart.bills)) const PopupMenuItem(value: 'document', child: Text('Quotation, order or note')),
          ],
          if (ctrl.canCreate)
            const PopupMenuItem(value: 'followup', child: Text('Follow-ups and promises')),
          if (ctrl.canCreate)
            const PopupMenuItem(value: 'recurring', child: Text('Add a recurring entry')),
          if (canCharge)
            const PopupMenuItem(value: 'interest', child: Text('Interest on late payment')),
          if (canCharge && ctrl.canEdit)
            const PopupMenuItem(value: 'writeoff', child: Text('Write off as bad debt')),
          if (ctrl.canEdit && ctrl.parties.length > 1 && !summary.party.isArchived)
            const PopupMenuItem(value: 'merge', child: Text('Merge a duplicate')),
          if (ctrl.canEdit)
            summary.party.isArchived
                ? const PopupMenuItem(value: 'unarchive', child: Text('Bring back from archive'))
                : const PopupMenuItem(value: 'archive', child: Text('Archive')),
          if (canHardDelete)
            PopupMenuItem(
              value: 'delete',
              child: Text('Delete', style: TextStyle(color: c.debit)),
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
                PartyAvatar(
                  initials: p.initials,
                  seed: p.id,
                  size: 42,
                  photoBase64: p.photoBase64,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      PlainText(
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

          if (ctrl.customTexts(RecordKind.party, partyId) case final own when own.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text([for (final (f, v) in own) '${f.name}: $v'].join(' · '), style: Theme.of(context).textTheme.bodySmall),
            ),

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
                            ? 'YOU WILL GET'
                            : s.isPayable
                                ? 'YOU WILL GIVE'
                                : 'SETTLED',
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
                      'Gave ${fmt(s.totalDebit)}',
                      style: SmrtTheme.numeric(
                        size: 12,
                        weight: FontWeight.w600,
                        color: c.debit,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Got ${fmt(s.totalCredit)}',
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

          _signals(context, ctrl, s),

          // Credit Limit Bar if set
          if (showBalances && p.creditLimit.isPositive && s.netBalance.isPositive) ...[
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Credit limit used',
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

  /// How they usually pay, what is late, and the last thing they said.
  Widget _signals(BuildContext context, LedgerController ctrl, PartySummary s) {
    final c = context.colors;
    final score = ctrl.getPartyPaymentScore(partyId);
    final last = ctrl.getPartyFollowups(partyId).firstOrNull;
    final plan = last == null ? '' : FollowupTile.describe(last, ctrl.formatBalance);
    final late = s.hasOverdue ? DateHelpers.daysOverdue(s.oldestUnpaidDueDate) : 0;
    final tags = [
      if (ctrl.canViewBalances && s.hasOverdue)
        StatusTag(
          icon: LucideIcons.clock,
          label: '${ctrl.formatBalance(s.overdueAmount)} late, $late ${late == 1 ? 'day' : 'days'}',
          fg: c.debit,
          bg: c.debitSoft,
        ),
      if (score != null && score.evaluatedBills > 0)
        StatusTag(
          icon: LucideIcons.gauge,
          label: '${score.onTimePercent}% on time'
              '${score.avgDelayDays > 0 ? ', usually ${score.avgDelayDays} days late' : ''}',
          fg: score.onTimePercent >= 65 ? c.credit : c.warning,
          bg: score.onTimePercent >= 65 ? c.creditSoft : c.warningSoft,
        ),
      if (last != null)
        InkWell(
          onTap: () => showSmrtSheet<void>(
            context: context,
            builder: (_) => PartyFollowupSheet(summary: s),
          ),
          child: StatusTag(
            icon: LucideIcons.notebookPen,
            label: plan.isNotEmpty ? plan : 'Last note ${DateHelpers.relativeLabel(last.createdAt)}',
            fg: c.brass,
            bg: c.brassSoft,
          ),
        ),
    ];
    if (tags.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Wrap(spacing: 6, runSpacing: 6, children: tags),
    );
  }
}
