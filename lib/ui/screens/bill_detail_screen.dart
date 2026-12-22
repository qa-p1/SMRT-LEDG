import 'dart:convert';

import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/constants/accounting_constants.dart';
import '../../core/models/bill_draft.dart';
import '../../core/models/bill_settings.dart';
import '../../core/models/invoice.dart';
import '../../core/models/money.dart';
import '../../core/services/bill_pdf.dart';
import '../../core/state/ledger_controller.dart';
import '../../core/utils/date_helpers.dart';
import '../l10n/material.dart';
import '../sheets/entry_detail_sheet.dart';
import '../sheets/marks_sheet.dart';
import '../sheets/payment_sheet.dart';
import '../sheets/recurring_bill_sheet.dart';
import '../theme/app_theme.dart';
import '../widgets/attachments.dart';
import '../widgets/bill_widgets.dart';
import '../widgets/common_widgets.dart';
import '../widgets/page_frame.dart';
import '../widgets/sheet_parts.dart';
import 'bill_editor_screen.dart';

Future<void> openBill(BuildContext context, String id) {
  LedgerScope.of(context).noteOpenedRecord('bill:$id');
  return openPage<void>(context, BillDetailScreen(billId: id), maxWidth: 760);
}

/// One document: what is on it, what is paid, what came before and after it, and what to do next.
class BillDetailScreen extends StatefulWidget {
  final String billId;
  const BillDetailScreen({super.key, required this.billId});

  @override
  State<BillDetailScreen> createState() => _BillDetailScreenState();
}

class _BillDetailScreenState extends State<BillDetailScreen> {
  bool _showHistory = false;

  /// What each kind of paper can become.
  static List<VoucherType> _next(VoucherType t) => switch (t) {
        VoucherType.estimate => const [
            VoucherType.saleInvoice, VoucherType.salesOrder, VoucherType.proforma, VoucherType.deliveryChallan, //
          ],
        VoucherType.proforma => const [VoucherType.saleInvoice, VoucherType.salesOrder],
        VoucherType.salesOrder => const [
            VoucherType.saleInvoice, VoucherType.deliveryChallan, VoucherType.proforma, //
          ],
        VoucherType.deliveryChallan => const [VoucherType.saleInvoice],
        VoucherType.purchaseOrder => const [VoucherType.purchaseBill],
        VoucherType.saleInvoice => const [
            VoucherType.salesReturn, VoucherType.creditNote, VoucherType.saleDebitNote, //
          ],
        VoucherType.purchaseBill => const [VoucherType.purchaseReturn, VoucherType.debitNote],
        _ => const [],
      };

  static String _verb(VoucherType t) => switch (t) {
        VoucherType.saleInvoice => 'Make the bill',
        VoucherType.purchaseBill => 'Enter the purchase bill',
        VoucherType.salesReturn => 'Goods came back',
        VoucherType.purchaseReturn => 'Send goods back',
        VoucherType.saleDebitNote => 'Debit note, to charge more',
        VoucherType.creditNote => 'Credit note, to charge less',
        VoucherType.debitNote => 'Debit note, to owe less',
        _ => 'Make a ${t.label.toLowerCase()}',
      };

  Future<void> _turnInto(Invoice bill, VoucherType to) async {
    final id = await openBillEditor(
      context,
      from: BillDraft.of(bill).turnInto(to, on: DateTime.now(), source: bill.id),
    );
    if (id != null && mounted) await openBill(context, id);
  }

  Future<void> _duplicate(Invoice bill) async {
    final id = await openBillEditor(
      context,
      from: BillDraft.of(bill).turnInto(bill.invoiceType, on: DateTime.now()),
    );
    if (id != null && mounted) await openBill(context, id);
  }

