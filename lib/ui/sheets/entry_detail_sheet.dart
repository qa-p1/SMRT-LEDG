import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/constants/accounting_constants.dart';
import '../../core/models/ledger_entry.dart';
import '../../core/state/ledger_controller.dart';
import '../../core/utils/date_helpers.dart';
import '../l10n/material.dart';
import '../screens/bill_detail_screen.dart';
import '../theme/app_theme.dart';
import '../widgets/attachments.dart';
import '../widgets/common_widgets.dart';
import '../screens/journal_screen.dart';
import '../widgets/page_frame.dart';
import 'marks_sheet.dart';
import 'quick_entry_sheet.dart';

/// Opens what an entry stands for: the bill itself, or the details of the entry.
Future<void> openEntry(BuildContext context, LedgerEntry e) {
  final bill = e.voucherType.isInvoice && e.invoiceId != null
      ? LedgerScope.of(context).getInvoiceById(e.invoiceId!)
      : null;
  return bill != null
      ? openBill(context, bill.id)
      : showSmrtSheet<void>(context: context, builder: (_) => EntryDetailSheet(entry: e));
}

/// Displays voucher details, version edit history ("Edited Nx · view history"),
/// double-entry journal lines, invoice breakdown, PDF export, edit, cancel, and soft-delete to Recycle Bin.
class EntryDetailSheet extends StatefulWidget {
  final LedgerEntry entry;
  const EntryDetailSheet({super.key, required this.entry});

  @override
  State<EntryDetailSheet> createState() => _EntryDetailSheetState();
}

class _EntryDetailSheetState extends State<EntryDetailSheet> {
  bool _showHistory = false;
  bool _showJournalLines = false;

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final c = context.colors;
    final entry = widget.entry;
    final invoice = entry.invoiceId != null
        ? ctrl.getInvoiceById(entry.invoiceId!)
        : null;
    final versions = ctrl.getEntityVersions('voucher', entry.id);
    final journalLines = ctrl.getJournalLinesForVoucher(entry.id);

    final fmt = ctrl.formatMoney;

