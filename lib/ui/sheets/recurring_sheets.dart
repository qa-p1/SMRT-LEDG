import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/constants/accounting_constants.dart';
import '../../core/models/money.dart';
import '../../core/models/vault_entities.dart';
import '../../core/state/ledger_controller.dart';
import '../../core/utils/date_helpers.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';
import '../widgets/form_fields.dart';
import '../widgets/party_picker.dart';
import '../widgets/sheet_parts.dart';

const _frequencies = {'daily': 'Every day', 'weekly': 'Every week', 'monthly': 'Every month'};

/// Recurring rules whose date has come.
List<RecurringKhataRule> dueRecurringRules(LedgerController ctrl) {
  final now = DateTime.now();
  return [
    for (final r in ctrl.recurringRules)
      if (r.isActive && !r.nextRunDate.isAfter(now)) r,
  ];
}

/// Posts what is due and says what happened, including anything that could not be posted.
Future<void> postDueRecurring(BuildContext context) => runWithFeedback(context, () async {
      final result = await LedgerScope.of(context).postDueRecurringKhataRules();
      final n = result.posted.length;
      if (result.failed.isEmpty) {
        return n == 0 ? 'Nothing was due.' : 'Added $n recurring ${n == 1 ? 'entry' : 'entries'}.';
      }
      final f = result.failed.first;
      throw FormatException(
        '${n == 0 ? '' : 'Added $n. '}"${f.rule.title}" was not added: ${f.reason}',
      );
    });

/// Entries that repeat (daily milk, monthly rent) and templates for entries made often.
class RecurringAndTemplatesSheet extends StatelessWidget {
  const RecurringAndTemplatesSheet({super.key});

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final c = context.colors;
    final text = Theme.of(context).textTheme;
    final due = dueRecurringRules(ctrl);
    final fmt = ctrl.formatMoney;

    return SheetBody(
      title: 'Recurring entries',
      subtitle: 'For daily milk, monthly rent and the like. You add them with one tap when due.',
      children: [
        if (due.isNotEmpty && ctrl.canCreate) ...[
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: () => postDueRecurring(context),
              icon: const Icon(LucideIcons.check, size: 16),
              label: Text('Add what is due (${due.length})'),
            ),
          ),
          const SizedBox(height: 10),
        ],
        if (ctrl.recurringRules.isEmpty)
          const SheetNote('No recurring entries yet.')
        else
          for (final r in ctrl.recurringRules)
            ListTile(
              contentPadding: EdgeInsets.zero,
              onTap: !ctrl.canEdit
                  ? null
                  : () => showSmrtSheet(
                        context: context,
                        builder: (_) => RecurringRuleSheet(existing: r),
                      ),
              title: Text(
                [r.title, if (r.partyName != null) r.partyName!].join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                '${r.voucherType.label} ${fmt(r.amount)} · ${_frequencies[r.frequency] ?? r.frequency}'
                '\n${r.isActive ? 'Next: ${DateHelpers.shortDate.format(r.nextRunDate)}' : 'Paused'}'
                '${r.endDate == null ? '' : ' · until ${DateHelpers.shortDate.format(r.endDate!)}'}',
                style: text.bodySmall,
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (ctrl.canEdit) ...[
                    Switch.adaptive(
                      value: r.isActive,
                      activeTrackColor: c.brand,
                      onChanged: (v) => runWithFeedback(
                        context,
                        () => ctrl.toggleRecurringKhataRule(r.id, v),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Delete ${r.title}',
                      icon: Icon(LucideIcons.trash2, size: 16, color: c.debit),
                      onPressed: () async {
                        final ok = await confirmAction(
                          context,
                          title: 'Delete "${r.title}"?',
                          message: 'It stops repeating. Entries already added stay in the khata.',
                          action: 'Delete',
                          danger: true,
                        );
                        if (ok && context.mounted) {
                          await runWithFeedback(
                            context,
                            () => ctrl.deleteRecurringKhataRule(r.id),
                          );
                        }
                      },
                    ),
                  ],
                ],
              ),
            ),
        if (ctrl.canCreate) ...[
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: () => showSmrtSheet(
              context: context,
              builder: (_) => const RecurringRuleSheet(),
            ),
            icon: const Icon(LucideIcons.plus, size: 15),
            label: const Text('New recurring entry'),
          ),
        ],
        const Divider(height: 32),
        Text('Templates', style: text.titleMedium),
        Text(
          'One tap fills in an entry you make often. Save one from the entry screen, under More options.',
          style: text.bodySmall,
        ),
        const SizedBox(height: 8),
        if (ctrl.entryTemplates.isEmpty)
          const SheetNote('No templates yet.')
        else
          for (final t in ctrl.entryTemplates)
            ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: Text(t.name),
              subtitle: Text('${t.voucherType.label} ${fmt(t.amount)} · ${t.paymentMode.label}'),
              trailing: !ctrl.canEdit
                  ? null
                  : IconButton(
                      tooltip: 'Delete ${t.name}',
                      icon: Icon(LucideIcons.trash2, size: 16, color: c.debit),
                      onPressed: () => runWithFeedback(
                        context,
                        () => ctrl.deleteEntryTemplate(t.id),
                        success: 'Template deleted.',
                      ),
                    ),
            ),
      ],
    );
  }
}

