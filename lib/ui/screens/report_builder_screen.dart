import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/models/report_spec.dart';
import '../../core/state/ledger_controller.dart';
import '../widgets/common_widgets.dart';
import '../widgets/page_frame.dart';
import '../widgets/report_view.dart';
import '../widgets/sheet_parts.dart';
import 'report_page.dart';

/// Puts a report together: what it is about, its columns, groups, filters and order. Closes with the
/// saved report, or with one that was only looked at.
class ReportBuilderScreen extends StatefulWidget {
  final ReportSpec? start;
  const ReportBuilderScreen({super.key, this.start});

  @override
  State<ReportBuilderScreen> createState() => _ReportBuilderScreenState();
}

class _ReportBuilderScreenState extends State<ReportBuilderScreen> {
  late ReportSpec _spec = widget.start ??
      ReportSpec(title: '', source: ReportSource.sales, columns: ReportSource.sales.usualColumns);
  late final _name = TextEditingController(text: _spec.title);
  bool _saving = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _set(ReportSpec s) => setState(() => _spec = s);

  List<ReportField> get _sortable => _spec.groupBy.isEmpty
      ? _spec.source.fields
      : [..._spec.groupBy, for (final f in _spec.columns) if (f.isSum) f];

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final text = Theme.of(context).textTheme;
    final isSaved = ctrl.savedReports.any((s) => s.id == _spec.id);
    final fields = [
      for (final f in _spec.source.fields)
        if (ctrl.gstEnabled || !f.isGst)
          if (_spec.groupBy.isEmpty || f.isSum || f == ReportField.unit) f,
    ];
    final chosen = [for (final f in _spec.columns) if (fields.contains(f)) f];
    final canShow = chosen.isNotEmpty || _spec.groupBy.isNotEmpty;

    Future<void> done({required bool save}) async {
      final spec = _spec.copyWith(
        title: _name.text.trim().isEmpty ? _spec.source.label : _name.text.trim(),
        sortBy: () => _sortable.contains(_spec.sortBy) ? _spec.sortBy : null,
      );
      if (!save) return Navigator.of(context).pop(spec);
      if (_name.text.trim().isEmpty) return showSmrtSnack(context, 'Give the report a name.', isError: true);
      setState(() => _saving = true);
      String? id;
      final ok = await runWithFeedback(
        context,
        () async => id = await ctrl.saveReport(isSaved ? spec : spec.copyWith(id: '')),
        success: '"${spec.title}" is under My reports.',
      );
      if (!context.mounted) return;
      ok ? Navigator.of(context).pop(spec.copyWith(id: id)) : setState(() => _saving = false);
    }

