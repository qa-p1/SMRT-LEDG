import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/models/bill_draft.dart';
import '../../core/models/payments.dart';
import '../../core/state/ledger_controller.dart';
import '../../core/utils/date_helpers.dart';
import '../screens/bill_editor_screen.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';
import '../widgets/page_frame.dart';
import '../widgets/sheet_parts.dart';

const _frequencies = {
  'daily': 'Every day',
  'weekly': 'Every week',
  'monthly': 'Every month',
  'quarterly': 'Every 3 months',
  'yearly': 'Every year',
};

List<RecurringBill> dueRecurringBills(LedgerController ctrl) =>
    ctrl.recurringBills.where((r) => r.isDueOn(DateTime.now())).toList();

/// Makes the bills that are due and says what happened, including any that could not be made.
Future<void> makeDueBills(BuildContext context) => runWithFeedback(context, () async {
      final result = await LedgerScope.of(context).makeDueRecurringBills();
      final n = result.made.length;
      if (result.failed.isNotEmpty) {
        final f = result.failed.first;
        throw FormatException('${n == 0 ? '' : 'Made $n. '}"${f.rule.title}" was not made: ${f.reason}');
      }
      return n == 0 ? 'Nothing was due.' : 'Made $n ${n == 1 ? 'bill' : 'bills'}.';
    });

/// Bills that are made again and again, such as rent or a maintenance contract.
class RecurringBillsSheet extends StatelessWidget {
  const RecurringBillsSheet({super.key});

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final c = context.colors;
    final due = dueRecurringBills(ctrl);
    final all = ctrl.recurringBills;
    return SheetBody(
      title: 'Recurring bills',
      subtitle: 'For rent, subscriptions and contracts. You make them with one tap when they are due.',
      children: [
        if (due.isNotEmpty && ctrl.canCreate) ...[
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: () => makeDueBills(context),
              icon: const Icon(LucideIcons.check, size: 16),
              label: Text('Make what is due (${due.length})'),
            ),
          ),
          const SizedBox(height: 10),
        ],
        if (all.isEmpty)
          const SheetNote('None yet. Open a bill, then choose "Repeat every week or month" from its menu.')
        else
          for (final r in all)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(r.title, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(
                [
                  r.partyName,
                  _frequencies[r.frequency] ?? r.frequency,
                  if (r.isActive) 'next ${DateHelpers.shortDate.format(r.nextRunDate)}' else 'paused',
                ].join(' · '),
              ),
              onTap: !ctrl.canEdit
                  ? null
                  : () => showSmrtSheet<void>(
                        context: context,
                        builder: (_) => RecurringBillSheet(existing: r),
                      ),
              trailing: !ctrl.canDelete
                  ? null
                  : IconButton(
                      tooltip: 'Stop ${r.title}',
                      icon: Icon(LucideIcons.trash2, size: 16, color: c.debit),
                      onPressed: () async {
                        final ok = await confirmAction(
                          context,
                          title: 'Stop "${r.title}"?',
                          message: 'No more bills are made from it. Bills already made stay.',
                          action: 'Stop it',
                          danger: true,
                        );
                        if (ok && context.mounted) {
                          await runWithFeedback(context, () => ctrl.deleteRecurringBill(r.id));
                        }
                      },
                    ),
            ),
      ],
    );
  }
}

class RecurringBillSheet extends StatefulWidget {
  final RecurringBill? existing;

  /// The bill to repeat, for a new one.
  final BillDraft? from;

  const RecurringBillSheet({super.key, this.existing, this.from}) : assert(existing != null || from != null);

  @override
  State<RecurringBillSheet> createState() => _RecurringBillSheetState();
}