  Future<void> _cancel(LedgerController ctrl, Invoice bill) async {
    final reason = TextEditingController();
    final hasPayments = ctrl
        .getBillPayments(bill.id)
        .any((p) => p.entry.voucherType == VoucherType.youGot || p.entry.voucherType == VoucherType.youGave);
    var keep = true;
    final go = await showDialog<bool>(
      context: context,
      builder: (dCtx) => StatefulBuilder(
        builder: (dCtx, redraw) => AlertDialog(
          title: Text('Cancel ${bill.invoiceNo}?'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('It stays in the list as cancelled and its number is never used again.'),
                const SizedBox(height: 12),
                TextField(
                  controller: reason,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(labelText: 'Reason'),
                ),
                if (hasPayments)
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    value: keep,
                    onChanged: (v) => redraw(() => keep = v ?? true),
                    title: const Text('Keep the money already paid'),
                    subtitle: const Text('It stays as an advance. Untick to cancel the payment too.'),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dCtx, false), child: const Text('Keep the bill')),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: dCtx.colors.debit),
              onPressed: () => Navigator.pop(dCtx, true),
              child: const Text('Cancel the bill'),
            ),
          ],
        ),
      ),
    );
    final why = reason.text.trim();
    if (go != true || !mounted) return;
    await runWithFeedback(
      context,
      () => ctrl.cancelInvoice(
        bill.id,
        reason: why.isEmpty ? 'No reason given' : why,
        keepPayments: hasPayments && keep,
      ),
      success: '${bill.invoiceNo} is cancelled.',
    );
  }

  Future<void> _delete(LedgerController ctrl, Invoice bill) async {
    final ok = await confirmAction(
      context,
      title: 'Move ${bill.isDraft ? 'this draft' : bill.invoiceNo} to the Recycle Bin?',
      message: bill.ledgerEntryId == null
          ? 'You can bring it back from Settings.'
          : 'It leaves your books together with payments made with it. You can bring it back from '
              'Settings. To keep the number in your list, cancel the bill instead.',
      action: 'Move to bin',
      danger: true,
    );
    if (!ok || !mounted) return;
    final done = await runWithFeedback(context, () => ctrl.deleteBill(bill.id), success: 'Moved to the Recycle Bin.');
    if (done && mounted) Navigator.of(context).pop();
  }

  Future<void> _print(LedgerController ctrl, Invoice bill) async {
    final usual = ctrl.billSettings.paper;
    final paper = await showSmrtSheet<BillPaper>(
      context: context,
      builder: (ctx) => ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(10, 16, 10, 20),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
            child: Text('Print on', style: Theme.of(ctx).textTheme.titleLarge),
          ),
          for (final p in [usual, ...BillPaper.values.where((p) => p != usual)])
            ListTile(
              leading: Icon(p.isThermal ? LucideIcons.receipt : LucideIcons.file, size: 19, color: ctx.colors.brand),
              title: Text(p.label),
              subtitle: p == usual ? const Text('Your usual paper') : null,
              onTap: () => Navigator.of(ctx).pop(p),
            ),
        ],
      ),
    );
    if (paper != null && mounted) await runWithFeedback(context, () => ctrl.printBill(bill.id, paper: paper));
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final bill = ctrl.getInvoiceById(widget.billId);
    if (bill == null || bill.deletedAt != null) {
      return const PageFrame(
        title: 'Not here any more',
        children: [SheetNote('This document is in the Recycle Bin, or you may not see it.')],
      );
    }
    final c = context.colors;
    final text = Theme.of(context).textTheme;
    final fmt = ctrl.formatMoney;
    final type = bill.invoiceType;
    final posted = !type.isNonPostingDoc && !bill.isDraft;
    final locked = posted && ctrl.profile.isDateLocked(bill.invoiceDate);
    final related = ctrl.getRelatedBills(bill.id);
    final payments = ctrl.getBillPayments(bill.id);
    final source = related.where((r) => r.id == bill.sourceDocId).firstOrNull;
    final facts = billFacts(bill, against: source?.invoiceNo);
    final canPay = posted && !bill.isCancelled && !type.isReturnOrNote && bill.balanceDue.isPositive;
    final next = bill.isDraft || bill.isCancelled ? const <VoucherType>[] : _next(type);
    final made = related.where((r) => r.sourceDocId == bill.id).toList();
    final canChange = ctrl.canEdit && !bill.isCancelled && !locked;
    final history = ctrl.getEntityVersions('invoice', bill.id);
    final ut = bill.isUnionTerritory;
    final marks = bill.ledgerEntryId == null ? null : ctrl.getEntryById(bill.ledgerEntryId!);

    return PageFrame(
      title: bill.isDraft ? 'Draft' : bill.invoiceNo,
      subtitle: type.label,
      actions: [
        if (ctrl.canExport) ...[
          IconButton(
            tooltip: 'Print',
            onPressed: () => _print(ctrl, bill),
            icon: const Icon(LucideIcons.printer, size: 18),
          ),
          IconButton(
            tooltip: 'Send or save as PDF',
            onPressed: () => runWithFeedback(context, () => ctrl.exportInvoicePdf(bill.id)),
            icon: const Icon(LucideIcons.share2, size: 18),
          ),
        ],
        PopupMenuButton<VoidCallback>(
          tooltip: 'More',
          icon: const Icon(LucideIcons.ellipsisVertical, size: 18),
          onSelected: (run) => run(),
          itemBuilder: (_) => [
            if (canChange)
              PopupMenuItem(
                value: () => openBillEditor(context, existing: bill),
                child: Text(bill.isDraft ? 'Finish the draft' : 'Change'),
              ),
            if (ctrl.canCreate && !bill.isDraft) ...[
              for (final t in next) PopupMenuItem(value: () => _turnInto(bill, t), child: Text(_verb(t))),
              PopupMenuItem(value: () => _duplicate(bill), child: const Text('Make another like this')),
              if (type == VoucherType.saleInvoice || type == VoucherType.purchaseBill)
                PopupMenuItem(
                  value: () => showSmrtSheet<void>(
                    context: context,
                    builder: (_) => RecurringBillSheet(from: BillDraft.of(bill)),
                  ),
                  child: const Text('Repeat every week or month'),
                ),
            ],
            if (ctrl.canEdit && !bill.isDraft && !bill.isCancelled && marks != null)
              PopupMenuItem(
                value: () => showSmrtSheet<bool>(context: context, builder: (_) => MarksSheet(marks)),
                child: const Text('Cost centre and tags'),
              ),
            if (ctrl.canDelete && !bill.isDraft && !bill.isCancelled && !locked)
              PopupMenuItem(value: () => _cancel(ctrl, bill), child: const Text('Cancel it')),
            if (ctrl.canDelete && !locked)
              PopupMenuItem(
                value: () => _delete(ctrl, bill),
                child: Text('Move to the Recycle Bin', style: TextStyle(color: c.debit)),
              ),
          ],
        ),
      ],
      bottom: bill.isDraft && canChange
          ? FilledButton.icon(
              onPressed: () => openBillEditor(context, existing: bill),
              icon: const Icon(LucideIcons.pencil, size: 16),
              label: const Text('Finish the draft'),
            )
          : canPay && ctrl.canCreate
              ? FilledButton.icon(
                  onPressed: () =>
                      showSmrtSheet<void>(context: context, builder: (_) => PaymentSheet(bill: bill)),
                  icon: Icon(bill.isSale ? LucideIcons.arrowDownLeft : LucideIcons.arrowUpRight, size: 17),
                  label: Text(bill.isSale ? 'Payment received' : 'Pay this bill'),
                )
              : type.isNonPostingDoc && !bill.isCancelled && ctrl.canCreate && next.isNotEmpty
                  ? FilledButton.icon(
                      onPressed: () => _turnInto(bill, next.first),
                      icon: const Icon(LucideIcons.arrowRight, size: 17),
                      label: Text(_verb(next.first)),
                    )
                  : null,
      children: [
        SmrtSurface(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: PlainText(bill.partyName, style: text.titleLarge)),
                  const SizedBox(width: 8),
                  BillStatusTag(bill),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                [
                  DateHelpers.shortDate.format(bill.invoiceDate),
                  if (bill.dueDate != null)
                    '${type.isNonPostingDoc ? 'valid until' : 'due'} ${DateHelpers.shortDate.format(bill.dueDate!)}',
                ].join(' · '),
                style: text.bodySmall,
              ),
              const SizedBox(height: 12),
              FittedBox(child: Text(fmt(bill.grandTotal), style: SmrtTheme.numeric(size: 28, color: c.brand))),
              if (posted && !type.isReturnOrNote && !bill.isCancelled && bill.paidAmount.isPositive) ...[
                const SizedBox(height: 8),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: (bill.paidAmount.paise / bill.grandTotal.paise).clamp(0.0, 1.0),
                    minHeight: 6,
                    color: c.credit,
                    backgroundColor: c.surfaceSubtle,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  bill.balanceDue.isPositive
                      ? '${fmt(bill.paidAmount)} paid, ${fmt(bill.balanceDue)} left'
                      : 'Paid in full',
                  style: text.bodySmall,
                ),
              ],
              if (bill.isCancelled && (bill.cancelReason ?? '').isNotEmpty) ...[
                const SizedBox(height: 8),
                Text('Cancelled: ${bill.cancelReason}', style: text.bodySmall),
              ],
            ],
          ),
        ),
        if (locked && !bill.isCancelled) ...[
          const SizedBox(height: 10),
          SheetNote(
            'This month is locked, so the bill cannot change. '
            '${next.isEmpty ? '' : 'To correct it, make a ${bill.isSale ? 'credit note' : 'debit note'} with today\'s date.'}',
            icon: LucideIcons.lock,
          ),
          if (next.isNotEmpty && ctrl.canCreate)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: () =>
                    _turnInto(bill, bill.isSale ? VoucherType.creditNote : VoucherType.debitNote),
                child: Text(bill.isSale ? 'Make a credit note' : 'Make a debit note'),
              ),
            ),
        ],
        const SizedBox(height: 12),
        SmrtSurface(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final l in bill.items) _line(context, bill, l, fmt),
              const Divider(height: 18),
              if (bill.discountAmount.isPositive || bill.gstApplied) AmountRow('Items and charges', fmt(bill.subtotal)),
              if (bill.discountAmount.isPositive) AmountRow('Discount', '- ${fmt(bill.discountAmount)}'),
              if (bill.gstApplied) AmountRow('Taxable value', fmt(bill.taxableAmount)),
              if (bill.cgstTotal.isPositive) AmountRow('CGST', fmt(bill.cgstTotal)),
              if (bill.sgstTotal.isPositive) AmountRow(ut ? 'UTGST' : 'SGST', fmt(bill.sgstTotal)),
              if (bill.igstTotal.isPositive) AmountRow('IGST', fmt(bill.igstTotal)),
              if (bill.cessTotal.isPositive) AmountRow('Cess', fmt(bill.cessTotal)),
              if (bill.isReverseCharge && bill.totalTax.isPositive)
                AmountRow('Not charged, reverse charge', '- ${fmt(bill.totalTax)}'),
              if (bill.tcsAmount.isPositive) AmountRow('TCS', fmt(bill.tcsAmount)),
              if (!bill.roundOff.isZero) AmountRow('Round-off', fmt(bill.roundOff)),
              AmountRow('Total', fmt(bill.grandTotal), strong: true),
            ],
          ),
        ),
        if (facts.isNotEmpty || bill.shippingAddress.isNotEmpty || bill.notes.isNotEmpty || bill.irn.isNotEmpty ||
            (marks != null && (marks.costCentreId != null || marks.tags.isNotEmpty))) ...[
          const SizedBox(height: 12),
          SmrtSurface(
            padding: const EdgeInsets.all(16),
            child: Column(
              children: [
                for (final (label, value) in [
                  ...facts,
                  if (bill.shippingAddress.isNotEmpty) ('Deliver to', bill.shippingAddress),
                  if (bill.irn.isNotEmpty) ('IRN', bill.irn),
                  if (bill.notes.isNotEmpty) ('Note', bill.notes),
                  if (ctrl.costCentres.where((x) => x.id == marks?.costCentreId).firstOrNull case final centre?)
                    ('Cost centre', centre.name),
                  if ((marks?.tags ?? '').isNotEmpty) ('Tags', marks!.tags),
                ])
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(width: 118, child: Text(label, style: text.bodySmall)),
                        Expanded(child: Text(value, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13))),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
        if (payments.isNotEmpty) ...[
          const SizedBox(height: 18),
          Text('Payments and deductions', style: text.titleSmall),
          const SizedBox(height: 6),
          SmrtSurface(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              children: [
                for (final p in payments)
                  ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 14),
                    title: Text(
                      p.entry.voucherType == VoucherType.youGot || p.entry.voucherType == VoucherType.youGave
                          ? p.entry.paymentMode.label
                          : p.entry.voucherType.label,
                    ),
                    subtitle: Text('${DateHelpers.shortDate.format(p.entry.entryDate)} · ${p.entry.voucherNo}'),
                    trailing: Text(fmt(p.amount), style: SmrtTheme.numeric(size: 14, color: c.credit)),
                    onTap: () => showSmrtSheet<void>(
                      context: context,
                      builder: (_) => EntryDetailSheet(entry: p.entry),
                    ),
                  ),
              ],
            ),
          ),
        ] else if (posted && bill.paidAmount.isPositive && !bill.isCancelled) ...[
          const SizedBox(height: 10),
          const SheetNote('Paid from payments that were not made for a certain bill. Those settle the oldest bills first.'),
        ],
        if (source != null || made.isNotEmpty) ...[
          const SizedBox(height: 18),
          Text('Goes with', style: text.titleSmall),
          const SizedBox(height: 6),
          SmrtSurface(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              children: [
                for (final r in [?source, ...made])
                  BillTile(bill: r, showParty: false, onTap: () => openBill(context, r.id)),
              ],
            ),
          ),
        ],
        if (bill.ledgerEntryId != null) ...[
          const SizedBox(height: 10),
          EntryAttachments(entryId: bill.ledgerEntryId!, canAdd: !bill.isCancelled),
        ],
        if (history.length > 1) ...[
          const SizedBox(height: 10),
          TextButton.icon(
            onPressed: () => setState(() => _showHistory = !_showHistory),
            icon: const Icon(LucideIcons.history, size: 15),
            label: Text(_showHistory ? 'Hide the history' : 'Changed ${history.length - 1} times. Show the history'),
          ),
          if (_showHistory)
            SmrtSurface(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              child: Column(
                children: [
                  for (final v in history)
                    AmountRow(
                      '${DateHelpers.dateTime.format(v.changedAt)}, ${v.changedByName}: ${v.reason}',
                      fmt(_totalIn(v.snapshotJson)),
                    ),
                ],
              ),
            ),
        ],
      ],
    );
  }

  static Money _totalIn(String snapshot) =>
      Money.paise(((jsonDecode(snapshot) as Map)['grand_total_paise'] as int?) ?? 0);

  Widget _line(BuildContext context, Invoice bill, InvoiceLineItem l, String Function(Money) fmt) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 7),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  PlainText(l.itemName, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
                  Text(
                    [
                      if (!l.isCharge) '${l.quantity.format()} ${l.unit} × ${fmt(l.unitPrice)}',
                      if (l.discountRate.bps > 0) 'less ${l.discountRate.format()}',
                      if (l.discountFlat.isPositive) 'less ${fmt(l.discountFlat)}',
                      if (bill.gstApplied)
                        l.taxKind == LineTaxKind.taxable ? 'GST ${l.gstRate.format()}' : l.taxKind.label,
                      if (l.hsnSac.isNotEmpty) 'HSN ${l.hsnSac}',
                      if (l.description.isNotEmpty) l.description,
                      ?l.batchText,
                    ].join(' · '),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Text(fmt(l.lineTotal), style: SmrtTheme.numeric(size: 14)),
          ],
        ),
      );
}
