import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/models/books.dart';
import '../../core/models/money.dart';
import '../../core/state/ledger_controller.dart';
import '../../core/utils/date_helpers.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';
import '../widgets/form_fields.dart';
import '../widgets/page_frame.dart';
import '../widgets/sheet_parts.dart';
import 'assets_screen.dart';

/// Costs and income that belong to other months than the one they are paid in, and what is to be posted
/// now that a month or a year is over.
class MonthEndScreen extends StatelessWidget {
  const MonthEndScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final c = context.colors;
    final work = ctrl.monthEndWork;
    final costs = ctrl.spreadCosts;
    void add() => showSmrtSheet<void>(context: context, builder: (_) => const _SpreadSheet());

    Widget tile(SpreadCost s) {
      final accrued = s.kind == SpreadKind.accrued;
      return ListTile(
        contentPadding: const EdgeInsets.only(left: 14, right: 4),
        title: Text(s.name),
        subtitle: Text([
          s.kind.label,
          accrued
              ? DateHelpers.monthYear.format(s.firstMonth)
              : '${DateHelpers.monthYear.format(s.firstMonth)} to ${DateHelpers.monthYear.format(s.endOf(s.months - 1))}',
          s.isStopped ? 'stopped' : (s.isDone ? (accrued ? 'paid' : 'done') : '${ctrl.formatMoney(s.left)} left'),
        ].join(' · ')),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(ctrl.formatMoney(s.total), style: SmrtTheme.numeric(size: 14, color: s.isDone ? c.inkMuted : c.inkPrimary)),
            PopupMenuButton<String>(
              tooltip: 'Change ${s.name}',
              onSelected: (v) async {
                switch (v) {
                  case 'pay':
                    await showSmrtSheet<void>(context: context, builder: (_) => _PayAccruedSheet(s));
                  case 'stop':
                    final yes = await confirmAction(
                      context,
                      title: 'Stop spreading ${s.name}?',
                      message: 'What is left, ${ctrl.formatMoney(s.left)}, counts today in one go.',
                      action: 'Stop',
                    );
                    if (yes && context.mounted) {
                      await runWithFeedback(context, () => ctrl.stopSpread(s.id, on: DateTime.now()), success: 'Stopped.');
                    }
                  default:
                    await removeMadeFor(context, 'spread:${s.id}', s.name);
                }
              },
              itemBuilder: (_) => [
                if (accrued && !s.isDone && ctrl.canCreate) const PopupMenuItem(value: 'pay', child: Text('It is paid now')),
                if (!accrued && !s.isDone && ctrl.canEdit) const PopupMenuItem(value: 'stop', child: Text('Stop spreading')),
                if (ctrl.canDelete) const PopupMenuItem(value: 'remove', child: Text('Remove')),
              ],
            ),
          ],
        ),
      );
    }

    return PageFrame(
      title: 'Month end',
      actions: [
        if (ctrl.canCreate)
          IconButton(tooltip: 'Add a cost', onPressed: add, icon: const Icon(LucideIcons.plus, size: 19)),
      ],
      children: [
        if (work.isNotEmpty) ...[
          SmrtSurface(
            color: c.brassSoft,
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('To post now', style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 6),
                for (final w in work.take(12))
                  AmountRow('${w.title} · ${DateHelpers.compactDate.format(w.day)}', ctrl.formatMoney(w.amount)),
                if (work.length > 12) Text('and ${work.length - 12} more', style: Theme.of(context).textTheme.bodySmall),
                const SizedBox(height: 10),
                if (ctrl.canCreate)
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      onPressed: () => runWithFeedback(context, () async {
                        final n = await ctrl.postMonthEndWork();
                        return n == 1 ? '1 entry made.' : '$n entries made.';
                      }),
                      child: Text(work.length == 1 ? 'Make the entry' : 'Make ${work.length} entries'),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 14),
        ],
        if (costs.isEmpty)
          EmptyStateView(
            icon: LucideIcons.calendarClock,
            title: 'Nothing spread over months',
            description: 'A year of insurance paid at once, rent received in advance, or an electricity bill that comes '
                'next month: add it here, and each month shows its own part.',
            actionLabel: ctrl.canCreate ? 'Add one' : null,
            onAction: add,
          )
        else
          SmrtSurface(padding: const EdgeInsets.symmetric(vertical: 4), child: Column(children: [for (final s in costs) tile(s)])),
        RemovedList(kind: 'spread', removed: ctrl.getRemoved('spread')),
      ],
    );
  }
}

class _SpreadSheet extends StatefulWidget {
  const _SpreadSheet();

  @override
  State<_SpreadSheet> createState() => _SpreadSheetState();
}

class _SpreadSheetState extends State<_SpreadSheet> {
  final _name = TextEditingController();
  final _amount = TextEditingController();
  final _months = TextEditingController(text: '12');
  SpreadKind _kind = SpreadKind.prepaid;
  String _category = 'General';
  DateTime _month = DateTime(DateTime.now().year, DateTime.now().month);
  DateTime _paidOn = DateTime.now();
  bool _entered = false, _saving = false;
  String? _account;

