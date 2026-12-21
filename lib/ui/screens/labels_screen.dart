import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/models/item.dart';
import '../../core/services/label_pdf.dart';
import '../../core/state/ledger_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';
import '../widgets/item_widgets.dart';
import '../widgets/page_frame.dart';
import '../widgets/sheet_parts.dart';

/// Prints barcode labels, on sheets or on a label printer.
class LabelsScreen extends StatefulWidget {
  final String? itemId;
  const LabelsScreen({super.key, this.itemId});

  @override
  State<LabelsScreen> createState() => _LabelsScreenState();
}

class _LabelsScreenState extends State<LabelsScreen> {
  final _copies = <String, TextEditingController>{};
  final _skip = TextEditingController();
  LabelPaper _paper = LabelPaper.a4x24;
  bool _prices = true, _busy = false;

  @override
  void initState() {
    super.initState();
    if (widget.itemId != null) _copies[widget.itemId!] = TextEditingController(text: '1');
  }

  @override
  void dispose() {
    for (final c in [..._copies.values, _skip]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _print(LedgerController ctrl) async {
    List<({Item item, int copies})> wanted() => [
          for (final e in _copies.entries)
            if ((int.tryParse(e.value.text.trim()) ?? 0) > 0)
              if (ctrl.getItem(e.key) case final item?) (item: item, copies: int.parse(e.value.text.trim()).clamp(1, 1000)),
        ];
    if (wanted().isEmpty) {
      showSmrtSnack(context, 'Choose an item and how many labels.', isError: true);
      return;
    }
    final without = [for (final w in wanted()) if (w.item.barcode.isEmpty) w.item];
    if (without.isNotEmpty) {
      final ok = await confirmAction(
        context,
        title: 'Give ${without.length == 1 ? without.single.name : '${without.length} items'} a barcode?',
        message: 'There is no barcode yet. The app makes one from the numbers kept free for shops, and saves it with the item.',
        action: 'Make barcodes',
      );
      if (!ok || !mounted) return;
    }
    setState(() => _busy = true);
    await runWithFeedback(context, () async {
      if (without.isNotEmpty) await ctrl.makeBarcodes([for (final i in without) i.id]);
      return ctrl.printLabels(wanted(), paper: _paper, prices: _prices, skip: int.tryParse(_skip.text.trim()) ?? 0);
    });
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    return PageFrame(
      title: 'Barcode labels',
      bottom: FilledButton.icon(
        onPressed: _busy ? null : () => _print(ctrl),
        icon: const Icon(LucideIcons.printer, size: 16),
        label: Text(_busy ? 'Making the labels…' : 'Print'),
      ),
      children: [
        FieldRow(minWidth: 240, children: [
          DropdownButtonFormField<LabelPaper>(
            initialValue: _paper,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Labels'),
            items: [
              for (final p in LabelPaper.values)
                DropdownMenuItem(value: p, child: Text(p.label, overflow: TextOverflow.ellipsis)),
            ],
            onChanged: (v) => setState(() => _paper = v ?? _paper),
          ),
          if (!_paper.isRoll)
            TextField(
              controller: _skip,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Labels already used on the first sheet', hintText: '0'),
            ),
        ]),
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          value: _prices,
          onChanged: (v) => setState(() => _prices = v),
          title: const Text('Print the price', style: TextStyle(fontSize: 13.5)),
          subtitle: const Text('The MRP, or the sale price when there is no MRP'),
        ),
        const SizedBox(height: 8),
        for (final id in _copies.keys.toList())
          if (ctrl.getItem(id) case final item?)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: SmrtSurface(
                padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
                child: Row(
                  children: [
                    ItemThumb(item, size: 34),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(item.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                          Text(item.barcode.isEmpty ? 'No barcode yet' : item.barcode,
                              style: Theme.of(context).textTheme.bodySmall),
                        ],
                      ),
                    ),
                    SizedBox(
                      width: 86,
                      child: TextField(
                        controller: _copies[id],
                        keyboardType: TextInputType.number,
                        textAlign: TextAlign.end,
                        decoration: const InputDecoration(labelText: 'Labels', isDense: true),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Remove ${item.name}',
                      onPressed: () => setState(() => _copies.remove(id)?.dispose()),
                      icon: Icon(LucideIcons.trash2, size: 16, color: context.colors.debit),
                    ),
                  ],
                ),
              ),
            ),
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            onPressed: () async {
              final id = await showSmrtSheet<String>(
                context: context,
                builder: (_) => ItemPickerSheet(where: (s) => !_copies.containsKey(s.item.id)),
              );
              if (id == null || !mounted) return;
              // As many as there are is the usual wish after a delivery.
              final there = ctrl.stockOf(id)!.onHand.milli ~/ 1000;
              setState(() => _copies[id] = TextEditingController(text: '${there < 1 ? 1 : there}'));
            },
            icon: const Icon(LucideIcons.plus, size: 15),
            label: const Text('Add an item'),
          ),
        ),
      ],
    );
  }
}