class _RecurringBillSheetState extends State<RecurringBillSheet> {
  late final RecurringBill? _old = widget.existing;
  late BillDraft _bill = widget.from ?? BillDraft.fromJson(_old!.draft, date: _old.nextRunDate);
  late final _title = TextEditingController(text: _old?.title ?? _bill.lines.first.name);
  late final _due = TextEditingController(
    text: '${_old?.dueDays ?? (_bill.dueDate == null ? 0 : DateHelpers.daysBetween(_bill.date, _bill.dueDate!))}',
  );
  late String _frequency = _old?.frequency ?? 'monthly';
  late DateTime _next = _old?.nextRunDate ?? _nextAfter(_bill.date);
  late DateTime? _end = _old?.endDate;
  late bool _active = _old?.isActive ?? true;
  bool _saving = false;

  /// The first one after today: the bill it is copied from is already made.
  DateTime _nextAfter(DateTime day) {
    var next = DateHelpers.nextOccurrence(day, _frequency, day.day);
    while (next.isBefore(DateTime.now())) {
      next = DateHelpers.nextOccurrence(next, _frequency, day.day);
    }
    return next;
  }

  @override
  void dispose() {
    _title.dispose();
    _due.dispose();
    super.dispose();
  }

  Future<void> _save(LedgerController ctrl) async {
    setState(() => _saving = true);
    final ok = await runWithFeedback(
      context,
      () => ctrl.saveRecurringBill(
        id: _old?.id,
        title: _title.text,
        bill: _bill,
        frequency: _frequency,
        nextRunDate: _next,
        endDate: _end,
        dueDays: int.tryParse(_due.text.trim()) ?? 0,
        isActive: _active,
      ),
      success: 'Saved. The next one is due on ${DateHelpers.shortDate.format(_next)}.',
    );
    if (!mounted) return;
    setState(() => _saving = false);
    if (ok) Navigator.of(context).pop();
  }

  Future<void> _changeItems() async {
    final changed = await openPage<BillDraft>(
      context,
      BillEditorScreen(from: _bill.turnInto(_bill.type, on: _next), justReturn: true),
    );
    if (changed != null) setState(() => _bill = changed);
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final c = context.colors;
    final total = ctrl.billTotals(_bill).grandTotal;
    return SheetBody(
      title: _old == null ? 'Repeat this bill' : 'Recurring bill',
      subtitle: ctrl.getPartySummary(_bill.partyId)?.party.name,
      children: [
        TextField(
          controller: _title,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(labelText: 'Name *'),
        ),
        const SizedBox(height: 10),
        SmrtSurface(
          onTap: _changeItems,
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  _bill.lines.map((l) => l.name).join(', '),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 10),
              Text(ctrl.formatMoney(total), style: SmrtTheme.numeric(size: 14)),
              const SizedBox(width: 8),
              Icon(LucideIcons.pencil, size: 15, color: c.brand),
            ],
          ),
        ),
        const SizedBox(height: 10),
        FieldRow(
          children: [
            DropdownButtonFormField<String>(
              initialValue: _frequency,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'How often'),
              items: [
                for (final e in _frequencies.entries) DropdownMenuItem(value: e.key, child: Text(e.value)),
              ],
              onChanged: (v) => setState(() {
                _frequency = v ?? _frequency;
                if (_old == null) _next = _nextAfter(_bill.date);
              }),
            ),
            DateButton(label: 'Next bill on', date: _next, onPicked: (v) => setState(() => _next = v)),
            TextField(
              controller: _due,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Pay within', suffixText: 'days'),
            ),
            DateButton(
              label: 'Ends on',
              date: _end,
              first: _next,
              onPicked: (v) => setState(() => _end = v),
              onCleared: () => setState(() => _end = null),
            ),
          ],
        ),
        if (_old != null)
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            value: _active,
            activeTrackColor: c.brand,
            onChanged: (v) => setState(() => _active = v),
            title: const Text('Active'),
          ),
        const SizedBox(height: 14),
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            onPressed: _saving ? null : () => _save(ctrl),
            child: Text(_saving ? 'Saving…' : 'Save'),
          ),
        ),
      ],
    );
  }
}
