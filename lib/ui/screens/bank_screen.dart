import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/constants/accounting_constants.dart';
import '../../core/models/bank.dart';
import '../../core/models/money.dart';
import '../../core/models/report_table.dart';
import '../../core/services/bank_statement.dart';
import '../../core/services/csv.dart';
import '../../core/state/ledger_controller.dart';
import '../../core/utils/date_helpers.dart';
import '../sheets/entry_detail_sheet.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';
import '../widgets/form_fields.dart';
import '../widgets/page_frame.dart';
import '../widgets/party_picker.dart';
import '../widgets/report_view.dart';
import '../widgets/sheet_parts.dart';

enum _Show {
  open('To do'),
  matched('Matched'),
  books('Only in the books');

  final String label;
  const _Show(this.label);
}

/// The statement of the bank next to the books: import it, match it, see what is missing on each side.
class BankScreen extends StatefulWidget {
  const BankScreen({super.key});

  /// Replaceable in tests.
  static Future<Uint8List?> Function() pick = _pick;

  static Future<Uint8List?> _pick() async {
    final file = await FilePicker.pickFile(type: FileType.custom, allowedExtensions: const ['xlsx', 'csv', 'txt']);
    return file == null ? null : await file.readAsBytes();
  }

  @override
  State<BankScreen> createState() => _BankScreenState();
}

class _BankScreenState extends State<BankScreen> {
  String? _account;
  _Show _show = _Show.open;
  DateTime? _day;
  int _shown = 50;

