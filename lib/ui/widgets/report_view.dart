import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/models/report_spec.dart';
import '../../core/models/report_table.dart';
import '../../core/state/ledger_controller.dart';
import '../l10n/material.dart';
import '../theme/app_theme.dart';
import 'common_widgets.dart';

/// Save as PDF, Excel or CSV, or print. The same menu on every report.
class ReportExportButton extends StatelessWidget {
  final ReportTable table;
  const ReportExportButton(this.table, {super.key});

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final c = context.colors;
    if (!ctrl.canExport) return const SizedBox.shrink();
    return PopupMenuButton<int>(
      tooltip: 'Export or print',
      enabled: table.rows.isNotEmpty,
      onSelected: (i) => runWithFeedback(
        context,
        () => i < 0 ? ctrl.printReport(table) : ctrl.exportReport(table, ReportFormat.values[i]),
      ),
      itemBuilder: (_) => [
        for (final f in ReportFormat.values) PopupMenuItem(value: f.index, child: Text('Save or send as ${f.label}')),
        const PopupMenuItem(value: -1, child: Text('Print')),
      ],
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(color: c.brandSoft, borderRadius: BorderRadius.circular(10)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(LucideIcons.download, size: 15, color: c.brand),
            const SizedBox(width: 6),
            Text('Export', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: c.brand)),
          ],
        ),
      ),
    );
  }
}

/// A report as a table that scrolls sideways when it does not fit. Long ones show a part at a time.
class ReportTableView extends StatefulWidget {
  final ReportTable table;
  final ValueChanged<String>? onOpen;
  const ReportTableView(this.table, {super.key, this.onOpen});

  @override
  State<ReportTableView> createState() => _ReportTableViewState();
}

class _ReportTableViewState extends State<ReportTableView> {
  static const _step = 100;
  int _shown = _step;

