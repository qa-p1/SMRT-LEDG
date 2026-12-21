import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/models/item.dart';
import '../../core/models/report_table.dart';
import '../../core/models/stock.dart';
import '../../core/services/item_import.dart';
import '../../core/state/ledger_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';
import '../widgets/sheet_parts.dart';

/// The item list as an Excel file. Changed in Excel, it can be imported again.
Future<String?> exportItemList(LedgerController ctrl) => ctrl.exportReport(
      ReportTable(
        title: 'Items',
        columns: [
          for (final c in ItemColumn.values)
            if (c != ItemColumn.purchasePrice || ctrl.canSeeCosts) ReportColumn(c.label),
        ],
        rows: [
          for (final s in ctrl.sellableItems)
            [
              s.item.name,
              s.item.sku,
              s.item.barcode,
              s.item.hsn,
              s.item.category,
              s.item.unit,
              s.item.salePrice,
              if (ctrl.canSeeCosts) s.item.purchasePrice,
              s.item.mrp,
              s.item.gstRate,
              s.onHand,
              s.item.reorderLevel,
            ],
        ],
      ),
      ReportFormat.excel,
    );

/// The places where goods are kept.
class GodownsSheet extends StatelessWidget {
  const GodownsSheet({super.key});

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final c = context.colors;
    return SheetBody(
      title: 'Godowns and shops',
      subtitle: 'With more than one place, each bill says where the goods come from.',
      children: [
        for (final g in ctrl.allGodowns)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(LucideIcons.warehouse, size: 19, color: g.isArchived ? c.inkMuted : c.brand),
            title: Text(g.name),
            subtitle: Text([
              if (g.isDefault) 'The usual place',
              if (g.isArchived) 'Archived',
              if (g.address.isNotEmpty) g.address,
            ].join(' · ')),
            trailing: PopupMenuButton<String>(
              tooltip: 'Change ${g.name}',
              onSelected: (v) => switch (v) {
                'edit' => _editGodown(context, g),
                'default' => runWithFeedback(
                    context,
                    () => ctrl.saveGodown(id: g.id, name: g.name, address: g.address, isDefault: true),
                    success: '${g.name} is now the usual place.',
                  ),
                _ => runWithFeedback(
                    context,
                    () => ctrl.archiveGodown(g.id, archived: !g.isArchived),
                    success: g.isArchived ? '${g.name} is back.' : '${g.name} archived.',
                  ),
              },
              itemBuilder: (_) => [
                const PopupMenuItem(value: 'edit', child: Text('Change')),
                if (!g.isDefault && !g.isArchived) const PopupMenuItem(value: 'default', child: Text('Make it the usual place')),
                if (!g.isDefault) PopupMenuItem(value: 'archive', child: Text(g.isArchived ? 'Bring back' : 'Archive')),
              ],
            ),
          ),
        const SizedBox(height: 10),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: () => _editGodown(context, null),
            icon: const Icon(LucideIcons.plus, size: 16),
            label: const Text('Add a place'),
          ),
        ),
      ],
    );
  }

  Future<void> _editGodown(BuildContext context, Godown? g) async {
    final ctrl = LedgerScope.of(context);
    final typed = await showDialog<(String, String)>(
      context: context,
      builder: (_) => _TwoFieldsDialog(
        title: g == null ? 'New place' : 'Change ${g.name}',
        first: 'Name *',
        firstValue: g?.name ?? '',
        second: 'Address',
        secondValue: g?.address ?? '',
      ),
    );
    if (typed == null || !context.mounted) return;
    await runWithFeedback(
      context,
      () => ctrl.saveGodown(id: g?.id, name: typed.$1, address: typed.$2),
      success: '${typed.$1} saved.',
    );
  }
}

class _TwoFieldsDialog extends StatefulWidget {
  final String title, first, firstValue, second, secondValue;
  const _TwoFieldsDialog({
    required this.title,
    required this.first,
    required this.firstValue,
    required this.second,
    required this.secondValue,
  });

  @override
  State<_TwoFieldsDialog> createState() => _TwoFieldsDialogState();
}

class _TwoFieldsDialogState extends State<_TwoFieldsDialog> {
  late final _a = TextEditingController(text: widget.firstValue);
  late final _b = TextEditingController(text: widget.secondValue);

  @override
  void dispose() {
    _a.dispose();
    _b.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _a,
              autofocus: true,
              textCapitalization: TextCapitalization.words,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(labelText: widget.first),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _b,
              textCapitalization: TextCapitalization.words,
              decoration: InputDecoration(labelText: widget.second),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(
            onPressed: _a.text.trim().isEmpty ? null : () => Navigator.pop(context, (_a.text.trim(), _b.text.trim())),
            child: const Text('Save'),
          ),
        ],
      );
}

/// How stock is valued, and whether something can be sold that is not there.
class StockSettingsSheet extends StatefulWidget {
  const StockSettingsSheet({super.key});

  @override
  State<StockSettingsSheet> createState() => _StockSettingsSheetState();
}

class _StockSettingsSheetState extends State<StockSettingsSheet> {
  StockValuation? _valuation;
  bool? _sellWithout;

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final valuation = _valuation ?? ctrl.stockValuation;
    final sellWithout = _sellWithout ?? ctrl.profile.allowNegativeStock;
    return SheetBody(
      title: 'Stock settings',
      children: [
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          value: sellWithout,
          onChanged: (v) => setState(() => _sellWithout = v),
          title: const Text('Allow selling more than there is'),
          subtitle: Text(
            sellWithout
                ? 'You see a warning. Useful when purchases are typed in later.'
                : 'A bill for more than there is cannot be saved.',
          ),
        ),
        const SizedBox(height: 10),
        Text('What is left is worth', style: Theme.of(context).textTheme.titleSmall),
        RadioGroup<StockValuation>(
          groupValue: valuation,
          onChanged: (v) => setState(() => _valuation = v),
          child: Column(
            children: [
              for (final (v, about) in const [
                (StockValuation.average, 'The average of what you paid. The usual choice.'),
                (StockValuation.fifo, 'The newest prices, because the oldest goods are sold first.'),
              ])
                RadioListTile<StockValuation>(
                  contentPadding: EdgeInsets.zero,
                  value: v,
                  title: Text(v.label),
                  subtitle: Text(about),
                ),
            ],
          ),
        ),
        if (valuation != ctrl.stockValuation) ...[
          const SizedBox(height: 6),
          const SheetNote(
            'This changes the profit of earlier periods too, also ones you already filed. '
            'Ask your accountant before changing it in the middle of a year.',
            warning: true,
          ),
        ],
        const SizedBox(height: 16),
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            onPressed: () async {
              final ok = await runWithFeedback(
                context,
                () => ctrl.saveStockSettings(valuation: valuation, sellWithoutStock: sellWithout),
                success: 'Settings saved.',
              );
              if (ok && context.mounted) Navigator.of(context).pop();
            },
            child: const Text('Save'),
          ),
        ),
      ],
    );
  }
}