  Future<void> _import() async {
    final ctrl = LedgerScope.of(context);
    List<List<String>>? rows;
    await runWithFeedback(context, () async {
      final bytes = await BankScreen.pick();
      if (bytes == null) return;
      rows = Csv.readAny(bytes);
      if (rows!.length < 2) {
        rows = null;
        throw const FormatException('This file has no statement in it.');
      }
    });
    if (rows == null || !mounted) return;
    final lines = await openPage<List<BankLine>>(context, StatementImportScreen(rows!));
    if (lines == null || !mounted) return;
    await runWithFeedback(context, () async {
      final done = await ctrl.importBankLines(_account!, lines);
      final matched = await ctrl.autoMatchBankLines(_account!);
      return [
        '${done.added} new lines',
        if (done.known > 0) '${done.known} were here already',
        if (matched > 0) '$matched matched',
      ].join(', ');
    });
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final c = context.colors;
    final banks = [for (final a in ctrl.accounts) if (a.accountType != AccountType.cash) a];
    // The one that has statements already, most of the time the only one.
    _account ??= (banks.where((a) => ctrl.bankLines(a.id).isNotEmpty).firstOrNull ?? banks.firstOrNull ?? ctrl.accounts.firstOrNull)?.id;
    final id = _account;
    if (id == null) {
      return const PageFrame(title: 'Bank statements', children: [
        EmptyStateView(icon: LucideIcons.landmark, title: 'No bank account', description: 'Add one under Cashbook first.'),
      ]);
    }
    final lines = ctrl.bankLines(id);
    final open = [for (final l in lines) if (!l.isMatched && !l.isIgnored) l];
    final matched = [for (final l in lines) if (l.isMatched || l.isIgnored) l];
    final suggestions = ctrl.bankSuggestions(id);
    final sure = suggestions.values.where((s) => s.isSure && s.entry != null).length;
    final firstDay = lines.isEmpty ? null : lines.last.day;
    final onlyBooks = firstDay == null
        ? const <BankMatch>[]
        : [for (final m in ctrl.unmatchedMovements(id).reversed) if (!m.day.isBefore(firstDay)) m];
    final day = _day ?? lines.firstOrNull?.day ?? DateTime.now();
    final position = lines.isEmpty ? null : ctrl.bankPosition(id, day);

    return PageFrame(
      title: 'Bank statements',
      actions: [
        if (lines.isNotEmpty && ctrl.canDelete)
          PopupMenuButton<String>(
            tooltip: 'More',
            onSelected: (v) => v == 'undo'
                ? runWithFeedback(context, () => ctrl.undoLastBankImport(id), success: 'The last statement is out again.')
                : showSmrtSheet<void>(context: context, builder: (_) => const _RulesSheet()),
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'undo', child: Text('Take the last statement out')),
              PopupMenuItem(value: 'rules', child: Text('What it remembers')),
            ],
          ),
      ],
      children: [
        FieldRow(minWidth: 220, children: [
          MoneyAccountField(
            value: id,
            onChanged: (v) => setState(() {
              _account = v;
              _day = null;
              _shown = 50;
            }),
          ),
          if (ctrl.canCreate)
            SizedBox(
              height: 50,
              child: FilledButton.icon(
                onPressed: _import,
                icon: const Icon(LucideIcons.fileUp, size: 16),
                label: const Text('Import a statement'),
              ),
            ),
        ]),
        const SizedBox(height: 14),
        if (position == null)
          const EmptyStateView(
            icon: LucideIcons.landmark,
            title: 'No statement yet',
            description: 'Download the statement from your bank’s website or app as Excel or CSV and import it here. '
                'It stays in your file.',
          )
        else ...[
          _PositionCard(position, onDay: (d) => setState(() => _day = d)),
          const SizedBox(height: 14),
          if (sure > 0 && ctrl.canEdit) ...[
            SmrtSurface(
              color: c.brassSoft,
              padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
              child: Row(
                children: [
                  Expanded(child: Text(sure == 1 ? '1 line surely fits an entry.' : '$sure lines surely fit an entry.')),
                  FilledButton(
                    onPressed: () => runWithFeedback(context, () async => '${await ctrl.autoMatchBankLines(id)} matched.'),
                    child: const Text('Match'),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
          ],
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final s in _Show.values)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      label: Text('${s.label} (${switch (s) {
                        _Show.open => open.length,
                        _Show.matched => matched.length,
                        _Show.books => onlyBooks.length,
                      }})'),
                      selected: s == _show,
                      onSelected: (_) => setState(() {
                        _show = s;
                        _shown = 50;
                      }),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          if (_show == _Show.books)
            _books(ctrl, onlyBooks)
          else
            _lines(ctrl, _show == _Show.open ? open : matched, suggestions),
        ],
      ],
    );
  }

  Widget _more(int length) => length <= _shown
      ? const SizedBox.shrink()
      : TextButton(
          onPressed: () => setState(() => _shown += 100),
          child: Text('Show more (${length - _shown} left)'),
        );

  Widget _amount(LedgerController ctrl, Money m) => Text(
        '${m.isNegative ? '−' : '+'} ${ctrl.formatMoney(m.abs())}',
        style: SmrtTheme.numeric(size: 14, color: m.isNegative ? context.colors.debit : context.colors.credit),
      );

  Widget _books(LedgerController ctrl, List<BankMatch> list) => list.isEmpty
      ? const EmptyStateView(
          icon: LucideIcons.check,
          title: 'Nothing',
          description: 'Every entry since the first statement is on a statement.',
        )
      : SmrtSurface(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            children: [
              for (final m in list.take(_shown))
                ListTile(
                  title: Text(m.about.isEmpty ? m.voucherNo : m.about, maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text([DateHelpers.shortDate.format(m.day), m.voucherNo, if (m.reference.isNotEmpty) m.reference].join(' · ')),
                  trailing: _amount(ctrl, m.amount),
                  onTap: () {
                    final e = ctrl.getEntryById(m.voucherId);
                    if (e != null) openEntry(context, e);
                  },
                ),
              _more(list.length),
            ],
          ),
        );

  Widget _lines(LedgerController ctrl, List<BankLine> list, Map<String, BankSuggestion> suggestions) {
    final c = context.colors;
    if (list.isEmpty) {
      return EmptyStateView(
        icon: LucideIcons.check,
        title: _show == _Show.open ? 'All done' : 'Nothing matched yet',
        description: _show == _Show.open ? 'Every line of the statement is in the books.' : 'Match lines under "To do".',
      );
    }
    return SmrtSurface(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        children: [
          for (final l in list.take(_shown))
            ListTile(
              title: Text(l.description.isEmpty ? l.reference : l.description, maxLines: 2, overflow: TextOverflow.ellipsis),
              subtitle: Text(
                [
                  DateHelpers.shortDate.format(l.day),
                  if (l.isIgnored)
                    'left out'
                  else if (l.isMatched)
                    'is ${l.matches.map((m) => m.voucherNo).join(', ')}'
                  else if (suggestions[l.id]?.entry case final e?)
                    'maybe ${e.voucherNo}${e.about.isEmpty ? '' : ', ${e.about}'}'
                  else if (suggestions[l.id]?.partyId case final p?)
                    'maybe ${ctrl.getPartySummary(p)?.party.name ?? ''}'
                  else if ((suggestions[l.id]?.category ?? '').isNotEmpty)
                    'maybe ${suggestions[l.id]!.category}',
                ].join(' · '),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: l.isMatched ? c.credit : c.inkSecondary),
              ),
              trailing: _amount(ctrl, l.amount),
              onTap: !ctrl.canEdit
                  ? null
                  : () => showSmrtSheet<void>(
                        context: context,
                        builder: (_) => BankLineSheet(line: l, accountId: _account!, suggestion: suggestions[l.id]),
                      ),
            ),
          _more(list.length),
        ],
      ),
    );
  }
}

