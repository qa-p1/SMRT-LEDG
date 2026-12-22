import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/constants/accounting_constants.dart';
import '../../core/models/import_data.dart';
import '../../core/models/money.dart';
import '../../core/services/csv.dart';
import '../../core/services/item_import.dart';
import '../../core/services/table_import.dart';
import '../../core/services/tally_xml.dart';
import '../../core/state/ledger_controller.dart';
import '../../core/utils/date_helpers.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';
import '../widgets/page_frame.dart';
import '../widgets/sheet_parts.dart';
import 'transfer_screen.dart';

/// A chosen file, as rows or as Tally's masters and vouchers.
class ImportInput {
  final List<ChosenFile> files;

  /// Null for Tally.
  final List<List<String>>? rows;
  const ImportInput._(this.files, this.rows);

  bool get isTally => rows == null;

  static ImportInput read(ChosenFile f) {
    final b = f.bytes;
    if (b.length > 4 && b[0] == 0x25 && b[1] == 0x50 && b[2] == 0x44 && b[3] == 0x46) {
      throw const FormatException('This is a PDF. Export the same report as Excel or CSV in the other app, and choose that file.');
    }
    if (f.name.toLowerCase().endsWith('.$kVaultFileExtension')) {
      throw const FormatException('This is a SMRT Ledger file. Lock this one and open it from the first page.');
    }
    if (TallyReader.looksLikeTally(b)) {
      TallyReader.read([b]);
      return ImportInput._([f], null);
    }
    final rows = Csv.readAny(b);
    if (rows.length < 2 || rows.every((r) => r.length < 2)) throw const FormatException('This file has no list in it.');
    return ImportInput._([f], rows);
  }

  /// Tally exports masters and vouchers one after the other.
  ImportInput and(ChosenFile f) {
    if (!TallyReader.looksLikeTally(f.bytes)) throw const FormatException('Choose another XML file from Tally.');
    TallyReader.read([f.bytes]);
    return ImportInput._([...files, f], null);
  }

  String get hash => files.map((f) => f.hash).join('+');
  String get names => files.map((f) => f.name).join(', ');
}

/// Shows what a file holds and what will come of it, and saves it.
class ImportScreen extends StatefulWidget {
  final ImportInput input;
  const ImportScreen(this.input, {super.key});

  @override
  State<ImportScreen> createState() => _ImportScreenState();
}

class _ImportScreenState extends State<ImportScreen> {
  late ImportInput _input = widget.input;
  late int _head;
  late TableKind _kind;
  Map<ImportColumn, int> _columns = {};
  Map<ItemColumn, int> _itemColumns = {};
  PartyType _usual = PartyType.customer;
  bool _swapped = false;
  bool? _balancesOnly;
  String? _moneyAccount;
  DateTime? _openingDate;
  final _onlyParty = TextEditingController();
  bool _saving = false;
  ImportResult? _done;

  ImportData? _data;
  Object? _error;

  @override
  void initState() {
    super.initState();
    final rows = _input.rows;
    if (rows == null) return;
    final g = TableImport.find(rows);
    _head = g?.headerRow ?? 0;
    _kind = g?.kind ?? TableKind.parties;
    _guess();
  }

  void _guess() {
    final head = _input.rows![_head];
    _columns = TableImport.guess(head);
    _itemColumns = ItemImport.guess(head);
  }

  @override
  void dispose() {
    _onlyParty.dispose();
    super.dispose();
  }

  /// Reads again after a change of the settings.
  ImportData? _read(LedgerController ctrl) {
    if (_data != null || _error != null) return _data;
    try {
      if (_input.isTally) return _data = TallyReader.read([for (final f in _input.files) f.bytes]);
      final rows = _input.rows!.skip(_head + 1).toList();
      return _data = _kind == TableKind.items
          ? _items(ctrl, rows)
          : TableImport.read(rows, _columns, _kind, firstLine: _head + 2, usualType: _usual, onlyParty: _onlyParty.text, swapped: _swapped);
    } catch (e) {
      _error = e;
      return null;
    }
  }

