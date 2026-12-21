import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/models/report_table.dart';
import '../../core/services/csv.dart';
import '../../core/services/item_import.dart';
import '../../core/state/ledger_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';
import '../widgets/page_frame.dart';
import '../widgets/sheet_parts.dart';

/// Reads an item list from Excel or CSV: choose the file, check the columns, look at what will happen.
class ItemImportScreen extends StatefulWidget {
  const ItemImportScreen({super.key});

  /// Replaceable in tests.
  static Future<Uint8List?> Function() pick = _pick;

  static Future<Uint8List?> _pick() async {
    final file = await FilePicker.pickFile(type: FileType.custom, allowedExtensions: const ['xlsx', 'csv', 'txt']);
    return file == null ? null : await file.readAsBytes();
  }

  @override
  State<ItemImportScreen> createState() => _ItemImportScreenState();
}

class _ItemImportScreenState extends State<ItemImportScreen> {
  List<List<String>> _rows = const [];
  Map<ItemColumn, int> _columns = {};
  DateTime _stockDate = DateTime.now();
  bool _saving = false;

  Future<void> _choose() => runWithFeedback(context, () async {
        final bytes = await ItemImportScreen.pick();
        if (bytes == null) return;
        final rows = Csv.readAny(bytes);
        if (rows.length < 2) throw const FormatException('This file has no list in it.');
        setState(() {
          _rows = rows;
          _columns = ItemImport.guess(rows.first);
        });
      });

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final c = context.colors;
    final text = Theme.of(context).textTheme;
    final rates = {for (final r in ctrl.gstRatesFor(DateTime.now())) r.bps};
    final plan = _rows.isEmpty || !_columns.containsKey(ItemColumn.name)
        ? const <ItemImportRow>[]
        : ItemImport.plan(
            _rows.skip(1).toList(),
            _columns,
            [for (final s in ctrl.items) s.item],
            isGstRate: (r) => !ctrl.gstEnabled || rates.contains(r.bps),
          );
    final good = plan.where((r) => r.item != null).toList();
    final fresh = good.where((r) => r.isNew).length;
    final notes = plan.where((r) => r.problem.isNotEmpty || r.warning.isNotEmpty).toList();

    return PageFrame(
      title: 'Import a list of items',
      hasUnsavedTyping: _rows.isNotEmpty && !_saving,
      bottom: good.isEmpty
          ? null
          : FilledButton(
              onPressed: _saving
                  ? null
                  : () async {
                      setState(() => _saving = true);
                      final ok = await runWithFeedback(context, () async {
                        final done = await ctrl.importItems(good, stockDate: _stockDate);
                        return '${done.added} items added, ${done.changed} changed.';
                      });
                      if (!context.mounted) return;
                      if (ok) {
                        WidgetsBinding.instance
                            .addPostFrameCallback((_) => context.mounted ? Navigator.of(context).pop() : null);
                      } else {
                        setState(() => _saving = false);
                      }
                    },
              child: Text([
                if (fresh > 0) 'Add $fresh',
                if (good.length > fresh) 'change ${good.length - fresh}',
              ].join(', ')),
            ),
      children: [
        if (_rows.isEmpty) ...[
          const SheetNote(
            'Use an Excel (.xlsx) or CSV file with the item names in one column. Lists from Tally, Vyapar and '
            'other apps work too. Items you already have are found by code, barcode or name, and changed.',
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                onPressed: _choose,
                icon: const Icon(LucideIcons.fileUp, size: 16),
                label: const Text('Choose a file'),
              ),
              if (ctrl.canExport)
                OutlinedButton.icon(
                  onPressed: () => runWithFeedback(
                    context,
                    () => ctrl.exportReport(
                      ReportTable(
                        title: 'Item list to fill in',
                        columns: [for (final c in ItemColumn.values) ReportColumn(c.label)],
                        rows: const [],
                      ),
                      ReportFormat.excel,
                    ),
                  ),
                  icon: const Icon(LucideIcons.fileDown, size: 16),
                  label: const Text('Get an empty list'),
                ),
            ],
          ),
        ] else ...[
          SheetNote('Found: ${[for (final col in ItemColumn.values) if (_columns.containsKey(col)) col.label].join(', ')}.'),
          MoreOptions(
            key: ValueKey(_columns.containsKey(ItemColumn.name)),
            title: 'Which column is what?',
            initiallyOpen: !_columns.containsKey(ItemColumn.name),
            children: [
              const SizedBox(height: 4),
              FieldRow(minWidth: 170, children: [
            for (final col in ItemColumn.values)
              DropdownButtonFormField<int>(
                key: ValueKey('$col${_columns[col]}'),
                initialValue: _columns[col] ?? -1,
                isExpanded: true,
                decoration: InputDecoration(labelText: col == ItemColumn.name ? '${col.label} *' : col.label, isDense: true),
                items: [
                  const DropdownMenuItem(value: -1, child: Text('Not in the file')),
                  for (final (i, h) in _rows.first.indexed)
                    DropdownMenuItem(value: i, child: Text(h.isEmpty ? 'Column ${i + 1}' : h, overflow: TextOverflow.ellipsis)),
                ],
                onChanged: (v) => setState(() {
                  v == null || v < 0 ? _columns.remove(col) : _columns[col] = v;
                }),
              ),
          ]),
            ],
          ),
          if (_columns.containsKey(ItemColumn.stock)) ...[
            const SizedBox(height: 10),
            DateButton(
              label: 'The stock is as on',
              date: _stockDate,
              last: DateTime.now(),
              onPicked: (d) => setState(() => _stockDate = d),
            ),
          ],
          const SizedBox(height: 16),
          if (!_columns.containsKey(ItemColumn.name))
            const SheetNote('Choose the column with the names.', warning: true),
          if (notes.isNotEmpty) ...[
            Text('Worth a look (${notes.length})', style: text.titleSmall),
            const SizedBox(height: 6),
            SmrtSurface(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final r in notes.take(20))
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Text(
                        'Line ${r.line}: ${r.problem.isNotEmpty ? '${r.problem}. Left out.' : r.warning}',
                        style: TextStyle(fontSize: 13, color: r.problem.isNotEmpty ? c.debit : c.warning),
                      ),
                    ),
                  if (notes.length > 20) Text('and ${notes.length - 20} more', style: text.bodySmall),
                ],
              ),
            ),
            const SizedBox(height: 16),
          ],
          if (good.isNotEmpty) ...[
            Text('What will be saved', style: text.titleSmall),
            const SizedBox(height: 6),
            SmrtSurface(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(
                children: [
                  for (final r in good.take(8))
                    ListTile(
                      dense: true,
                      title: Text(r.item!.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: Text([
                        r.isNew ? 'New' : 'Changed',
                        ctrl.formatMoney(r.item!.salePrice),
                        if (r.stock != null) '${r.stock!.format()} ${r.item!.unit} there',
                      ].join(' · ')),
                    ),
                  if (good.length > 8)
                    Padding(
                      padding: const EdgeInsets.all(8),
                      child: Text('and ${good.length - 8} more', style: text.bodySmall),
                    ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 10),
          TextButton(onPressed: _choose, child: const Text('Choose another file')),
        ],
      ],
    );
  }
}