class _PositionCard extends StatelessWidget {
  final BankPosition p;
  final ValueChanged<DateTime> onDay;
  const _PositionCard(this.p, {required this.onDay});

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final c = context.colors;
    final diff = p.difference;
    final rows = <(String, Money)>[
      ('Balance in the books', p.books),
      if (!p.moneyInNotAtBank.isZero) ('Less: came in, not at the bank yet', -p.moneyInNotAtBank),
      if (!p.moneyOutNotAtBank.isZero) ('Add: paid, not taken by the bank yet', p.moneyOutNotAtBank),
      if (!p.notInBooks.isZero) ('On the statement, not in the books', p.notInBooks),
      ('The bank should have', p.expected),
      if (p.bank != null) ('The statement says', p.bank!),
    ];
    return SmrtSurface(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          Row(
            children: [
              SizedBox(width: 170, child: DateButton(label: 'As on', date: p.day, onPicked: onDay)),
              const Spacer(),
              ReportExportButton(ReportTable(
                title: 'Bank reconciliation',
                about: 'As on ${DateHelpers.shortDate.format(p.day)}',
                columns: const [ReportColumn('', flex: 2.4), ReportColumn('Amount', kind: ColumnKind.money)],
                rows: [for (final (name, m) in rows) [name, m]],
                totals: diff == null ? null : ['Difference', diff],
              )),
            ],
          ),
          const SizedBox(height: 10),
          for (final (name, m) in rows) AmountRow(name, ctrl.formatMoney(m)),
          const Divider(height: 18),
          if (diff == null)
            const SheetNote('This statement has no balances, so there is nothing to compare with.')
          else
            AmountRow(
              diff.isZero ? 'It agrees' : 'Not explained',
              ctrl.formatMoney(diff),
              strong: true,
              color: diff.isZero ? c.credit : c.debit,
            ),
        ],
      ),
    );
  }
}

/// What to do with one line of the statement.
class BankLineSheet extends StatefulWidget {
  final BankLine line;
  final String accountId;
  final BankSuggestion? suggestion;
  const BankLineSheet({super.key, required this.line, required this.accountId, this.suggestion});

  @override
  State<BankLineSheet> createState() => _BankLineSheetState();
}

class _BankLineSheetState extends State<BankLineSheet> {
  late String _how = widget.suggestion?.entry != null
      ? 'match'
      : widget.suggestion?.partyId != null
          ? 'party'
          : 'category';
  late final Set<String> _chosen = {?widget.suggestion?.entry?.voucherId};
  late String? _party = widget.suggestion?.partyId;
  late String _category = (widget.suggestion?.category ?? '').isEmpty ? 'General' : widget.suggestion!.category;
  String? _other;
  final _search = TextEditingController();
  final _note = TextEditingController();
  late final _words = TextEditingController(text: _usualWords(widget.line.description));
  bool _remember = false, _saving = false;