  @override
  void didUpdateWidget(ReportTableView old) {
    super.didUpdateWidget(old);
    if (old.table.title != widget.table.title) _shown = _step;
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final c = context.colors;
    final t = widget.table;
    double widthOf(ReportColumn col) => switch (col.kind) {
          ColumnKind.text => 110.0 * col.flex,
          ColumnKind.money => 118,
          ColumnKind.date => 104,
          _ => 88,
        };
    final natural = t.columns.fold(0.0, (w, col) => w + widthOf(col)) + 28;
    // A short table fits a phone when the words may wrap a little earlier.
    final least = t.columns.fold(0.0, (w, col) => w + widthOf(col) * (col.kind == ColumnKind.text ? 0.65 : 1)) + 28;

    return LayoutBuilder(
      builder: (context, box) {
        final width = least > box.maxWidth ? natural : box.maxWidth;
        // The columns with words take more room, or give some up.
        final words = t.columns.where((col) => col.kind == ColumnKind.text).fold(0.0, (f, col) => f + col.flex);
        final extra = words == 0 ? 0.0 : (width - natural) / words;
        double w(ReportColumn col) => widthOf(col) + (col.kind == ColumnKind.text ? extra * col.flex : 0);
        Widget row(List<Object?> cells, {bool head = false, bool total = false, bool bold = false, String? id}) {
          final line = Container(
            color: head || total ? c.surfaceSubtle : null,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(
              children: [
                for (final (i, v) in cells.indexed)
                  SizedBox(
                    width: w(t.columns[i]),
                    child: Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: Text(
                        ReportTable.text(v, money: ctrl.formatMoney),
                        maxLines: head ? 2 : 3,
                        overflow: TextOverflow.ellipsis,
                        textAlign: t.columns[i].isNumber ? TextAlign.right : TextAlign.left,
                        style: head
                            ? TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: c.inkSecondary)
                            : t.columns[i].isNumber
                                ? SmrtTheme.numeric(size: 13, weight: total || bold ? FontWeight.w700 : FontWeight.w500)
                                : TextStyle(fontSize: 13, fontWeight: total || bold ? FontWeight.w700 : FontWeight.w500),
                      ),
                    ),
                  ),
              ],
            ),
          );
          return id == null || widget.onOpen == null
              ? line
              : InkWell(onTap: () => widget.onOpen!(id), child: line);
        }

        return SmrtSurface(
          padding: EdgeInsets.zero,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SizedBox(
              width: width,
              child: Column(
                children: [
                  row([for (final col in t.columns) col.title], head: true),
                  for (final (i, r) in t.rows.take(_shown).indexed) ...[
                    Divider(height: 1, color: c.border),
                    row(r, id: i < t.ids.length ? t.ids[i] : null, bold: t.bold.contains(i)),
                  ],
                  if (t.rows.length > _shown)
                    TextButton(
                      onPressed: () => setState(() => _shown += _step),
                      child: Text('Show more (${t.rows.length - _shown} left)'),
                    ),
                  if (t.totals != null) ...[
                    Divider(height: 1, color: c.border),
                    row(t.totals!, total: true),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// From one day to another. The usual choices are one tap away.
enum ReportPeriod {
  today('Today'),
  yesterday('Yesterday'),
  month('This month'),
  lastMonth('Last month'),
  quarter('Last 3 months'),
  year('This financial year'),
  lastYear('Last financial year'),
  all('Since the start'),
  custom('Other dates…');

  final String label;
  const ReportPeriod(this.label);

  DateTimeRange range(DateTime now, int fyStartMonth) {
    final fyStart = DateTime(now.month >= fyStartMonth ? now.year : now.year - 1, fyStartMonth);
    final today = DateTime(now.year, now.month, now.day);
    return switch (this) {
      ReportPeriod.today => DateTimeRange(start: today, end: today),
      yesterday => DateTimeRange(
          start: DateTime(now.year, now.month, now.day - 1),
          end: DateTime(now.year, now.month, now.day - 1),
        ),
      all => DateTimeRange(start: DateTime(2000), end: today),
      month => DateTimeRange(start: DateTime(now.year, now.month), end: DateTime(now.year, now.month + 1, 0)),
      lastMonth => DateTimeRange(start: DateTime(now.year, now.month - 1), end: DateTime(now.year, now.month, 0)),
      quarter => DateTimeRange(start: DateTime(now.year, now.month - 2), end: DateTime(now.year, now.month + 1, 0)),
      lastYear => DateTimeRange(
          start: DateTime(fyStart.year - 1, fyStartMonth),
          end: DateTime(fyStart.year, fyStartMonth, 0),
        ),
      _ => DateTimeRange(start: fyStart, end: DateTime(fyStart.year + 1, fyStartMonth, 0)),
    };
  }
}

class PeriodField extends StatelessWidget {
  final ReportPeriod period;
  final DateTimeRange range;
  final void Function(ReportPeriod, DateTimeRange) onChanged;
  const PeriodField({super.key, required this.period, required this.range, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final start = LedgerScope.of(context).profile.fyStartMonth;
    return DropdownButtonFormField<ReportPeriod>(
      key: ValueKey('$period$range'),
      initialValue: period,
      isExpanded: true,
      decoration: const InputDecoration(labelText: 'For'),
      selectedItemBuilder: (_) => [
        for (final p in ReportPeriod.values)
          Text(
            p == ReportPeriod.custom
                ? '${ReportTable.text(range.start)} – ${ReportTable.text(range.end)}'
                : p.label,
            overflow: TextOverflow.ellipsis,
          ),
      ],
      items: [for (final p in ReportPeriod.values) DropdownMenuItem(value: p, child: Text(p.label))],
      onChanged: (p) async {
        if (p == null) return;
        if (p != ReportPeriod.custom) return onChanged(p, p.range(DateTime.now(), start));
        final picked = await showDateRangePicker(
          context: context,
          firstDate: DateTime(2000),
          lastDate: DateTime(DateTime.now().year + 2),
          initialDateRange: range,
        );
        if (picked != null) onChanged(p, picked);
      },
    );
  }
}

/// A filter in the language of the person.
String filterText(ReportFilter f) =>
    '${tr(f.field.label)} ${tr(f.rule.label)} ${f.value.isEmpty ? tr('empty') : tr(f.value)}';
