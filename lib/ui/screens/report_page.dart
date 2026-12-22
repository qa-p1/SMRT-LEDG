import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/models/report_spec.dart';
import '../../core/models/report_table.dart';
import '../../core/state/ledger_controller.dart';
import '../report_menu.dart';
import '../sheets/entry_detail_sheet.dart';
import '../widgets/common_widgets.dart';
import '../widgets/favourite_button.dart';
import '../widgets/page_frame.dart';
import '../widgets/report_view.dart';
import '../widgets/sheet_parts.dart';
import 'bill_detail_screen.dart';
import 'party_detail_screen.dart';
import 'report_builder_screen.dart';
import 'statement_page.dart';

void openReport(BuildContext context, ReportSpec spec, {DateTimeRange? range}) =>
    openPage<void>(context, ReportPage(spec, range: range), maxWidth: 1080);

/// Opens what a row of a report stands for.
void openReportRow(BuildContext context, String id, DateTimeRange range) {
  final ctrl = LedgerScope.of(context);
  final at = id.indexOf(':');
  final value = id.substring(at + 1);
  switch (id.substring(0, at)) {
    case 'bill':
      openBill(context, value);
    case 'entry':
      final e = ctrl.getEntryById(value);
      if (e != null) openEntry(context, e);
    case 'party':
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => PartyDetailScreen(partyId: value)));
    case 'account':
      openPage<void>(context, StatementPage(BookStatement.ledger, accountId: value, range: range), maxWidth: 1080);
  }
}

/// A register or a summary: choose the time, narrow it down, open a line, export it.
class ReportPage extends StatefulWidget {
  final ReportSpec spec;
  final DateTimeRange? range;
  const ReportPage(this.spec, {super.key, this.range});

  @override
  State<ReportPage> createState() => _ReportPageState();
}

class _ReportPageState extends State<ReportPage> {
  late ReportSpec _spec = widget.spec;
  late ReportPeriod _period = widget.range != null
      ? ReportPeriod.custom
      : ReportPeriod.values.where((p) => p.name == _spec.period && p != ReportPeriod.custom).firstOrNull ??
          ReportPeriod.month;
  DateTimeRange? _range;

  void _open(String id, DateTimeRange range) {
    if (!id.startsWith('group:')) return openReportRow(context, id, range);
    final filters = [
      for (final f in (jsonDecode(id.substring(6)) as List).cast<Map<String, Object?>>())
        ReportFilter(
          ReportField.values.byName('${f['field']}'),
          FilterRule.values.byName('${f['rule']}'),
          '${f['value']}',
        ),
    ];
    final values = [for (final f in filters) f.value.isEmpty ? '(none)' : f.value].join(', ');
    openReport(
      context,
      ReportSpec(
        title: '${_spec.title}: $values',
        source: _spec.source,
        columns: _spec.source.usualColumns,
        filters: [..._spec.filters, ...filters],
      ),
      range: range,
    );
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final range = _range ??= widget.range ?? _period.range(DateTime.now(), ctrl.profile.fyStartMonth);
    final table = ctrl.runReport(_spec, from: range.start, to: range.end);
    final isSaved = ctrl.savedReports.any((s) => s.id == _spec.id);

    return PageFrame(
      title: _spec.title,
      actions: [
        FavouriteButton(reportFavouriteKey(_spec)),
        PopupMenuButton<String>(
          tooltip: 'Change this report',
          onSelected: (v) async {
            if (v == 'delete') {
              final yes = await confirmAction(
                context,
                title: 'Delete "${_spec.title}"?',
                message: 'Only the report goes. Your entries and bills stay as they are.',
                action: 'Delete',
                danger: true,
              );
              if (!yes || !context.mounted) return;
              if (await runWithFeedback(context, () => ctrl.deleteReport(_spec.id), success: 'Report deleted.') &&
                  context.mounted) {
                Navigator.of(context).pop();
              }
              return;
            }
            final changed = await openPage<ReportSpec>(
              context,
              ReportBuilderScreen(start: _spec.copyWith(period: _period == ReportPeriod.custom ? 'month' : _period.name)),
            );
            if (changed != null && mounted) setState(() => _spec = changed);
          },
          itemBuilder: (_) => [
            PopupMenuItem(value: 'change', child: Text(isSaved ? 'Change' : 'Change and save as mine')),
            if (isSaved) const PopupMenuItem(value: 'delete', child: Text('Delete')),
          ],
        ),
      ],
      children: [
        Row(
          children: [
            Expanded(
              child: PeriodField(
                period: _period,
                range: range,
                onChanged: (p, r) => setState(() {
                  _period = p;
                  _range = r;
                }),
              ),
            ),
            const SizedBox(width: 10),
            if (table != null) ReportExportButton(table),
          ],
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final f in _spec.filters)
              InputChip(
                label: Text(f.text),
                onDeleted: () => setState(
                  () => _spec = _spec.copyWith(filters: [for (final o in _spec.filters) if (!identical(o, f)) o]),
                ),
                deleteButtonTooltipMessage: 'Take this filter off',
              ),
            ActionChip(
              avatar: const Icon(LucideIcons.listFilter, size: 15),
              label: const Text('Filter'),
              onPressed: () async {
                final f = await showSmrtSheet<ReportFilter>(
                  context: context,
                  builder: (_) => ReportFilterSheet(source: _spec.source),
                );
                if (f != null && mounted) setState(() => _spec = _spec.copyWith(filters: [..._spec.filters, f]));
              },
            ),
          ],
        ),
        const SizedBox(height: 14),
        if (table == null)
          const RestrictedView(what: 'This report is')
        else if (table.rows.isEmpty)
          const EmptyStateView(
            icon: LucideIcons.chartColumn,
            title: 'Nothing in this time',
            description: 'Choose other dates, or take a filter off.',
          )
        else
          ReportTableView(table, onOpen: (id) => _open(id, range)),
      ],
    );
  }
}