  /// The words of the line without numbers and codes, which change every time.
  static String _usualWords(String s) => s
      .split(RegExp(r'[^A-Za-z&]+'))
      .where((w) => w.length > 2 && !const {'UPI', 'NEFT', 'IMPS', 'RTGS', 'ACH', 'POS', 'THE'}.contains(w.toUpperCase()))
      .take(2)
      .join(' ');

  @override
  void dispose() {
    _search.dispose();
    _note.dispose();
    _words.dispose();
    super.dispose();
  }

  Future<void> _do(Future<dynamic> Function() action, String success) async {
    setState(() => _saving = true);
    final ok = await runWithFeedback(context, action, success: success);
    if (!mounted) return;
    ok ? Navigator.of(context).pop() : setState(() => _saving = false);
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final c = context.colors;
    final l = widget.line;
    final into = l.amount.isPositive;
    final about = [
      DateHelpers.shortDate.format(l.day),
      if (l.reference.isNotEmpty) l.reference,
      '${into ? 'came in' : 'went out'}: ${ctrl.formatMoney(l.amount.abs())}',
    ].join(' · ');

    if (l.isMatched || l.isIgnored) {
      return SheetBody(
        title: l.description,
        subtitle: about,
        children: [
          for (final m in l.matches)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text('${m.voucherNo} · ${m.about}'),
              subtitle: Text(DateHelpers.shortDate.format(m.day)),
              trailing: Text(ctrl.formatMoney(m.amount.abs()), style: SmrtTheme.numeric(size: 14)),
              onTap: () {
                final e = ctrl.getEntryById(m.voucherId);
                if (e != null) openEntry(context, e);
              },
            ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton(
              onPressed: _saving
                  ? null
                  : () => _do(
                        () => l.isIgnored ? ctrl.ignoreBankLine(l.id, ignored: false) : ctrl.unmatchBankLine(l.id),
                        'The line is open again.',
                      ),
              child: Text(l.isIgnored ? 'Do not leave it out' : 'Take the match off'),
            ),
          ),
        ],
      );
    }

    // Everything that moved money the same way, the best fits first.
    final q = _search.text.trim().toLowerCase();
    final free = [
      for (final m in ctrl.unmatchedMovements(widget.accountId))
        if (q.isEmpty || '${m.about} ${m.voucherNo} ${m.reference} ${m.amount.toInputString()}'.toLowerCase().contains(q)) m,
    ]..sort((a, b) {
        int score(BankMatch m) =>
            (_chosen.contains(m.voucherId) ? -10000 : 0) +
            (m.amount == l.amount ? -5000 : 0) +
            (m.amount.isPositive == into ? 0 : 2000) +
            m.day.difference(l.day).inDays.abs().clamp(0, 1500);
        return score(a).compareTo(score(b));
      });
    final sum = [
      for (final m in ctrl.unmatchedMovements(widget.accountId)) if (_chosen.contains(m.voucherId)) m.amount,
    ].fold(Money.zero, (t, m) => t + m);

