import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/constants/accounting_constants.dart';
import '../../core/models/invoice.dart';
import '../../core/models/money.dart';
import '../../core/models/payments.dart';
import '../../core/state/ledger_controller.dart';
import '../../core/utils/date_helpers.dart';
import '../sheets/recurring_bill_sheet.dart';
import '../theme/app_theme.dart';
import '../widgets/bill_widgets.dart';
import '../widgets/common_widgets.dart';
import '../widgets/page_frame.dart';
import 'bill_detail_screen.dart';
import 'cheques_screen.dart';

enum _Kind {
  sales('Sales', {VoucherType.saleInvoice, VoucherType.saleDebitNote}),
  purchases('Purchases', {VoucherType.purchaseBill}),
  quotes('Quotes and orders', {
    VoucherType.estimate,
    VoucherType.proforma,
    VoucherType.salesOrder,
    VoucherType.deliveryChallan,
    VoucherType.purchaseOrder,
  }),
  returns('Returns and notes', {
    VoucherType.salesReturn,
    VoucherType.creditNote,
    VoucherType.purchaseReturn,
    VoucherType.debitNote,
  });

  final String label;
  final Set<VoucherType> types;
  const _Kind(this.label, this.types);
}

enum _Show {
  all('All'),
  unpaid('Unpaid'),
  overdue('Overdue'),
  paid('Paid'),
  drafts('Drafts'),
  cancelled('Cancelled');

  final String label;
  const _Show(this.label);
}

enum _Period {
  all('Any time'),
  month('This month'),
  lastMonth('Last month'),
  year('This year'),
  custom('Choose dates');

  final String label;
  const _Period(this.label);
}

/// All documents, with what is paid and what is not.
class BillsScreen extends StatefulWidget {
  const BillsScreen({super.key});

  @override
  State<BillsScreen> createState() => _BillsScreenState();
}

class _BillsScreenState extends State<BillsScreen> {
  final _search = TextEditingController();
  _Kind _kind = _Kind.sales;
  _Show _show = _Show.all;
  _Period _period = _Period.all;
  DateTimeRange? _custom;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  (DateTime?, DateTime?) _dates(LedgerController ctrl) {
    final now = DateTime.now();
    return switch (_period) {
      _Period.all => (null, null),
      _Period.month => (DateTime(now.year, now.month), DateTime(now.year, now.month + 1, 0)),
      _Period.lastMonth => (DateTime(now.year, now.month - 1), DateTime(now.year, now.month, 0)),
      _Period.year => () {
          final start = ctrl.profile.fyStartMonth;
          final (from, to) = DateHelpers.financialYearBounds(
            DateHelpers.currentFinancialYear(startMonth: start),
            startMonth: start,
          );
          return (from, to);
        }(),
      _Period.custom => (_custom?.start, _custom?.end),
    };
  }

  bool _matches(Invoice b, DateTime now) => switch (_show) {
        _Show.all => true,
        _Show.unpaid => !b.isDraft && !b.isCancelled && !b.invoiceType.isReturnOrNote && b.balanceDue.isPositive,
        _Show.overdue => b.statusOn(now) == InvoiceStatus.overdue,
        _Show.paid => b.status == InvoiceStatus.paid,
        _Show.drafts => b.isDraft,
        _Show.cancelled => b.isCancelled,
      };