/// Chooses a field, how it compares, and with what.
class ReportFilterSheet extends StatefulWidget {
  final ReportSource source;
  const ReportFilterSheet({super.key, required this.source});

  @override
  State<ReportFilterSheet> createState() => _ReportFilterSheetState();
}

class _ReportFilterSheetState extends State<ReportFilterSheet> {
  late ReportField _field = ReportField.party;
  FilterRule _rule = FilterRule.isExactly;
  final _value = TextEditingController();
  List<String>? _values;

  @override
  void dispose() {
    _value.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final amount = _field.isAmount;
    final fromList = !amount && _rule != FilterRule.contains;
    final values = fromList ? _values ??= _field.fixedValues ?? ctrl.getFieldValues(widget.source, _field) : const <String>[];
    return SheetBody(
      title: 'Show only…',
      children: [
        FieldRow(children: [
          DropdownButtonFormField<ReportField>(
            initialValue: _field,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'What'),
            items: [
              for (final f in widget.source.fields)
                if (f != ReportField.day && f != ReportField.due && (ctrl.gstEnabled || !f.isGst))
                  DropdownMenuItem(value: f, child: Text(f.label)),
            ],
            onChanged: (f) => setState(() {
              _field = f ?? _field;
              _rule = ReportFilter.rulesFor(_field).first;
              _value.clear();
              _values = null;
            }),
          ),
          DropdownButtonFormField<FilterRule>(
            key: ValueKey('$_field$_rule'),
            initialValue: _rule,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'How'),
            items: [
              for (final r in ReportFilter.rulesFor(_field)) DropdownMenuItem(value: r, child: Text(r.label)),
            ],
            onChanged: (r) => setState(() => _rule = r ?? _rule),
          ),
        ]),
        const SizedBox(height: 10),
        if (fromList)
          DropdownButtonFormField<String>(
            key: ValueKey(_field),
            initialValue: values.contains(_value.text) ? _value.text : null,
            isExpanded: true,
            menuMaxHeight: 360,
            decoration: InputDecoration(labelText: _field.label),
            items: [
              for (final v in values) DropdownMenuItem(value: v, child: Text(v, overflow: TextOverflow.ellipsis)),
              const DropdownMenuItem(value: '', child: Text('Nothing filled in')),
            ],
            onChanged: (v) => setState(() => _value.text = v ?? ''),
          )
        else
          TextField(
            controller: _value,
            autofocus: true,
            keyboardType: amount ? const TextInputType.numberWithOptions(decimal: true) : null,
            decoration: InputDecoration(labelText: _field.label),
            onChanged: (_) => setState(() {}),
          ),
        const SizedBox(height: 16),
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            onPressed: !fromList && _value.text.trim().isEmpty
                ? null
                : () {
                    final f = ReportFilter(_field, _rule, _value.text.trim());
                    if (amount && num.tryParse(_value.text.trim().replaceAll(',', '')) == null) {
                      return showSmrtSnack(context, 'Enter a number.', isError: true);
                    }
                    Navigator.of(context).pop(f);
                  },
            child: const Text('Show'),
          ),
        ),
      ],
    );
  }
}

/// Used by pages that build a table themselves.
class ReportTablePage extends StatelessWidget {
  final ReportTable Function(LedgerController ctrl) table;
  final String emptyText;
  const ReportTablePage(this.table, {super.key, required this.emptyText});

  @override
  Widget build(BuildContext context) {
    final t = table(LedgerScope.of(context));
    final today = DateTime.now();
    return PageFrame(
      title: t.title,
      subtitle: t.about.isEmpty ? null : t.about,
      actions: [ReportExportButton(t)],
      children: [
        if (t.rows.isEmpty)
          EmptyStateView(icon: LucideIcons.check, title: 'Nothing here', description: emptyText)
        else
          ReportTableView(t, onOpen: (id) => openReportRow(context, id, DateTimeRange(start: today, end: today))),
      ],
    );
  }
}