  ImportData _items(LedgerController ctrl, List<List<String>> rows) {
    final rates = {for (final r in ctrl.gstRatesFor(DateTime.now())) r.bps};
    final plan = ItemImport.plan(rows, _itemColumns, [for (final s in ctrl.items) s.item], isGstRate: (r) => !ctrl.gstEnabled || rates.contains(r.bps));
    final there = plan.where((r) => r.item != null && !r.isNew).length;
    return ImportData(
      source: 'a list',
      items: [for (final r in plan) if (r.item != null && r.isNew) ImportItem(r.item!, stock: r.stock)],
      problems: [for (final r in plan) if (r.problem.isNotEmpty) 'Line ${r.line + _head}: ${r.problem}'],
      notes: [
        if (there > 0) '$there are in the app already and stay as they are. To change them from a list, use Items, "Import a list".',
        for (final r in plan) if (r.warning.isNotEmpty) 'Line ${r.line + _head}: ${r.warning}',
      ],
    );
  }

  void _change(VoidCallback f) => setState(() {
        f();
        _data = null;
        _error = null;
      });

  bool _isKhata(ImportData d) => d.entries.every((e) => e.kind == ImportEntryKind.gave || e.kind == ImportEntryKind.got);

  DateTime _opening(LedgerController ctrl, ImportData? d) {
    if (_openingDate != null) return _openingDate!;
    final days = [for (final e in d?.entries ?? const <ImportEntry>[]) e.date]..sort();
    if (!_input.isTally) return DateTime.now();
    final month = ctrl.profile.fyStartMonth;
    return DateHelpers.financialYearBounds(DateHelpers.financialYearForDate(days.firstOrNull ?? DateTime.now(), startMonth: month), startMonth: month).$1;
  }

