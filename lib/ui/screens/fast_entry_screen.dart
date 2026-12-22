import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:uuid/uuid.dart';

import '../../core/constants/accounting_constants.dart';
import '../../core/models/money.dart';
import '../../core/state/ledger_controller.dart';
import '../../core/utils/date_helpers.dart';
import '../../core/utils/typed_date.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';
import '../widgets/page_frame.dart';
import '../widgets/sheet_parts.dart';

enum _Kind {
  gave('G', 'You gave', VoucherType.youGave),
  got('R', 'You got', VoucherType.youGot),
  expense('E', 'Expense', VoucherType.cashOut),
  income('I', 'Income', VoucherType.cashIn);

  final String letter;
  final String label;
  final VoucherType type;
  const _Kind(this.letter, this.label, this.type);

  bool get hasParty => this == gave || this == got;
}

enum _How {
  cash('C', 'Cash', PaymentMode.cash),
  upi('U', 'UPI', PaymentMode.upi),
  bank('B', 'Bank', PaymentMode.bankTransfer),
  goods('K', 'Goods', PaymentMode.credit);

  final String letter;
  final String label;
  final PaymentMode mode;
  const _How(this.letter, this.label, this.mode);
}

typedef _Done = ({String id, DateTime day, _Kind kind, String name, Money amount, _How how, String note});

/// A day's paper slips typed in one after the other, without touching the mouse: Enter goes to the
/// next box, and Enter in the last one saves the line.
class FastEntryScreen extends StatefulWidget {
  const FastEntryScreen({super.key});

  @override
  State<FastEntryScreen> createState() => _FastEntryScreenState();
}

class _FastEntryScreenState extends State<FastEntryScreen> {
  final _day = TextEditingController();
  final _kind = TextEditingController(text: _Kind.gave.letter);
  final _name = TextEditingController();
  final _amount = TextEditingController();
  final _how = TextEditingController(text: _How.goods.letter);
  final _note = TextEditingController();
  final _nodes = List.generate(6, (_) => FocusNode());
  final List<_Done> _done = [];
  String _key = const Uuid().v4();
  bool _saving = false;
  String? _problem;

  @override
  void initState() {
    super.initState();
    for (final (i, c) in [_day, _kind, _name, _amount, _how, _note].indexed) {
      _nodes[i].addListener(() {
        if (_nodes[i].hasFocus) c.selection = TextSelection(baseOffset: 0, extentOffset: c.text.length);
      });
    }
  }

  @override
  void dispose() {
    for (final c in [_day, _kind, _name, _amount, _how, _note]) {
      c.dispose();
    }
    for (final n in _nodes) {
      n.dispose();
    }
    super.dispose();
  }

  _Kind? get _theKind => _Kind.values.where((k) => k.letter == _kind.text.trim().toUpperCase()).firstOrNull;
  _How? get _theHow => _How.values.where((k) => k.letter == _how.text.trim().toUpperCase()).firstOrNull;
  DateTime? get _theDay => readTypedDate(_day.text, DateTime.now());

  bool get _isTyping => _name.text.isNotEmpty || _amount.text.isNotEmpty || _note.text.isNotEmpty;

  List<String> _names(LedgerController ctrl) => _theKind?.hasParty ?? true
      ? [for (final s in ctrl.parties) s.party.name]
      : ['General', ...ctrl.categoryNames(isIncome: _theKind == _Kind.income)];

  /// The one name the typed text stands for: the same name, or the only one that has it.
  String? _nameFor(LedgerController ctrl) {
    final typed = _name.text.trim().toLowerCase();
    if (typed.isEmpty) return null;
    final names = _names(ctrl);
    final same = [for (final n in names) if (n.toLowerCase() == typed) n];
    if (same.isNotEmpty) return same.length == 1 ? same.single : null;
    final some = {for (final n in names) if (n.toLowerCase().contains(typed)) n};
    return some.length == 1 ? some.single : null;
  }

