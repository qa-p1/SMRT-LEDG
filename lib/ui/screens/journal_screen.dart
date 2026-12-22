import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:uuid/uuid.dart';

import '../../core/constants/accounting_constants.dart';
import '../../core/models/books.dart';
import '../../core/models/ledger_entry.dart';
import '../../core/models/money.dart';
import '../../core/state/ledger_controller.dart';
import '../../core/utils/date_helpers.dart';
import '../sheets/entry_detail_sheet.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';
import '../widgets/form_fields.dart';
import '../widgets/page_frame.dart';
import '../widgets/party_picker.dart';
import '../widgets/sheet_parts.dart';

/// The entries whose lines were typed one by one.
class JournalScreen extends StatelessWidget {
  const JournalScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final entries = [for (final e in ctrl.queryEntries()) if (e.hasOwnLines && e.madeFor == null) e];
    void add() => openPage<void>(context, const JournalEditorScreen());
    return PageFrame(
      title: 'Journal entries',
      actions: [
        if (ctrl.canCreate)
          IconButton(tooltip: 'New entry', onPressed: add, icon: const Icon(LucideIcons.plus, size: 19)),
      ],
      children: [
        if (entries.isEmpty)
          EmptyStateView(
            icon: LucideIcons.squarePen,
            title: 'No journal entries yet',
            description: 'For what the other screens cannot do: set off two parties, pay several costs at once, '
                'correct an account, put money aside as a provision.',
            actionLabel: ctrl.canCreate ? 'New entry' : null,
            onAction: add,
          )
        else
          SmrtSurface(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              children: [
                for (final e in entries.take(300))
                  ListTile(
                    title: Text('${e.voucherNo} · ${e.voucherType.label}'),
                    subtitle: Text(
                      [DateHelpers.shortDate.format(e.entryDate), ?e.partyName, e.narration].where((t) => t.isNotEmpty).join(' · '),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: Text(ctrl.formatMoney(e.amount), style: SmrtTheme.numeric(size: 14)),
                    onTap: () => openEntry(context, e),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

class _Line {
  String? account;
  String? party;
  String? centre;
  final debit = TextEditingController();
  final credit = TextEditingController();
  final note = TextEditingController();

  _Line();
  _Line.of(EntryLine l) {
    account = l.accountId;
    party = l.partyId;
    centre = l.costCentreId;
    if (l.debit.isPositive) debit.text = l.debit.toInputString();
    if (l.credit.isPositive) credit.text = l.credit.toInputString();
    note.text = l.note;
  }

  void dispose() {
    debit.dispose();
    credit.dispose();
    note.dispose();
  }
}

/// A payment, receipt, contra or journal entry with its own lines.
class JournalEditorScreen extends StatefulWidget {
  final LedgerEntry? existing;
  const JournalEditorScreen({super.key, this.existing});

  @override
  State<JournalEditorScreen> createState() => _JournalEditorScreenState();
}

class _JournalEditorScreenState extends State<JournalEditorScreen> {
  static const _names = {
    VoucherType.journal: 'Journal',
    VoucherType.cashOut: 'Payment',
    VoucherType.cashIn: 'Receipt',
    VoucherType.contra: 'Contra',
  };

  final String _key = const Uuid().v4();
  late VoucherType _type = widget.existing?.voucherType ?? VoucherType.journal;
  late DateTime _date = widget.existing?.entryDate ?? DateTime.now();
  late final _note = TextEditingController(text: widget.existing?.narration ?? '');
  late final _ref = TextEditingController(text: widget.existing?.referenceNo ?? '');
  List<_Line>? _lines;
  bool _touched = false, _saving = false;

  @override
  void dispose() {
    _note.dispose();
    _ref.dispose();
    for (final l in _lines ?? const <_Line>[]) {
      l.dispose();
    }
    super.dispose();
  }

  void _changed() => setState(() => _touched = true);

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final c = context.colors;
    final lines = _lines ??= widget.existing == null
        ? [_Line(), _Line()]
        : [for (final l in ctrl.getEntryLines(widget.existing!.id)) _Line.of(l)];
    final dr = lines.fold(Money.zero, (t, l) => t + moneyIn(l.debit));
    final cr = lines.fold(Money.zero, (t, l) => t + moneyIn(l.credit));
    final missing = dr - cr;
    final controls = {
      for (final a in ctrl.chartOfAccounts)
        if (a.code == SystemAccountCodes.sundryDebtors || a.code == SystemAccountCodes.sundryCreditors) a.id,
    };

    Future<void> save() async {
      if (lines.any((l) => l.account == null && (moneyIn(l.debit).isPositive || moneyIn(l.credit).isPositive))) {
        return showSmrtSnack(context, 'Choose an account on every line.', isError: true);
      }
      setState(() => _saving = true);
      final ok = await runWithFeedback(
        context,
        () => ctrl.saveOwnLines(
          id: widget.existing?.id,
          type: _type,
          date: _date,
          narration: _note.text,
          referenceNo: _ref.text,
          tags: widget.existing?.tags ?? '',
          idempotencyKey: _key,
          lines: [
            for (final l in lines)
              if (l.account != null)
                EntryLine(
                  accountId: l.account!,
                  partyId: controls.contains(l.account) ? l.party : null,
                  debit: moneyIn(l.debit),
                  credit: moneyIn(l.credit),
                  note: l.note.text,
                  costCentreId: l.centre,
                ),
          ],
        ),
        success: 'Entry saved.',
      );
      if (!context.mounted) return;
      if (!ok) return setState(() => _saving = false);
      setState(() => _touched = false);
      WidgetsBinding.instance.addPostFrameCallback((_) => context.mounted ? Navigator.of(context).pop(true) : null);
    }

    return PageFrame(
      title: widget.existing == null ? 'New entry' : 'Change ${widget.existing!.voucherNo}',
      hasUnsavedTyping: _touched && !_saving,
      onSave: _saving || !missing.isZero || dr.isZero ? null : save,
      bottom: Row(
        children: [
          Expanded(
            child: Text(
              missing.isZero
                  ? 'Total ${ctrl.formatMoney(dr)}'
                  : '${ctrl.formatMoney(missing.abs())} missing on the ${missing.isNegative ? 'debit' : 'credit'} side',
              style: TextStyle(fontWeight: FontWeight.w600, color: missing.isZero ? c.inkPrimary : c.debit),
            ),
          ),
          const SizedBox(width: 10),
          FilledButton(
            onPressed: _saving || !missing.isZero || dr.isZero ? null : save,
            child: Text(_saving ? 'Saving…' : 'Save'),
          ),
        ],
      ),
      children: [
        if (widget.existing == null)
          Wrap(
            spacing: 6,
            children: [
              for (final MapEntry(key: t, value: name) in _names.entries)
                ChoiceChip(label: Text(name), selected: t == _type, onSelected: (_) => setState(() => _type = t)),
            ],
          ),
        const SizedBox(height: 12),
        FieldRow(children: [
          DateButton(
            label: 'Date',
            date: _date,
            onPicked: (d) {
              _date = d;
              _changed();
            },
          ),
          TextField(
            controller: _ref,
            onChanged: (_) => _changed(),
            decoration: const InputDecoration(labelText: 'Reference'),
          ),
        ]),
        const SizedBox(height: 14),
        for (final (i, l) in lines.indexed)
          Padding(
            key: ObjectKey(l),
            padding: const EdgeInsets.only(bottom: 10),
            child: SmrtSurface(
              padding: const EdgeInsets.fromLTRB(12, 12, 4, 12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      children: [
                        AnyAccountField(
                          value: l.account,
                          onChanged: (v) {
                            l.account = v;
                            _changed();
                          },
                        ),
                        if (controls.contains(l.account)) ...[
                          const SizedBox(height: 10),
                          PartyPickerField(
                            partyId: l.party,
                            onChanged: (v) {
                              l.party = v;
                              _changed();
                            },
                          ),
                        ],
                        const SizedBox(height: 10),
                        FieldRow(minWidth: 120, children: [
                          AmountField(
                            l.debit,
                            'Debit',
                            onChanged: (v) {
                              if (v.isNotEmpty) l.credit.clear();
                              _changed();
                            },
                          ),
                          AmountField(
                            l.credit,
                            'Credit',
                            onChanged: (v) {
                              if (v.isNotEmpty) l.debit.clear();
                              _changed();
                            },
                          ),
                        ]),
                        const SizedBox(height: 10),
                        FieldRow(minWidth: 200, children: [
                          TextField(
                            controller: l.note,
                            onChanged: (_) => _changed(),
                            decoration: const InputDecoration(labelText: 'About this line'),
                          ),
                          if (ctrl.costCentres.isNotEmpty)
                            CostCentreField(
                              value: l.centre,
                              onChanged: (v) {
                                l.centre = v;
                                _changed();
                              },
                            ),
                        ]),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Remove line ${i + 1}',
                    onPressed: lines.length <= 2
                        ? null
                        : () {
                            lines.remove(l);
                            WidgetsBinding.instance.addPostFrameCallback((_) => l.dispose());
                            _changed();
                          },
                    icon: const Icon(LucideIcons.x, size: 16),
                  ),
                ],
              ),
            ),
          ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () {
              final l = _Line();
              // The new line starts with what is missing.
              if (missing.isPositive) l.credit.text = missing.toInputString();
              if (missing.isNegative) l.debit.text = missing.abs().toInputString();
              lines.add(l);
              _changed();
            },
            icon: const Icon(LucideIcons.plus, size: 15),
            label: const Text('Add a line'),
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _note,
          maxLines: 2,
          minLines: 1,
          onChanged: (_) => _changed(),
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(labelText: 'What it is about'),
        ),
      ],
    );
  }
}