  @override
  void dispose() {
    _name.dispose();
    _amount.dispose();
    _months.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    _account ??= ctrl.accounts.firstOrNull?.id;
    final accrued = _kind == SpreadKind.accrued;
    final income = _kind == SpreadKind.incomeInAdvance;
    final now = DateTime.now();
    final months = int.tryParse(_months.text.trim()) ?? 0;
    final total = moneyIn(_amount);
    const gap = SizedBox(height: 10);
    return SheetBody(
      title: 'Belongs to other months',
      children: [
        DropdownButtonFormField<SpreadKind>(
          initialValue: _kind,
          isExpanded: true,
          decoration: InputDecoration(labelText: 'What', helperText: _kind.about, helperMaxLines: 3),
          items: [for (final k in SpreadKind.values) DropdownMenuItem(value: k, child: Text(k.label))],
          onChanged: (k) => setState(() {
            _kind = k ?? _kind;
            _category = 'General';
          }),
        ),
        gap,
        TextField(
          controller: _name,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(labelText: 'For what *', hintText: 'For example: Shop insurance'),
        ),
        gap,
        FieldRow(children: [
          AmountField(_amount, 'Amount *', onChanged: (_) => setState(() {})),
          CategoryField(value: _category, isIncome: income, onChanged: (v) => setState(() => _category = v)),
          DropdownButtonFormField<DateTime>(
            initialValue: _month,
            isExpanded: true,
            menuMaxHeight: 320,
            decoration: InputDecoration(labelText: accrued ? 'Month' : 'First month'),
            items: [
              for (var i = -12; i <= 6; i++)
                DropdownMenuItem(
                  value: DateTime(now.year, now.month + i),
                  child: Text(DateHelpers.monthYear.format(DateTime(now.year, now.month + i))),
                ),
            ],
            onChanged: (m) => setState(() => _month = m ?? _month),
          ),
          if (!accrued) NumberField(_months, 'Months', onChanged: (_) => setState(() {})),
        ]),
        if (!accrued) ...[
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: _entered,
            onChanged: (v) => setState(() => _entered = v ?? false),
            title: Text(income ? 'I entered the money already' : 'I entered the payment already'),
            subtitle: Text('It then moves out of the category "$_category".'),
          ),
          FieldRow(children: [
            DateButton(label: income ? 'Received on' : 'Paid on', date: _paidOn, onPicked: (d) => setState(() => _paidOn = d)),
            if (!_entered)
              MoneyAccountField(value: _account, label: income ? 'Into' : 'From', onChanged: (v) => setState(() => _account = v)),
          ]),
        ],
        if (!accrued && months > 0 && total.isPositive) ...[
          gap,
          SheetNote('About ${ctrl.formatMoney(Money.paise(total.paise ~/ months))} each month.'),
        ],
        const SizedBox(height: 16),
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            onPressed: _saving
                ? null
                : () async {
                    setState(() => _saving = true);
                    final ok = await runWithFeedback(
                      context,
                      () => ctrl.addSpreadCost(
                        SpreadCost(
                          name: _name.text,
                          kind: _kind,
                          category: _category,
                          total: total,
                          firstMonth: _month,
                          months: accrued ? 1 : months,
                        ),
                        paidOn: _paidOn,
                        moneyAccountId: accrued || _entered ? null : _account,
                      ),
                      success: '${_name.text.trim()} saved.',
                    );
                    if (!context.mounted) return;
                    ok ? Navigator.of(context).pop() : setState(() => _saving = false);
                  },
            child: Text(_saving ? 'Saving…' : 'Save'),
          ),
        ),
      ],
    );
  }
}

class _PayAccruedSheet extends StatefulWidget {
  final SpreadCost cost;
  const _PayAccruedSheet(this.cost);

  @override
  State<_PayAccruedSheet> createState() => _PayAccruedSheetState();
}

class _PayAccruedSheetState extends State<_PayAccruedSheet> {
  late final _amount = TextEditingController(text: widget.cost.total.toInputString());
  DateTime _date = DateTime.now();
  String? _account;

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    _account ??= ctrl.accounts.firstOrNull?.id;
    return SheetBody(
      title: 'Pay ${widget.cost.name}',
      subtitle: 'If the bill is higher or lower than expected, the rest counts today.',
      children: [
        FieldRow(children: [
          AmountField(_amount, 'Amount'),
          DateButton(label: 'On', date: _date, onPicked: (d) => setState(() => _date = d)),
        ]),
        const SizedBox(height: 10),
        MoneyAccountField(value: _account, label: 'From', onChanged: (v) => setState(() => _account = v)),
        const SizedBox(height: 16),
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            onPressed: _account == null
                ? null
                : () async {
                    final ok = await runWithFeedback(
                      context,
                      () => ctrl.payAccrued(widget.cost.id, date: _date, amount: moneyIn(_amount), moneyAccountId: _account!),
                      success: 'Paid.',
                    );
                    if (ok && context.mounted) Navigator.of(context).pop();
                  },
            child: const Text('Save'),
          ),
        ),
      ],
    );
  }
}