    return PageFrame(
      title: widget.start == null ? 'New report' : 'Change the report',
      bottom: Row(
        children: [
          Expanded(
            child: OutlinedButton(
              onPressed: canShow && !_saving ? () => done(save: false) : null,
              child: const Text('Only show it'),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: FilledButton(
              onPressed: canShow && !_saving ? () => done(save: true) : null,
              child: Text(_saving ? 'Saving…' : 'Save'),
            ),
          ),
        ],
      ),
      children: [
        TextField(
          controller: _name,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(labelText: 'Name', hintText: 'For example: Diwali sales by area'),
        ),
        const SizedBox(height: 12),
        FieldRow(minWidth: 200, children: [
          DropdownButtonFormField<ReportSource>(
            initialValue: _spec.source,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'About'),
            items: [
              for (final s in ReportSource.values)
                if (s != ReportSource.accounts || ctrl.canViewProfit) DropdownMenuItem(value: s, child: Text(s.label)),
            ],
            onChanged: (s) => s == null || s == _spec.source
                ? null
                : _set(ReportSpec(id: _spec.id, title: '', source: s, columns: s.usualColumns, period: _spec.period)),
          ),
          DropdownButtonFormField<String>(
            initialValue: _spec.period,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Opens with'),
            items: [
              for (final p in ReportPeriod.values)
                if (p != ReportPeriod.custom) DropdownMenuItem(value: p.name, child: Text(p.label)),
            ],
            onChanged: (p) => _set(_spec.copyWith(period: p)),
          ),
        ]),
        const SizedBox(height: 6),
        Text(_spec.source.about, style: text.bodySmall),
        const SizedBox(height: 18),
        Text('One line for each…', style: text.titleSmall),
        const SizedBox(height: 8),
        FieldRow(minWidth: 200, children: [
          for (var i = 0; i < 2; i++)
            if (i <= _spec.groupBy.length)
              DropdownButtonFormField<ReportField?>(
                key: ValueKey('$i${_spec.source}${_spec.groupBy}'),
                initialValue: i < _spec.groupBy.length ? _spec.groupBy[i] : null,
                isExpanded: true,
                menuMaxHeight: 360,
                decoration: InputDecoration(labelText: i == 0 ? 'Group by' : 'And then by'),
                items: [
                  DropdownMenuItem(value: null, child: Text(i == 0 ? 'No groups: list every record' : 'Nothing')),
                  for (final f in _spec.source.fields)
                    if (f.canGroup && (ctrl.gstEnabled || !f.isGst) && (i == 0 || f != _spec.groupBy.firstOrNull))
                      DropdownMenuItem(value: f, child: Text(f.label)),
                ],
                onChanged: (f) => _set(_spec.copyWith(
                  groupBy: [
                    ..._spec.groupBy.take(i),
                    ?f,
                    // A first group that is taken off leaves the second in its place.
                    for (final next in _spec.groupBy.skip(i + 1)) if (next != f) next,
                  ],
                )),
              ),
        ]),
        const SizedBox(height: 18),
        Text(_spec.groupBy.isEmpty ? 'Columns, in the order you tap them' : 'Sums to show', style: text.titleSmall),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final f in fields)
              FilterChip(
                label: Text(chosen.contains(f) && _spec.groupBy.isEmpty ? '${chosen.indexOf(f) + 1}. ${f.label}' : f.label),
                showCheckmark: false,
                selected: chosen.contains(f),
                onSelected: (on) => _set(_spec.copyWith(
                  columns: on ? [..._spec.columns, f] : [for (final o in _spec.columns) if (o != f) o],
                )),
              ),
          ],
        ),
        const SizedBox(height: 18),
        Text('Show only', style: text.titleSmall),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final f in _spec.filters)
              InputChip(
                label: Text(f.text),
                deleteButtonTooltipMessage: 'Take this filter off',
                onDeleted: () =>
                    _set(_spec.copyWith(filters: [for (final o in _spec.filters) if (!identical(o, f)) o])),
              ),
            ActionChip(
              avatar: const Icon(LucideIcons.listFilter, size: 15),
              label: const Text('Add a filter'),
              onPressed: () async {
                final f = await showSmrtSheet<ReportFilter>(
                  context: context,
                  builder: (_) => ReportFilterSheet(source: _spec.source),
                );
                if (f != null && mounted) _set(_spec.copyWith(filters: [..._spec.filters, f]));
              },
            ),
          ],
        ),
        const SizedBox(height: 18),
        DropdownButtonFormField<ReportField?>(
          key: ValueKey('sort${_spec.source}${_spec.groupBy}${_spec.columns}'),
          initialValue: _sortable.contains(_spec.sortBy) ? _spec.sortBy : null,
          isExpanded: true,
          menuMaxHeight: 360,
          decoration: const InputDecoration(labelText: 'Order'),
          items: [
            DropdownMenuItem(value: null, child: Text(_spec.groupBy.isEmpty ? 'By date' : 'By name')),
            for (final f in _sortable) DropdownMenuItem(value: f, child: Text(f.label)),
          ],
          onChanged: (f) => _set(_spec.copyWith(sortBy: () => f)),
        ),
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          value: _spec.descending,
          onChanged: _spec.sortBy == null ? null : (v) => _set(_spec.copyWith(descending: v)),
          title: const Text('The largest or latest first'),
        ),
        if (!canShow) const SheetNote('Choose at least one column.', warning: true),
      ],
    );
  }
}