    return SheetBody(
      title: l.description.isEmpty ? 'Line of the statement' : l.description,
      subtitle: about,
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final (v, label) in [
              ('match', 'Is in the books'),
              ('party', into ? 'From a party' : 'To a party'),
              ('category', into ? 'Other income' : 'Expense'),
              ('own', 'Between our accounts'),
            ])
              ChoiceChip(label: Text(label), selected: _how == v, onSelected: (_) => setState(() => _how = v)),
          ],
        ),
        const SizedBox(height: 12),
        if (_how == 'match') ...[
          TextField(
            controller: _search,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              hintText: 'Name, number or amount',
              prefixIcon: Icon(LucideIcons.search, size: 16),
              isDense: true,
            ),
          ),
          const SizedBox(height: 6),
          if (free.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text('No open entry on this account.', style: Theme.of(context).textTheme.bodySmall),
            ),
          for (final m in free.take(8))
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              controlAffinity: ListTileControlAffinity.leading,
              value: _chosen.contains(m.voucherId),
              onChanged: (v) => setState(() => v! ? _chosen.add(m.voucherId) : _chosen.remove(m.voucherId)),
              title: Text(m.about.isEmpty ? m.voucherNo : m.about, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text('${m.voucherNo} · ${DateHelpers.shortDate.format(m.day)}'),
              secondary: Text(
                '${m.amount.isNegative ? '−' : '+'} ${ctrl.formatMoney(m.amount.abs())}',
                style: SmrtTheme.numeric(size: 13, color: m.amount.isNegative ? c.debit : c.credit),
              ),
            ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: _saving || _chosen.isEmpty || sum != l.amount
                  ? null
                  : () => _do(() => ctrl.matchBankLine(l.id, _chosen.toList()), 'Matched.'),
              child: Text(
                _chosen.isEmpty || sum == l.amount ? 'Match' : 'Chosen: ${ctrl.formatMoney(sum.abs())}',
              ),
            ),
          ),
        ] else ...[
          if (_how == 'party') PartyPickerField(partyId: _party, onChanged: (v) => setState(() => _party = v)),
          if (_how == 'category')
            CategoryField(value: _category, isIncome: into, onChanged: (v) => setState(() => _category = v)),
          if (_how == 'own')
            MoneyAccountField(
              value: _other,
              except: widget.accountId,
              label: into ? 'It came from' : 'It went to',
              onChanged: (v) => setState(() => _other = v),
            ),
          const SizedBox(height: 10),
          TextField(
            controller: _note,
            decoration: const InputDecoration(labelText: 'Note', helperText: 'Empty: the text of the bank'),
          ),
          if (_how != 'own') ...[
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: _remember,
              onChanged: (v) => setState(() => _remember = v ?? false),
              title: const Text('Suggest this again for lines like it'),
            ),
            if (_remember)
              TextField(controller: _words, decoration: const InputDecoration(labelText: 'Lines with the words')),
          ],
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: _saving || (_how == 'party' && _party == null) || (_how == 'own' && _other == null)
                  ? null
                  : () => _do(
                        () => ctrl.entryFromBankLine(
                          l.id,
                          partyId: _how == 'party' ? _party : null,
                          category: _how == 'category' ? _category : '',
                          otherAccountId: _how == 'own' ? _other : null,
                          narration: _note.text,
                          remember: _remember && _how != 'own' ? _words.text : '',
                        ),
                        'Entered and matched.',
                      ),
              child: Text('Enter ${ctrl.formatMoney(l.amount.abs())}'),
            ),
          ),
        ],
        const SizedBox(height: 4),
        Center(
          child: TextButton(
            onPressed: _saving ? null : () => _do(() => ctrl.ignoreBankLine(l.id), 'Left out.'),
            child: const Text('Leave this line out'),
          ),
        ),
      ],
    );
  }
}

class _RulesSheet extends StatelessWidget {
  const _RulesSheet();

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final rules = ctrl.bankRules;
    return SheetBody(
      title: 'What it remembers',
      subtitle: 'Lines with these words get the same suggestion.',
      children: [
        if (rules.isEmpty)
          const SheetNote('Nothing yet. Tick "Suggest this again" when you enter a line.'),
        for (final r in rules)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(r.words),
            subtitle: Text([
              r.isDeposit ? 'Money in' : 'Money out',
              r.partyId != null ? ctrl.getPartySummary(r.partyId!)?.party.name ?? '' : r.category,
            ].join(' · ')),
            trailing: IconButton(
              tooltip: 'Forget ${r.words}',
              onPressed: () => runWithFeedback(context, () => ctrl.deleteBankRule(r.id)),
              icon: const Icon(LucideIcons.x, size: 16),
            ),
          ),
      ],
    );
  }
}

/// Shows what was found in a statement file before it goes into the books.
class StatementImportScreen extends StatefulWidget {
  final List<List<String>> rows;
  const StatementImportScreen(this.rows, {super.key});

  @override
  State<StatementImportScreen> createState() => _StatementImportScreenState();
}