class RecurringRuleSheet extends StatefulWidget {
  final RecurringKhataRule? existing;
  final String? partyId;
  const RecurringRuleSheet({super.key, this.existing, this.partyId});

  @override
  State<RecurringRuleSheet> createState() => _RecurringRuleSheetState();
}

class _RecurringRuleSheetState extends State<RecurringRuleSheet> {
  late final RecurringKhataRule? _old = widget.existing;
  late final _title = TextEditingController(text: _old?.title);
  late final _amount = TextEditingController(text: _old?.amount.toInputString());
  late final _qty = TextEditingController(text: _old?.quantity?.format());
  late final _rate = TextEditingController(text: _old?.unitRate?.toInputString());
  late final _unit = TextEditingController(text: _old?.quantity == null ? 'L' : _old?.unit);
  late final _note = TextEditingController(text: _old?.narration);
  late String? _partyId = _old?.partyId ?? widget.partyId;
  late VoucherType _type = _old?.voucherType ?? VoucherType.youGave;
  late String _frequency = _old?.frequency ?? 'daily';
  late DateTime _next = _old?.nextRunDate ?? DateTime.now();
  late DateTime? _end = _old?.endDate;
  late bool _byQuantity = _old?.quantity != null;
  late bool _onCredit = (_old?.paymentMode ?? PaymentMode.credit) == PaymentMode.credit;
  late String? _accountId = _old?.accountId;
  late String _category = (_old?.category ?? '').isEmpty ? 'General' : _old!.category;
  bool _saving = false;

  bool get _needsParty => _type == VoucherType.youGave || _type == VoucherType.youGot;

  @override
  void dispose() {
    for (final t in [_title, _amount, _qty, _rate, _unit, _note]) {
      t.dispose();
    }
    super.dispose();
  }

  Money? get _total {
    if (!_byQuantity) return Money.tryParse(_amount.text.trim());
    final q = QtyMilli.tryParse(_qty.text);
    final r = Money.tryParse(_rate.text.trim());
    return q == null || r == null ? null : r.multiplyMilliUnits(q.milli);
  }

