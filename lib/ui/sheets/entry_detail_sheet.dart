import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/models/ledger_entry.dart';
import '../../core/state/ledger_controller.dart';
import '../../core/utils/date_helpers.dart';
import '../../core/utils/indian_currency.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';

/// Displays full voucher details, linked itemized Invoice breakdown, PDF export, and delete action.
class EntryDetailSheet extends StatelessWidget {
  final LedgerEntry entry;
  const EntryDetailSheet({super.key, required this.entry});

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final c = context.colors;
    final invoice = entry.invoiceId != null
        ? ctrl.getInvoiceById(entry.invoiceId!)
        : null;

    String fmt(double v) => IndianCurrency.format(
          v,
          symbol: ctrl.profile.currencySymbol,
          indianGrouping: ctrl.profile.indianNumbering,
        );

    final accent = entry.isDebit ? c.debit : c.credit;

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
                    Text(
                      entry.voucherNo,
                      style: SmrtTheme.mono(size: 12, color: c.inkMuted),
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
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      entry.isDebit ? 'DEBIT (DR)' : 'CREDIT (CR)',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: accent,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      fmt(entry.amount),
                      style: SmrtTheme.numeric(size: 26, color: accent),
                    ),
                  ],
                ),
                StatusTag(
                  label: entry.paymentMode.label,
                  fg: c.inkPrimary,
                  bg: c.surface,
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          _infoRow(context, 'Date', DateHelpers.dateTime.format(entry.entryDate)),
          if (entry.dueDate != null)
            _infoRow(
              context,
              'Due Date',
              DateHelpers.shortDate.format(entry.dueDate!),
            ),
          if (entry.partyName != null && entry.partyName!.isNotEmpty)
            _infoRow(context, 'Party', entry.partyName!),
          if (entry.accountName != null && entry.accountName!.isNotEmpty)
            _infoRow(context, 'Account', entry.accountName!),
          if (entry.toAccountName != null && entry.toAccountName!.isNotEmpty)
            _infoRow(context, 'To Account', entry.toAccountName!),
          _infoRow(context, 'Category', entry.category),
          if (entry.referenceNo.isNotEmpty)
            _infoRow(context, 'Reference / UTR', entry.referenceNo),
          if (entry.gstApplied) ...[
            const Divider(height: 20),
            Text('GST BREAKDOWN', style: Theme.of(context).textTheme.labelSmall),
            const SizedBox(height: 6),
            _infoRow(context, 'Taxable Value', fmt(entry.taxableAmount)),
            if (entry.cgstAmount > 0)
              _infoRow(context, 'CGST', fmt(entry.cgstAmount)),
            if (entry.sgstAmount > 0)
              _infoRow(context, 'SGST', fmt(entry.sgstAmount)),
            if (entry.igstAmount > 0)
              _infoRow(context, 'IGST', fmt(entry.igstAmount)),
          ],
          if (entry.narration.isNotEmpty) ...[
            const Divider(height: 20),
            Text('PARTICULARS / NOTES',
                style: Theme.of(context).textTheme.labelSmall),
            const SizedBox(height: 4),
            Text(entry.narration),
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
                          Text(it.itemName,
                              style: const TextStyle(fontWeight: FontWeight.w600)),
                          Text(
                            '${it.quantity} ${it.unit} × ${fmt(it.unitPrice)}'
                            '${invoice.gstApplied ? " · GST ${it.gstRate.toInt()}%" : ""}',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    Text(fmt(it.lineTotal),
                        style: SmrtTheme.numeric(size: 14)),
                  ],
                ),
              ),
            ),
          ],
          const SizedBox(height: 20),
          Row(
            children: [
              if (invoice != null) ...[
                Expanded(
                  child: FilledButton.icon(
                    onPressed: () async {
                      try {
                        final msg = await ctrl.exportInvoicePdf(invoice.id);
                        if (context.mounted) showSmrtSnack(context, msg);
                      } catch (e) {
                        if (context.mounted) {
                          showSmrtSnack(context, 'PDF export failed: $e',
                              isError: true);
                        }
                      }
                    },
                    icon: const Icon(LucideIcons.fileText, size: 16),
                    label: const Text('Export Invoice PDF'),
                  ),
                ),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: c.debit,
                    side: BorderSide(color: c.debit.withValues(alpha: 0.45)),
                  ),
                  onPressed: () async {
                    final confirm = await showDialog<bool>(
                      context: context,
                      builder: (dCtx) => AlertDialog(
                        title: const Text('Delete Voucher?'),
                        content: Text(
                          invoice != null
                              ? 'Deleting ${entry.voucherNo} will remove the invoice and its linked ledger entries. Party balances will update automatically.'
                              : 'Delete ${entry.voucherNo} (${fmt(entry.amount)})? Party & account balances will recalculate automatically.',
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(dCtx, false),
                            child: const Text('Cancel'),
                          ),
                          FilledButton(
                            style: FilledButton.styleFrom(
                                backgroundColor: c.debit),
                            onPressed: () => Navigator.pop(dCtx, true),
                            child: const Text('Delete'),
                          ),
                        ],
                      ),
                    );
                    if (confirm == true && context.mounted) {
                      await ctrl.deleteLedgerEntry(entry.id);
                      if (context.mounted) {
                        Navigator.of(context).pop(true);
                        showSmrtSnack(context, 'Voucher ${entry.voucherNo} deleted.');
                      }
                    }
                  },
                  icon: const Icon(LucideIcons.trash2, size: 16),
                  label: const Text('Delete'),
                ),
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