    final accent = entry.isDebit ? c.debit : c.credit;
    final isPayment = entry.partyId != null &&
        entry.paymentMode != PaymentMode.credit &&
        (entry.voucherType == VoucherType.youGot || entry.voucherType == VoucherType.youGave);

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(22, 18, 22, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(entry.voucherType.label,
                        style: Theme.of(context).textTheme.headlineSmall),
                    Row(
                      children: [
                        Text(
                          entry.voucherNo,
                          style: SmrtTheme.mono(size: 12, color: c.inkMuted),
                        ),
                        if (entry.hasEditHistory) ...[
                          const SizedBox(width: 8),
                          InkWell(
                            onTap: () =>
                                setState(() => _showHistory = !_showHistory),
                            child: StatusTag(
                              label:
                                  'Edited ${entry.version - 1}× · ${_showHistory ? "hide" : "view history"}',
                              fg: c.brass,
                              bg: c.brassSoft,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
              IconButton(
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(LucideIcons.x, size: 18),
              ),
            ],
          ),
          const SizedBox(height: 14),

          SmrtSurface(
            color: entry.isDebit ? c.debitSoft : c.creditSoft,
            padding: const EdgeInsets.all(16),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      entry.isCancelled
                          ? 'CANCELLED (NUMBER RETAINED)'
                          : (entry.isDebit ? 'DEBIT (DR)' : 'CREDIT (CR)'),
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: accent,
                      ),
                    ),
                    const SizedBox(height: 4),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        fmt(entry.amount),
                        style: SmrtTheme.numeric(size: 26, color: accent),
                      ),
                    ),
                  ],
                )),
                StatusTag(
                  label: entry.paymentMode.label,
                  fg: c.inkPrimary,
                  bg: c.surface,
                ),
              ],
            ),
          ),

          // Immutable Edit Version History Drawer (§3.2)
          if (_showHistory && versions.isNotEmpty) ...[
            const SizedBox(height: 12),
            SmrtSurface(
              color: c.surfaceElevated,
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('VERSION HISTORY (${versions.length})',
                      style: Theme.of(context).textTheme.labelSmall),
                  const SizedBox(height: 6),
                  ...versions.map(
                    (v) => Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        children: [
                          StatusTag(
                            label: 'v${v.version}',
                            fg: c.brand,
                            bg: c.brandSoft,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '${v.changedByName} · ${v.reason}',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ),
                          Text(
                            DateHelpers.shortDate.format(v.changedAt),
                            style: SmrtTheme.mono(size: 10.5, color: c.inkMuted),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],

          const SizedBox(height: 14),
          _infoRow(context, 'Date', DateHelpers.dateTime.format(entry.entryDate)),
          if (entry.fyLabel.isNotEmpty)
            _infoRow(context, 'Financial Year', 'FY ${entry.fyLabel}'),
          if (entry.dueDate != null)
            _infoRow(context, 'Due Date', DateHelpers.shortDate.format(entry.dueDate!)),
          if (entry.partyName != null && entry.partyName!.isNotEmpty)
            _infoRow(context, 'Party', entry.partyName!),
          if (entry.accountName != null && entry.accountName!.isNotEmpty)
            _infoRow(context, 'Account', entry.accountName!),
          if (entry.toAccountName != null && entry.toAccountName!.isNotEmpty)
            _infoRow(context, 'To Account', entry.toAccountName!),
          if (entry.quantity != null && entry.unitRate != null)
            _infoRow(
              context,
              'Quantity',
              '${entry.quantity!.format()} ${entry.unit} × ${fmt(entry.unitRate!)}',
            ),
          for (final p in ctrl.getSplitPaymentParts(entry.id))
            _infoRow(context, p.mode.label, fmt(p.amount)),
          _infoRow(context, 'Category', entry.category),
          if (entry.referenceNo.isNotEmpty)
            _infoRow(context, 'Reference / UTR', entry.referenceNo),
          if (ctrl.costCentres.where((x) => x.id == entry.costCentreId).firstOrNull case final centre?)
            _infoRow(context, 'Cost centre', centre.name),
          if (entry.tags.isNotEmpty) _infoRow(context, 'Tags', entry.tags),

          if (entry.gstApplied) ...[
            const Divider(height: 20),
            Text('GST BREAKDOWN', style: Theme.of(context).textTheme.labelSmall),
            const SizedBox(height: 6),
            _infoRow(context, 'Taxable Value', fmt(entry.taxableAmount)),
            if (entry.cgstAmount.isPositive)
              _infoRow(context, 'CGST', fmt(entry.cgstAmount)),
            if (entry.sgstAmount.isPositive)
              _infoRow(context, 'SGST / UTGST', fmt(entry.sgstAmount)),
            if (entry.igstAmount.isPositive)
              _infoRow(context, 'IGST', fmt(entry.igstAmount)),
          ],

          if (entry.narration.isNotEmpty) ...[
            const Divider(height: 20),
            Text('PARTICULARS / NOTES',
                style: Theme.of(context).textTheme.labelSmall),
            const SizedBox(height: 4),
            PlainText(entry.narration),
          ],

          if (invoice != null && invoice.items.isNotEmpty) ...[
            const Divider(height: 24),
            Text(
              'INVOICE LINE ITEMS (${invoice.items.length})',
              style: Theme.of(context).textTheme.labelSmall,
            ),
            const SizedBox(height: 8),
            ...invoice.items.map(
              (it) => Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          PlainText(it.itemName,
                              style: const TextStyle(fontWeight: FontWeight.w600)),
                          Text(
                            '${it.quantity.format()} ${it.unit} × ${fmt(it.unitPrice)}'
                            '${invoice.gstApplied ? " · GST ${it.gstRate.format()}" : ""}',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    Text(fmt(it.lineTotal), style: SmrtTheme.numeric(size: 14)),
                  ],
                ),
              ),
            ),
          ],

          EntryAttachments(entryId: entry.id, canAdd: !entry.isCancelled),

          // Double-entry Journal Lines Inspection (§3.7)
          if (journalLines.isNotEmpty) ...[
            const SizedBox(height: 10),
            InkWell(
              onTap: () => setState(() => _showJournalLines = !_showJournalLines),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  children: [
                    Icon(LucideIcons.scale, size: 14, color: c.brand),
                    const SizedBox(width: 6),
                    Text(
                      _showJournalLines
                          ? 'Hide Double-Entry Journal Lines'
                          : 'View Double-Entry Journal Lines (${journalLines.length})',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: c.brand,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (_showJournalLines)
              SmrtSurface(
                color: c.surfaceElevated,
                padding: const EdgeInsets.all(10),
                child: Column(
                  children: journalLines.map((jl) {
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 3),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              '${jl.accountCode ?? ""} ${jl.accountName ?? jl.accountId}',
                              style: const TextStyle(fontSize: 12),
                            ),
                          ),
                          Text(
                            jl.debit.isPositive
                                ? 'Dr ${fmt(jl.debit)}'
                                : 'Cr ${fmt(jl.credit)}',
                            style: SmrtTheme.numeric(
                              size: 12,
                              color: jl.debit.isPositive ? c.debit : c.credit,
                            ),
                          ),
                        ],
                      ),
                    );
                  }).toList(),
                ),
              ),
          ],

          const SizedBox(height: 18),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (invoice != null)
                FilledButton.icon(
                  onPressed: () {
                    final navigator = Navigator.of(context);
                    navigator.pop();
                    openBill(navigator.context, invoice.id);
                  },
                  icon: const Icon(LucideIcons.receiptText, size: 16),
                  label: Text('Open ${invoice.invoiceNo}'),
                ),
              if (isPayment && ctrl.canExport) ...[
                OutlinedButton.icon(
                  onPressed: () => runWithFeedback(context, () => ctrl.exportReceiptPdf(entry.id)),
                  icon: const Icon(LucideIcons.share2, size: 15),
                  label: const Text('Send receipt'),
                ),
                OutlinedButton.icon(
                  onPressed: () => runWithFeedback(context, () => ctrl.printReceipt(entry.id)),
                  icon: const Icon(LucideIcons.printer, size: 15),
                  label: const Text('Print'),
                ),
              ],
              if (!entry.voucherType.isInvoice &&
                  !const {VoucherType.discount, VoucherType.tds, VoucherType.chequeReturn, VoucherType.opening}
                      .contains(entry.voucherType) &&
                  !entry.isCancelled &&
                  entry.madeFor == null &&
                  ctrl.canEdit)
                OutlinedButton.icon(
                  onPressed: () async {
                    if (entry.hasOwnLines) {
                      final done = await openPage<bool>(context, JournalEditorScreen(existing: entry));
                      if (done == true && context.mounted) Navigator.of(context).pop();
                      return;
                    }
                    Navigator.of(context).pop();
                    await showSmrtSheet(
                      context: context,
                      builder: (_) => QuickEntrySheet(existing: entry),
                    );
                  },
                  icon: const Icon(LucideIcons.pencil, size: 15),
                  label: const Text('Edit'),
                ),
              if (!entry.isCancelled && ctrl.canEdit)
                OutlinedButton.icon(
                  onPressed: () async {
                    final done = await showSmrtSheet<bool>(context: context, builder: (_) => MarksSheet(entry));
                    if (done == true && context.mounted) Navigator.of(context).pop();
                  },
                  icon: const Icon(LucideIcons.tag, size: 15),
                  label: const Text('Tags'),
                ),
              if (ctrl.canDelete) OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: c.debit,
                  side: BorderSide(color: c.debit.withValues(alpha: 0.45)),
                ),
                onPressed: () async {
                  final ok = await showDialog<bool>(
                    context: context,
                    builder: (dCtx) => AlertDialog(
                      title: const Text('Move to Recycle Bin?'),
                      content: Text(
                        '${entry.voucherNo} (${fmt(entry.amount)}) will be excluded from all balances and moved to the Recycle Bin. You can bring it back any time under Settings.',
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(dCtx, false),
                          child: const Text('Cancel'),
                        ),
                        FilledButton(
                          style: FilledButton.styleFrom(backgroundColor: c.debit),
                          onPressed: () => Navigator.pop(dCtx, true),
                          child: const Text('Move to Bin'),
                        ),
                      ],
                    ),
                  );
                  if (ok == true && context.mounted) {
                    try {
                      await ctrl.deleteLedgerEntry(entry.id);
                      if (context.mounted) {
                        Navigator.of(context).pop(true);
                        showSmrtSnack(
                          context,
                          '${entry.voucherNo} moved to Recycle Bin.',
                          undo: () => ctrl.restoreLedgerEntry(entry.id),
                        );
                      }
                    } catch (e) {
                      if (context.mounted) {
                        showSmrtSnack(context, '$e', isError: true);
                      }
                    }
                  }
                },
                icon: const Icon(LucideIcons.trash2, size: 15),
                label: const Text('Recycle Bin'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _infoRow(BuildContext context, String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 120,
            child: Text(label, style: Theme.of(context).textTheme.bodySmall),
          ),
          Expanded(
            child: Text(
              value,
              style: Theme.of(context)
                  .textTheme
                  .bodyMedium
                  ?.copyWith(fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}