  Future<void> _save(LedgerController ctrl) async {
    if (_saving) return;
    final kind = _theKind, how = _theHow, day = _theDay, amount = Money.tryParse(_amount.text);
    void stop(int box, String why) {
      setState(() => _problem = why);
      _nodes[box].requestFocus();
    }

    if (day == null) return stop(0, 'This is not a date. Type 5, 5/4 or 5/4/26.');
    if (kind == null) return stop(1, 'Type G, R, E or I.');
    if (amount == null || !amount.isPositive) return stop(3, 'Type the amount.');
    if (how == null || (how == _How.goods && !kind.hasParty)) return stop(4, 'Type C, U or B.');
    var name = _nameFor(ctrl);
    final typed = _name.text.trim();
    if (kind.hasParty) {
      if (typed.isEmpty) return stop(2, 'Who is it?');
      if (name == null && _names(ctrl).any((n) => n.toLowerCase().contains(typed.toLowerCase()))) {
        return stop(2, 'More than one party matches "$typed". Type more of the name.');
      }
    } else if (typed.isNotEmpty && name == null) {
      return stop(2, 'There is no category "$typed".');
    }
    if (kind.hasParty && name == null) {
      final add = await confirmAction(context, title: 'Add $typed?', message: 'There is no party with this name yet.', action: 'Add');
      if (!add || !mounted) return _nodes[2].requestFocus();
    }

    setState(() {
      _saving = true;
      _problem = null;
    });
    try {
      String? party;
      if (kind.hasParty) {
        party = ctrl.parties.where((s) => s.party.name == name).firstOrNull?.party.id ??
            await ctrl.saveParty(name: typed);
      }
      final id = await ctrl.addLedgerEntry(
        voucherType: kind.type,
        amount: amount,
        entryDate: _withTime(day),
        partyId: party,
        paymentMode: how.mode,
        category: kind.hasParty ? 'General' : name ?? 'General',
        narration: _note.text.trim(),
        idempotencyKey: _key,
      );
      if (!mounted) return;
      _done.add((id: id, day: day, kind: kind, name: name ?? (typed.isEmpty ? 'General' : typed), amount: amount, how: how, note: _note.text.trim()));
      _key = const Uuid().v4();
      _name.clear();
      _amount.clear();
      _note.clear();
      _nodes[1].requestFocus();
    } catch (e) {
      _problem = '$e';
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// Today's lines keep the order they were typed in.
  DateTime _withTime(DateTime day) {
    final now = DateTime.now();
    return DateTime(day.year, day.month, day.day, now.hour, now.minute, now.second, now.millisecond);
  }

  Future<void> _undo(LedgerController ctrl, _Done d) async {
    if (await runWithFeedback(context, () => ctrl.deleteLedgerEntry(d.id), success: 'Moved to the Recycle Bin.') && mounted) {
      setState(() => _done.remove(d));
    }
  }

  Widget _box(int i, TextEditingController c, String label, {String? helper, bool bad = false, bool number = false, List<TextInputFormatter>? formatters, VoidCallback? onEnter}) =>
      TextField(
        controller: c,
        focusNode: _nodes[i],
        autofocus: i == 0,
        keyboardType: number ? const TextInputType.numberWithOptions(decimal: true) : null,
        inputFormatters: formatters,
        textCapitalization: i == 5 ? TextCapitalization.sentences : TextCapitalization.none,
        textInputAction: i == 5 ? TextInputAction.done : TextInputAction.next,
        onChanged: (_) => setState(() => _problem = null),
        onEditingComplete: onEnter ?? () => _nodes[i + 1].requestFocus(),
        decoration: InputDecoration(
          labelText: label,
          isDense: true,
          helperText: helper ?? ' ',
          helperMaxLines: 1,
          helperStyle: bad ? TextStyle(color: context.colors.debit) : null,
        ),
      );

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final c = context.colors;
    final day = _theDay, kind = _theKind, how = _theHow;
    if (!ctrl.canCreate) {
      return const PageFrame(title: 'Many entries', children: [RestrictedView(what: 'New entries are')]);
    }
    final letter = [LengthLimitingTextInputFormatter(1)];
    final who = _nameFor(ctrl);

    final boxes = [
      _box(0, _day, 'Day', helper: day == null ? 'Not a date' : (day.year == DateTime.now().year ? DateHelpers.compactDate : DateHelpers.shortDate).format(day), bad: day == null),
      _box(1, _kind, 'Kind', helper: kind?.label ?? 'G, R, E or I', bad: kind == null, formatters: letter, onEnter: () {
        if (kind != null) _how.text = kind == _Kind.gave ? _How.goods.letter : _How.cash.letter;
        _nodes[2].requestFocus();
      }),
      RawAutocomplete<String>(
        textEditingController: _name,
        focusNode: _nodes[2],
        optionsBuilder: (v) {
          final typed = v.text.trim().toLowerCase();
          return typed.isEmpty
              ? const Iterable<String>.empty()
              : _names(ctrl).where((n) => n.toLowerCase().contains(typed) && n.toLowerCase() != typed).take(8);
        },
        onSelected: (_) => _nodes[3].requestFocus(),
        fieldViewBuilder: (context, controller, node, submit) => _box(
          2,
          controller,
          kind?.hasParty ?? true ? 'Party' : 'Category',
          helper: who ?? (_name.text.trim().isEmpty || !(kind?.hasParty ?? true) ? null : 'Several, or new'),
          onEnter: () {
            submit();
            _nodes[3].requestFocus();
          },
        ),
        optionsViewBuilder: (context, choose, options) {
          final marked = AutocompleteHighlightedOption.of(context);
          return Align(
            alignment: Alignment.topLeft,
            child: Material(
              elevation: 6,
              color: c.surface,
              borderRadius: BorderRadius.circular(10),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 300, maxHeight: 280),
                child: ListView(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  shrinkWrap: true,
                  children: [
                    for (final (i, o) in options.indexed)
                      ListTile(dense: true, selected: i == marked, selectedTileColor: c.brandSoft, title: Text(o), onTap: () => choose(o)),
                  ],
                ),
              ),
            ),
          );
        },
      ),
      _box(3, _amount, 'Amount', number: true, helper: Money.tryParse(_amount.text)?.format()),
      _box(4, _how, 'How', helper: how?.label ?? 'C, U, B or K', bad: how == null, formatters: letter),
      _box(5, _note, 'Note', onEnter: () => _save(ctrl)),
    ];