  Future<void> _save(LedgerController ctrl, ImportData data) async {
    setState(() => _saving = true);
    // Lets the button show that it is working before a long import holds everything up.
    await Future<void>.delayed(const Duration(milliseconds: 60));
    if (!mounted) return;
    ImportResult? done;
    await runWithFeedback(context, () async {
      done = await ctrl.importData(
        data,
        ImportChoices(
          openingDate: _opening(ctrl, data),
          balancesOnly: _balancesOnly ?? _isKhata(data),
          moneyAccountId: _moneyAccount,
        ),
        fileName: _input.names,
        fileHash: _input.hash,
      );
    });
    if (mounted) {
      setState(() {
        _saving = false;
        _done = done;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    if (_done case final done?) return _result(ctrl, done);
    final data = _read(ctrl);
    final before = ctrl.importedBefore(_input.hash);
    final canSave = data != null && !data.isEmpty && !_saving;
    return PageFrame(
      title: 'Import',
      subtitle: _input.names,
      hasUnsavedTyping: !_saving,
      bottom: FilledButton(
        onPressed: canSave ? () => _save(ctrl, data) : null,
        child: Text(_saving ? 'Importing…' : 'Import ${data == null || data.isEmpty ? '' : _count(data)}'.trim()),
      ),
      children: [
        if (before != null) ...[
          SheetNote('You imported this file on ${DateHelpers.dateTime.format(before)}. Entries that are here already are left out.', warning: true),
          const SizedBox(height: 12),
        ],
        if (_input.isTally) ..._tally(ctrl, data) else ..._table(ctrl, data),
        if (_error != null) SheetNote('$_error', warning: true),
        if (data != null) ..._preview(ctrl, data),
      ],
    );
  }

  static String _count(ImportData d) => ImportBatch(
        id: '',
        at: DateTime.now(),
        by: '',
        source: '',
        fileName: '',
        parties: d.parties.isNotEmpty ? d.parties.length : {for (final e in d.entries) ?e.party}.length,
        accounts: d.accounts.length,
        items: d.items.length,
        entries: d.entries.length,
      ).summary;

  List<Widget> _tally(LedgerController ctrl, ImportData? data) => [
        const SheetNote(
          'Entries come with their amounts and accounts. Bills of Tally become entries and not bills, '
          'so file GST returns for the time before from Tally.',
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: () => runWithFeedback(context, () async {
            final f = await TransferScreen.pick();
            if (f == null) return;
            final both = _input.and(f);
            _change(() => _input = both);
          }),
          icon: const Icon(LucideIcons.filePlus, size: 16),
          label: Text(data != null && data.entries.isEmpty ? 'Add the Day Book' : 'Add another Tally file'),
        ),
        const SizedBox(height: 14),
        _openingButton(ctrl, data),
      ];

  Widget _openingButton(LedgerController ctrl, ImportData? data) => DateButton(
        label: 'Opening balances are as on',
        date: _opening(ctrl, data),
        last: DateTime.now(),
        onPicked: (d) => setState(() => _openingDate = d),
      );

  List<Widget> _table(LedgerController ctrl, ImportData? data) {
    final head = _input.rows![_head];
    final hasNames = _columns.containsKey(ImportColumn.party);
    final isKhata = data == null || _isKhata(data);
    final needed = switch (_kind) {
      TableKind.items => _itemColumns.containsKey(ItemColumn.name),
      TableKind.parties => hasNames,
      TableKind.entries => _columns.containsKey(ImportColumn.date) &&
          (_columns.containsKey(ImportColumn.amount) || _columns.containsKey(ImportColumn.gave) || _columns.containsKey(ImportColumn.got)),
    };
    DropdownMenuItem<int> column(int i, String h) => DropdownMenuItem(
          value: i,
          child: Text(h.trim().isEmpty ? 'Column ${i + 1}' : h, overflow: TextOverflow.ellipsis),
        );
    Widget choice(Object col, String label, int? at, void Function(int?) set) => DropdownButtonFormField<int>(
          key: ValueKey('$col$at$_head'),
          initialValue: at ?? -1,
          isExpanded: true,
          decoration: InputDecoration(labelText: label, isDense: true),
          items: [
            const DropdownMenuItem(value: -1, child: Text('Not in the file')),
            for (final (i, h) in head.indexed) column(i, h),
            if (at != null && at >= head.length) column(at, ''),
          ],
          onChanged: (v) => _change(() => set(v == null || v < 0 ? null : v)),
        );

    return [
      DropdownButtonFormField<TableKind>(
        initialValue: _kind,
        isExpanded: true,
        decoration: InputDecoration(labelText: 'This list is about', helperText: _kind.hint),
        items: [for (final k in TableKind.values) DropdownMenuItem(value: k, child: Text(k.label))],
        onChanged: (k) => _change(() => _kind = k!),
      ),
      MoreOptions(
        key: ValueKey('$_kind$needed'),
        title: 'Which column is what?',
        initiallyOpen: !needed,
        children: [
          const SizedBox(height: 4),
          DropdownButtonFormField<int>(
            initialValue: _head,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'The headings are in line', isDense: true),
            items: [
              for (final (i, r) in _input.rows!.take(_head > 39 ? _head + 1 : 40).indexed)
                DropdownMenuItem(
                  value: i,
                  child: Text('${i + 1}: ${r.where((c) => c.trim().isNotEmpty).join(', ')}', overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: (i) => _change(() {
              _head = i!;
              _guess();
            }),
          ),
          const SizedBox(height: 10),
          FieldRow(minWidth: 170, children: [
            if (_kind == TableKind.items)
              for (final col in ItemColumn.values)
                choice(col, col.label, _itemColumns[col], (v) => v == null ? _itemColumns.remove(col) : _itemColumns[col] = v)
            else
              for (final col in ImportColumn.values)
                if (_kind == TableKind.parties ? col.forParties : col.forEntries)
                  choice(col, col.label, _columns[col], (v) => v == null ? _columns.remove(col) : _columns[col] = v),
          ]),
        ],
      ),
      if (!needed)
        SheetNote(
          _kind == TableKind.entries ? 'Choose the column with the date and the ones with the amounts.' : 'Choose the column with the names.',
          warning: true,
        )
      else ...[
        if (_kind != TableKind.items) ...[
          FieldRow(minWidth: 220, children: [
            if (_kind == TableKind.entries && !hasNames)
              TextField(
                controller: _onlyParty,
                decoration: const InputDecoration(labelText: 'Whose entries are these?', helperText: 'Leave it empty for a cash book.'),
                onChanged: (_) => _change(() {}),
              ),
            if (_kind == TableKind.parties && !_columns.containsKey(ImportColumn.partyType))
              DropdownButtonFormField<PartyType>(
                initialValue: _usual,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'They are'),
                items: const [
                  DropdownMenuItem(value: PartyType.customer, child: Text('Customers')),
                  DropdownMenuItem(value: PartyType.supplier, child: Text('Suppliers')),
                  DropdownMenuItem(value: PartyType.both, child: Text('Both')),
                ],
                onChanged: (t) => _change(() => _usual = t!),
              ),
            if (_kind == TableKind.parties) _openingButton(ctrl, data),
          ]),
          if (_kind == TableKind.entries) ...[
            const SizedBox(height: 10),
            DropdownButtonFormField<bool>(
              key: ValueKey('only$isKhata'),
              initialValue: _balancesOnly ?? isKhata,
              isExpanded: true,
              decoration: InputDecoration(
                labelText: 'What changes in this app',
                helperMaxLines: 3,
                helperText: _balancesOnly ?? isKhata
                    ? 'Cash, sales and profit start fresh here, as if you began today.'
                    : 'Goods given count as sales, and money that came in or went out changes cash and bank.',
              ),
              items: const [
                DropdownMenuItem(value: true, child: Text('Only who owes what', overflow: TextOverflow.ellipsis)),
                DropdownMenuItem(value: false, child: Text('Who owes what, cash, sales and profit', overflow: TextOverflow.ellipsis)),
              ],
              onChanged: (v) => setState(() => _balancesOnly = v),
            ),
            if (!(_balancesOnly ?? isKhata)) ...[
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                initialValue: _moneyAccount ?? '',
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Money goes to and comes from'),
                items: [
                  const DropdownMenuItem(value: '', child: Text('Cash, or bank when the file says so', overflow: TextOverflow.ellipsis)),
                  for (final a in ctrl.accounts) DropdownMenuItem(value: a.id, child: Text(a.name, overflow: TextOverflow.ellipsis)),
                ],
                onChanged: (v) => setState(() => _moneyAccount = (v ?? '').isEmpty ? null : v),
              ),
            ],
          ],
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Gave and got are the wrong way round'),
            subtitle: const Text('Compare the totals below with the other app.'),
            value: _swapped,
            onChanged: (v) => _change(() => _swapped = v),
          ),
        ] else if (_itemColumns.containsKey(ItemColumn.stock)) ...[
          DateButton(
            label: 'The stock is as on',
            date: _opening(ctrl, data),
            last: DateTime.now(),
            onPicked: (d) => setState(() => _openingDate = d),
          ),
          const SizedBox(height: 10),
        ],
      ],
    ];
  }

  List<Widget> _preview(LedgerController ctrl, ImportData d) {
    final c = context.colors;
    final text = Theme.of(context).textTheme;
    final totals = d.partyTotals;
    final owe = totals.values.fold(Money.zero, (t, m) => m.isPositive ? t + m : t);
    final owed = totals.values.fold(Money.zero, (t, m) => m.isNegative ? t + m.abs() : t);
    final missing = ctrl.missingLedgers(d);
    final skipped = missing.isEmpty ? 0 : d.entries.where((e) => e.lines.any((l) => missing.contains(l.ledger))).length;
    final look = [
      if (missing.isNotEmpty)
        '$skipped entries use ledgers this file does not describe (${missing.take(4).join(', ')}${missing.length > 4 ? ' and ${missing.length - 4} more' : ''}). '
            'They are left out. Add the file with "All Masters" to bring them too.',
      ...d.notes,
      ...d.problems.map((p) => '$p.'),
    ];
    String side(Money m) => m.isZero ? 'Nothing owed' : (m.isPositive ? '${ctrl.formatMoney(m)} to get' : '${ctrl.formatMoney(m.abs())} to give');
    Widget list(String title, int all, List<Widget> rows) => Padding(
          padding: const EdgeInsets.only(top: 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('$title ($all)', style: text.titleSmall),
              const SizedBox(height: 6),
              SmrtSurface(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(children: [
                  ...rows,
                  if (all > rows.length) Padding(padding: const EdgeInsets.all(8), child: Text('and ${all - rows.length} more', style: text.bodySmall)),
                ]),
              ),
            ],
          ),
        );
    Widget row(String title, String sub) => ListTile(
          dense: true,
          title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text(sub, maxLines: 2, overflow: TextOverflow.ellipsis),
        );

    if (d.isEmpty) {
      return [
        const SizedBox(height: 14),
        SheetNote(['There is nothing to import with these settings.', ...look.take(5)].join(' '), warning: true),
      ];
    }
    return [
      if (totals.isNotEmpty) ...[
        const SizedBox(height: 14),
        SmrtSurface(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Compare with the other app', style: text.titleSmall),
              const SizedBox(height: 6),
              AmountRow("You'll get", ctrl.formatMoney(owe), color: c.debit),
              AmountRow("You'll give", ctrl.formatMoney(owed), color: c.credit),
            ],
          ),
        ),
      ],
      if (look.isNotEmpty) ...[
        const SizedBox(height: 14),
        Text('Worth a look (${look.length})', style: text.titleSmall),
        const SizedBox(height: 6),
        SmrtSurface(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final l in look.take(15))
                Padding(padding: const EdgeInsets.symmetric(vertical: 2), child: Text(l, style: TextStyle(fontSize: 13, color: c.warning))),
              if (look.length > 15) Text('and ${look.length - 15} more', style: text.bodySmall),
            ],
          ),
        ),
      ],
      if (totals.isNotEmpty)
        list('Customers and suppliers', totals.length, [for (final t in totals.entries.take(6)) row(t.key, side(t.value))]),
      if (d.entries.isNotEmpty)
        list('Entries', d.entries.length, [
          for (final e in d.entries.take(6))
            row(
              e.kind == null
                  ? [for (final l in e.lines) l.ledger].join(', ')
                  : (e.party ?? (e.category.isEmpty ? 'Without a name' : e.category)),
              [
                DateHelpers.shortDate.format(e.date),
                if (e.kind != null) e.kind!.label,
                ctrl.formatMoney(e.total),
                if (e.narration.isNotEmpty) e.narration,
              ].join(' · '),
            ),
        ]),
      if (d.accounts.isNotEmpty)
        list('Accounts', d.accounts.length, [
          for (final a in d.accounts.take(6))
            row(a.name, '${a.moneyKind?.label ?? a.group.label}${a.opening.isZero ? '' : ' · ${ctrl.formatMoney(a.opening.abs())} ${a.opening.isPositive ? 'debit' : 'credit'}'}'),
        ]),
      if (d.items.isNotEmpty)
        list('Items', d.items.length, [
          for (final i in d.items.take(6))
            row(i.item.name, [i.item.unit, if (i.item.salePrice.isPositive) ctrl.formatMoney(i.item.salePrice), if (i.stock != null) '${i.stock!.format()} there'].join(' · ')),
        ]),
    ];
  }

  Widget _result(LedgerController ctrl, ImportResult r) => PageFrame(
        title: 'Imported',
        bottom: FilledButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Done')),
        children: [
          SmrtSurface(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  Icon(LucideIcons.circleCheck, color: context.colors.credit, size: 20),
                  const SizedBox(width: 8),
                  Expanded(child: Text(r.batch.summary, style: Theme.of(context).textTheme.titleMedium)),
                ]),
                const SizedBox(height: 8),
                const Text('Compare a few balances with the other app. If something is wrong, undo the import and try again.'),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: () async {
                    if (await undoImport(context, r.batch) && mounted) Navigator.of(context).pop();
                  },
                  icon: const Icon(LucideIcons.undo2, size: 16),
                  label: const Text('Undo this import'),
                ),
              ],
            ),
          ),
          for (final n in r.notes) ...[const SizedBox(height: 10), SheetNote(n)],
        ],
      );
}
