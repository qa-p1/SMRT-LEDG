import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/constants/accounting_constants.dart';
import '../../core/models/invoice.dart';
import '../../core/state/ledger_controller.dart';
import '../../core/utils/date_helpers.dart';
import '../screens/bill_editor_screen.dart';
import '../theme/app_theme.dart';
import 'common_widgets.dart';

/// Paid, unpaid, overdue and so on, in the colour that goes with it.
class BillStatusTag extends StatelessWidget {
  final Invoice bill;
  const BillStatusTag(this.bill, {super.key});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final status = bill.statusOn(DateTime.now());
    final t = bill.invoiceType;
    // A quote or a credit note is never "unpaid".
    final neutral = status == InvoiceStatus.sent && (t.isNonPostingDoc || t.isReturnOrNote);
    final (label, fg, bg) = neutral
        ? (t.isNonPostingDoc ? 'Open' : 'Issued', c.inkSecondary, c.surfaceSubtle)
        : switch (status) {
            InvoiceStatus.paid => (status.label, c.credit, c.creditSoft),
            InvoiceStatus.partlyPaid => (status.label, c.brass, c.brassSoft),
            InvoiceStatus.overdue => (status.label, c.debit, c.debitSoft),
            InvoiceStatus.sent => (status.label, c.warning, c.warningSoft),
            _ => (status.label, c.inkSecondary, c.surfaceSubtle),
          };
    return StatusTag(label: label, fg: fg, bg: bg);
  }
}

class BillTile extends StatelessWidget {
  final Invoice bill;
  final VoidCallback onTap;
  final bool showParty;
  const BillTile({super.key, required this.bill, required this.onTap, this.showParty = true});

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final c = context.colors;
    final day = DateHelpers.shortDate.format(bill.invoiceDate);
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
      onTap: onTap,
      title: Text(
        showParty ? bill.partyName : bill.invoiceNo,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontWeight: FontWeight.w600,
          fontSize: 14,
          color: bill.isCancelled ? c.inkMuted : null,
          decoration: bill.isCancelled ? TextDecoration.lineThrough : null,
        ),
      ),
      subtitle: Text(
        [
          if (showParty) bill.isDraft ? 'No number yet' : bill.invoiceNo,
          day,
          if (bill.invoiceType != VoucherType.saleInvoice) bill.invoiceType.label,
        ].join(' · '),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text(
            ctrl.formatMoney(bill.grandTotal),
            style: SmrtTheme.numeric(size: 14, color: bill.isCancelled ? c.inkMuted : null),
          ),
          const SizedBox(height: 3),
          BillStatusTag(bill),
        ],
      ),
    );
  }
}

/// Every kind of document that can be made, in the order people need them.
const kDocumentKinds = [
  (VoucherType.saleInvoice, 'Sale bill', 'What you sold', LucideIcons.receiptText),
  (VoucherType.purchaseBill, 'Purchase bill', 'What you bought', LucideIcons.shoppingBag),
  (VoucherType.estimate, 'Quotation', 'An offer, not in your books', LucideIcons.fileText),
  (VoucherType.proforma, 'Proforma invoice', 'Before the real bill', LucideIcons.fileClock),
  (VoucherType.salesOrder, 'Sales order', 'What a customer ordered', LucideIcons.clipboardList),
  (VoucherType.deliveryChallan, 'Delivery challan', 'Goods sent without a bill', LucideIcons.truck),
  (VoucherType.purchaseOrder, 'Purchase order', 'What you order from a supplier', LucideIcons.clipboardCheck),
  (VoucherType.creditNote, 'Credit note', 'Lowers what a customer owes', LucideIcons.fileMinus),
  (VoucherType.salesReturn, 'Sales return', 'Goods a customer brought back', LucideIcons.undo2),
  (VoucherType.saleDebitNote, 'Debit note to a customer', 'Charges more after the bill', LucideIcons.filePlus),
  (VoucherType.purchaseReturn, 'Purchase return', 'Goods you send back', LucideIcons.redo2),
  (VoucherType.debitNote, 'Debit note to a supplier', 'Lowers what you owe', LucideIcons.fileMinus2),
];

/// Asks which kind of document, then opens the editor. Returns the id of what was saved.
Future<String?> chooseAndMakeDocument(BuildContext context, {String? partyId}) async {
  final type = await showSmrtSheet<VoucherType>(
    context: context,
    builder: (ctx) => ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(10, 16, 10, 20),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
          child: Text('What do you want to make?', style: Theme.of(ctx).textTheme.titleLarge),
        ),
        for (final (type, name, about, icon) in kDocumentKinds)
          ListTile(
            leading: Icon(icon, size: 20, color: ctx.colors.brand),
            title: Text(name),
            subtitle: Text(about),
            onTap: () => Navigator.of(ctx).pop(type),
          ),
      ],
    ),
  );
  if (type == null || !context.mounted) return null;
  return openBillEditor(context, type: type, partyId: partyId);
}