  Future<void> _choosePeriod(_Period p) async {
    if (p == _Period.custom) {
      final range = await showDateRangePicker(
        context: context,
        firstDate: DateTime(2000),
        lastDate: DateTime(DateTime.now().year + 2),
        initialDateRange: _custom,
      );
      if (range == null) return;
      _custom = range;
    }
    setState(() => _period = p);
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final c = context.colors;
    final now = DateTime.now();
    final (from, to) = _dates(ctrl);
    final money = _kind == _Kind.sales || _kind == _Kind.purchases;
    final shows = [
      for (final s in _Show.values)
        if (money || (s != _Show.unpaid && s != _Show.overdue && s != _Show.paid)) s,
    ];
    if (!shows.contains(_show)) _show = _Show.all;
    final bills = [
      for (final b in ctrl.findBills(types: _kind.types, from: from, to: to, search: _search.text))
        if (_matches(b, now)) b,
    ];
    final counted = bills.where((b) => !b.isCancelled && !b.isDraft);
    final total = counted.fold(Money.zero, (t, b) => t + b.grandTotal);
    final open = counted.fold(Money.zero, (t, b) => t + b.balanceDue);
    final late = counted
        .where((b) => b.statusOn(now) == InvoiceStatus.overdue)
        .fold(Money.zero, (t, b) => t + b.balanceDue);
    final cheques = ctrl.getCheques().where((q) => q.status == ChequeStatus.inHand && !q.chequeDate.isAfter(now)).length;
    final due = dueRecurringBills(ctrl).length;
    final side = context.isMobile ? 16.0 : 24.0;

    return Column(
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(side, 12, side, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _search,
                      onChanged: (_) => setState(() {}),
                      decoration: const InputDecoration(
                        hintText: 'Number, name, item or amount',
                        prefixIcon: Icon(LucideIcons.search, size: 17),
                        isDense: true,
                      ),
                    ),
                  ),
                  if (!context.isMobile && ctrl.canCreate) ...[
                    const SizedBox(width: 10),
                    FilledButton.icon(
                      onPressed: () => chooseAndMakeDocument(context),
                      icon: const Icon(LucideIcons.plus, size: 16),
                      label: const Text('New'),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 10),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final k in _Kind.values)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ChoiceChip(
                          label: Text(k.label),
                          selected: _kind == k,
                          onSelected: (_) => setState(() => _kind = k),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  Expanded(
                    child: Row(
                      children: [
                        _menu<_Show>(shows, _show, (s) => s.label, (v) => setState(() => _show = v)),
                        const SizedBox(width: 4),
                        Flexible(
                          child: _menu<_Period>(
                            _Period.values,
                            _period,
                            (p) => p == _Period.custom && _custom != null && _period == p
                                ? '${DateHelpers.compactDate.format(_custom!.start)} – ${DateHelpers.compactDate.format(_custom!.end)}'
                                : p.label,
                            _choosePeriod,
                          ),
                        ),
                      ],
                    ),
                  ),
                  _badgeButton(LucideIcons.landmark, 'Cheques', cheques, () => openPage<void>(context, const ChequesScreen())),
                  _badgeButton(
                    LucideIcons.repeat,
                    'Recurring bills',
                    due,
                    () => showSmrtSheet<void>(context: context, builder: (_) => const RecurringBillsSheet()),
                  ),
                ],
              ),
            ],
          ),
        ),
        if (bills.isNotEmpty)
          Padding(
            padding: EdgeInsets.fromLTRB(side, 0, side, 8),
            child: SmrtSurface(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Row(
                children: [
                  _sum(context, '${bills.length} ${bills.length == 1 ? 'document' : 'documents'}', ctrl.formatBalance(total), null),
                  if (money) _sum(context, _kind == _Kind.sales ? 'To collect' : 'To pay', ctrl.formatBalance(open), c.warning),
                  if (money) _sum(context, 'Overdue', ctrl.formatBalance(late), late.isPositive ? c.debit : null),
                ],
              ),
            ),
          ),
        Expanded(
          child: bills.isEmpty
              ? SingleChildScrollView(
                  child: EmptyStateView(
                    icon: LucideIcons.receiptText,
                    title: _search.text.isEmpty && _show == _Show.all && _period == _Period.all
                        ? 'No ${_kind.label.toLowerCase()} yet'
                        : 'Nothing matches',
                    description: ctrl.canCreate
                        ? 'Make a bill, quote or order, and it shows here with what is paid.'
                        : 'Bills you may see are listed here.',
                    actionLabel: ctrl.canCreate ? 'New document' : null,
                    onAction: ctrl.canCreate ? () => chooseAndMakeDocument(context) : null,
                  ),
                )
              : ListView.separated(
                  padding: EdgeInsets.fromLTRB(side, 0, side, 96),
                  itemCount: bills.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 6),
                  itemBuilder: (context, i) => SmrtSurface(
                    padding: EdgeInsets.zero,
                    child: BillTile(bill: bills[i], onTap: () => openBill(context, bills[i].id)),
                  ),
                ),
        ),
      ],
    );
  }

  Widget _sum(BuildContext context, String label, String value, Color? color) => Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: Theme.of(context).textTheme.bodySmall, maxLines: 1, overflow: TextOverflow.ellipsis),
            FittedBox(child: Text(value, style: SmrtTheme.numeric(size: 15, color: color))),
          ],
        ),
      );

  Widget _menu<T>(List<T> values, T value, String Function(T) label, ValueChanged<T> onPicked) => PopupMenuButton<T>(
        onSelected: onPicked,
        itemBuilder: (_) => [for (final v in values) PopupMenuItem(value: v, child: Text(label(v)))],
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  label(value),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                ),
              ),
              const SizedBox(width: 3),
              const Icon(LucideIcons.chevronDown, size: 14),
            ],
          ),
        ),
      );

  Widget _badgeButton(IconData icon, String tip, int count, VoidCallback onTap) => IconButton(
        tooltip: count == 0 ? tip : '$tip, $count due',
        onPressed: onTap,
        icon: Badge(
          isLabelVisible: count > 0,
          label: Text('$count'),
          child: Icon(icon, size: 19),
        ),
      );
}