  Future<void> _save(LedgerController ctrl) async {
    final total = _total;
    final problem = _title.text.trim().isEmpty
        ? 'Give it a name, such as Milk.'
        : _needsParty && _partyId == null
            ? 'Choose a party.'
            : total == null || !total.isPositive
                ? 'Enter an amount greater than zero.'
                : null;
    if (problem != null) {
      showSmrtSnack(context, problem, isError: true);
      return;
    }
    final credit = _needsParty && _onCredit;
    final account = ctrl.accounts.where((a) => a.id == _accountId).firstOrNull ??
        ctrl.accounts.firstOrNull;
    setState(() => _saving = true);
    final ok = await runWithFeedback(
      context,
      () => ctrl.saveRecurringKhataRule(
        id: _old?.id,
        title: _title.text.trim(),
        partyId: _needsParty ? _partyId : null,
        voucherType: _type,
        amount: total!,
        quantity: _byQuantity ? QtyMilli.tryParse(_qty.text) : null,
        unitRate: _byQuantity ? Money.tryParse(_rate.text.trim()) : null,
        unit: _unit.text.trim(),
        frequency: _frequency,
        nextRunDate: _next,
        endDate: _end,
        paymentMode: credit
            ? PaymentMode.credit
            : account?.accountType == AccountType.cash
                ? PaymentMode.cash
                : PaymentMode.bankTransfer,
        accountId: credit ? null : account?.id,
        narration: _note.text.trim(),
        category: _needsParty ? '' : _category,
        isActive: _old?.isActive ?? true,
      ),
      success: 'Recurring entry saved.',
    );
    if (!mounted) return;
    setState(() => _saving = false);
    if (ok) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    const types = [
      VoucherType.youGave,
      VoucherType.youGot,
      VoucherType.cashIn,
      VoucherType.cashOut,
    ];
    const number = TextInputType.numberWithOptions(decimal: true);
    final total = _total;

    return SheetBody(
      title: _old == null ? 'New recurring entry' : 'Edit recurring entry',
      children: [
        TextField(
          controller: _title,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(labelText: 'Name *', hintText: 'For example: Milk'),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final t in types)
              ChoiceChip(
                label: Text(t.label),
                selected: _type == t,
                onSelected: (_) => setState(() => _type = t),
              ),
          ],
        ),
        const SizedBox(height: 12),
        if (_needsParty) ...[
          PartyPickerField(partyId: _partyId, onChanged: (v) => setState(() => _partyId = v)),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            value: _onCredit,
            onChanged: (v) => setState(() => _onCredit = v),
            title: Text(
              _onCredit ? 'Goods or service, on credit' : 'Money, from the account below',
              style: const TextStyle(fontSize: 13),
            ),
          ),
        ],
        if (!_needsParty) ...[
          CategoryField(
            value: _category,
            isIncome: _type == VoucherType.cashIn,
            onChanged: (v) => setState(() => _category = v),
          ),
          const SizedBox(height: 12),
        ],
        if (!_needsParty || !_onCredit) ...[
          DropdownButtonFormField<String>(
            initialValue: ctrl.accounts.any((a) => a.id == _accountId)
                ? _accountId
                : ctrl.accounts.firstOrNull?.id,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Cash or bank account'),
            items: [
              for (final a in ctrl.accounts)
                DropdownMenuItem(
                  value: a.id,
                  child: Text(a.name, overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: (v) => setState(() => _accountId = v),
          ),
          const SizedBox(height: 8),
        ],
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          value: _byQuantity,
          onChanged: (v) => setState(() => _byQuantity = v),
          title: const Text('Quantity × rate', style: TextStyle(fontSize: 13)),
        ),
        if (_byQuantity)
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _qty,
                  keyboardType: number,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(labelText: 'Quantity'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _unit,
                  decoration: const InputDecoration(labelText: 'Unit'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _rate,
                  keyboardType: number,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(labelText: 'Rate'),
                ),
              ),
            ],
          )
        else
          TextField(
            controller: _amount,
            keyboardType: number,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              labelText: 'Amount *',
              prefixText: '${ctrl.profile.currencySymbol} ',
            ),
          ),
        if (_byQuantity && total != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              'Each entry: ${ctrl.formatMoney(total)}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        const SizedBox(height: 12),
        SizedBox(
          width: double.infinity,
          child: SegmentedButton<String>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: 'daily', label: Text('Daily')),
              ButtonSegment(value: 'weekly', label: Text('Weekly')),
              ButtonSegment(value: 'monthly', label: Text('Monthly')),
            ],
            selected: {_frequency},
            onSelectionChanged: (s) => setState(() => _frequency = s.first),
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: DateButton(
                label: _old == null ? 'First entry' : 'Next entry',
                date: _next,
                onPicked: (d) => setState(() => _next = d),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: DateButton(
                label: 'Ends (optional)',
                date: _end,
                onPicked: (d) => setState(() => _end = d),
                onCleared: () => setState(() => _end = null),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _note,
          decoration: const InputDecoration(labelText: 'Note'),
        ),
        const SizedBox(height: 16),
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            onPressed: _saving ? null : () => _save(ctrl),
            child: const Text('Save'),
          ),
        ),
      ],
    );
  }
}