    Money sum(_Kind k) => _done.where((d) => d.kind == k).fold(Money.zero, (t, d) => t + d.amount);
    return PageFrame(
      title: 'Many entries',
      subtitle: 'Enter goes to the next box and saves the line',
      hasUnsavedTyping: _isTyping,
      children: [
        LayoutBuilder(
          builder: (context, box) => box.maxWidth >= 760
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final (i, b) in boxes.indexed) ...[
                      if (i > 0) const SizedBox(width: 8),
                      Expanded(flex: const [13, 13, 23, 15, 11, 23][i], child: b),
                    ],
                  ],
                )
              : Column(
                  children: [
                    for (var i = 0; i < 6; i += 2)
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [Expanded(child: boxes[i]), const SizedBox(width: 8), Expanded(child: boxes[i + 1])],
                      ),
                  ],
                ),
        ),
        if (_problem != null) SheetNote(_problem!, warning: true, icon: LucideIcons.triangleAlert),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: Text(
                'Kind: G you gave, R you got, E expense, I income.  How: C cash, U UPI, B bank, K goods without money.',
                style: TextStyle(fontSize: 12, color: c.inkSecondary, height: 1.4),
              ),
            ),
            const SizedBox(width: 12),
            FilledButton.icon(
              onPressed: _saving ? null : () => _save(ctrl),
              icon: const Icon(LucideIcons.cornerDownLeft, size: 15),
              label: Text(_saving ? 'Saving…' : 'Add'),
            ),
          ],
        ),
        const SizedBox(height: 16),
        if (_done.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(
              [
                _done.length == 1 ? '1 entry' : '${_done.length} entries',
                for (final k in _Kind.values)
                  if (!sum(k).isZero) '${k.label} ${sum(k).format()}',
              ].join(' · '),
              style: Theme.of(context).textTheme.titleSmall,
            ),
          ),
        for (final d in _done.reversed)
          ListTile(
            key: ValueKey(d.id),
            contentPadding: EdgeInsets.zero,
            dense: true,
            leading: Text(DateHelpers.compactDate.format(d.day), style: SmrtTheme.mono(size: 11, color: c.inkSecondary)),
            title: Text(d.name),
            subtitle: Text([d.kind.label, d.how.label, if (d.note.isNotEmpty) d.note].join(' · ')),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(d.amount.format(), style: SmrtTheme.numeric(size: 14, color: d.kind == _Kind.gave || d.kind == _Kind.expense ? c.debit : c.credit)),
                if (ctrl.canDelete)
                  IconButton(tooltip: 'Take it out', onPressed: () => _undo(ctrl, d), icon: const Icon(LucideIcons.undo2, size: 16)),
              ],
            ),
          ),
      ],
    );
  }
}