class _StatementImportScreenState extends State<StatementImportScreen> {
  late final _found = BankStatementReader.findTable(widget.rows);
  late int _head = _found?.row ?? 0;
  late Map<BankColumn, int> _columns = {...?_found?.columns};
  bool _swap = false;

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final head = widget.rows[_head];
    final ready = _columns.containsKey(BankColumn.date) &&
        (_columns.containsKey(BankColumn.amount) ||
            _columns.containsKey(BankColumn.out) ||
            _columns.containsKey(BankColumn.into));
    final read = ready
        ? BankStatementReader.read(widget.rows.skip(_head + 1).toList(), _columns)
        : const BankStatement([], []);
    final lines = [
      for (final l in read.lines)
        _swap
            ? BankLine(id: '', day: l.day, description: l.description, reference: l.reference, amount: -l.amount, balance: l.balance)
            : l,
    ];
    Money sum(bool into) =>
        lines.where((l) => l.amount.isPositive == into).fold(Money.zero, (t, l) => t + l.amount.abs());
    return PageFrame(
      title: 'Check the statement',
      bottom: FilledButton(
        onPressed: lines.isEmpty ? null : () => Navigator.of(context).pop(lines),
        child: Text(lines.isEmpty ? 'Nothing to import' : 'Import ${lines.length} lines'),
      ),
      children: [
        if (!ready)
          const SheetNote('The columns were not recognised. Say below which column has the date and the amount.', warning: true)
        else
          SheetNote(
            '${lines.length} lines from ${lines.isEmpty ? '–' : DateHelpers.shortDate.format(lines.first.day)} to '
            '${lines.isEmpty ? '–' : DateHelpers.shortDate.format(lines.last.day)}. '
            'In: ${ctrl.formatMoney(sum(true))}, out: ${ctrl.formatMoney(sum(false))}.',
          ),
        for (final p in read.problems.take(5)) ...[const SizedBox(height: 6), SheetNote(p, warning: true)],
        MoreOptions(
          title: 'Which column is what?',
          initiallyOpen: !ready,
          children: [
            const SizedBox(height: 4),
            DropdownButtonFormField<int>(
              initialValue: _head,
              isExpanded: true,
              menuMaxHeight: 360,
              decoration: const InputDecoration(labelText: 'The row with the column names'),
              items: [
                for (var i = 0; i < widget.rows.length && i < 60; i++)
                  DropdownMenuItem(
                    value: i,
                    child: Text(
                      '${i + 1}: ${widget.rows[i].where((x) => x.trim().isNotEmpty).join(' | ')}',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: (v) => setState(() {
                _head = v ?? _head;
                _columns = BankStatementReader.guess(widget.rows[_head]);
              }),
            ),
            const SizedBox(height: 10),
            FieldRow(minWidth: 170, children: [
              for (final col in BankColumn.values)
                DropdownButtonFormField<int>(
                  key: ValueKey('$col$_head${_columns[col]}'),
                  initialValue: _columns[col] ?? -1,
                  isExpanded: true,
                  decoration: InputDecoration(labelText: col.label),
                  items: [
                    const DropdownMenuItem(value: -1, child: Text('Not in the file')),
                    for (var i = 0; i < head.length; i++)
                      DropdownMenuItem(
                        value: i,
                        child: Text(head[i].trim().isEmpty ? 'Column ${i + 1}' : head[i], overflow: TextOverflow.ellipsis),
                      ),
                  ],
                  onChanged: (v) => setState(() => v == null || v < 0 ? _columns.remove(col) : _columns[col] = v),
                ),
            ]),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              value: _swap,
              onChanged: (v) => setState(() => _swap = v),
              title: const Text('Money in and money out are the wrong way round'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (lines.isNotEmpty)
          ReportTableView(ReportTable(
            title: 'Statement',
            columns: const [
              ReportColumn('Date', kind: ColumnKind.date), ReportColumn('Details', flex: 2.2), ReportColumn('Reference'),
              ReportColumn('Out', kind: ColumnKind.money), ReportColumn('In', kind: ColumnKind.money),
              ReportColumn('Balance', kind: ColumnKind.money), //
            ],
            rows: [
              for (final l in lines)
                [
                  l.day, l.description, l.reference, l.amount.isNegative ? l.amount.abs() : null,
                  l.amount.isPositive ? l.amount : null, l.balance, //
                ],
            ],
          )),
      ],
    );
  }
}
