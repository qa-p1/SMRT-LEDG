import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/models/item.dart';
import '../../core/models/money.dart';
import '../../core/state/ledger_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';
import '../widgets/item_widgets.dart';
import '../widgets/page_frame.dart';
import '../widgets/sheet_parts.dart';

/// Prices for wholesale customers, members and so on.
class PriceListsScreen extends StatelessWidget {
  const PriceListsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final lists = ctrl.priceLists;
    return PageFrame(
      title: 'Price lists',
      actions: [
        TextButton.icon(
          onPressed: () => openPage<void>(context, const PriceListEditor()),
          icon: const Icon(LucideIcons.plus, size: 16),
          label: const Text('Add'),
        ),
      ],
      children: [
        if (lists.isEmpty)
          const EmptyStateView(
            icon: LucideIcons.tags,
            title: 'One price for everybody',
            description: 'Add a list such as "Wholesale", then choose it for a customer. Their bills use its prices.',
          )
        else ...[
          const SheetNote('Choose the list of a customer in their details, under "Credit and reminders".'),
          const SizedBox(height: 12),
        ],
        for (final l in lists)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: SmrtSurface(
              padding: EdgeInsets.zero,
              child: ListTile(
                title: Text(l.name),
                subtitle: Text([
                  if (l.adjust.bps != 0) _percent(l.adjust),
                  l.prices.isEmpty ? 'the usual prices' : '${l.prices.length} own prices',
                ].join(' · ')),
                trailing: const Icon(LucideIcons.chevronRight, size: 16),
                onTap: () => openPage<void>(context, PriceListEditor(existing: l)),
              ),
            ),
          ),
      ],
    );
  }

  static String _percent(RateBps r) =>
      '${RateBps(r.bps.abs()).format()} ${r.bps < 0 ? 'below' : 'above'} the usual price';
}

class PriceListEditor extends StatefulWidget {
  final PriceList? existing;
  const PriceListEditor({super.key, this.existing});

  @override
  State<PriceListEditor> createState() => _PriceListEditorState();
}

class _PriceListEditorState extends State<PriceListEditor> {
  late final _name = TextEditingController(text: widget.existing?.name ?? '');
  late final _percent = TextEditingController(
    text: (widget.existing?.adjust.bps ?? 0) == 0
        ? ''
        : RateBps(widget.existing!.adjust.bps.abs()).format(showPercentSign: false),
  );
  late bool _below = (widget.existing?.adjust.bps ?? -1) <= 0;
  final _search = TextEditingController();
  late final _prices = {
    for (final e in (widget.existing?.prices ?? const <String, Money>{}).entries)
      e.key: TextEditingController(text: e.value.toInputString(trimZeroDecimals: true)),
  };
  bool _changed = false, _saving = false;

  @override
  void dispose() {
    for (final c in [_name, _percent, _search, ..._prices.values]) {
      c.dispose();
    }
    super.dispose();
  }

  PriceList get _list => PriceList(
        id: widget.existing?.id ?? '',
        name: _name.text.trim(),
        adjust: RateBps((RateBps.tryParse(_percent.text.trim()) ?? RateBps.zero).bps * (_below ? -1 : 1)),
        prices: {
          for (final e in _prices.entries)
            if (Money.tryParse(e.value.text.trim()) case final m?) e.key: m,
        },
      );

  Future<void> _finish(Future<void> Function() action, String done) async {
    setState(() => _saving = true);
    final ok = await runWithFeedback(context, action, success: done);
    if (!mounted) return;
    setState(() {
      _saving = false;
      if (ok) _changed = false;
    });
    if (ok) WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? Navigator.of(context).pop() : null);
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final symbol = '${ctrl.profile.currencySymbol} ';
    final list = _list;
    final usual = PriceList(id: '', name: '', adjust: list.adjust);
    final items = [for (final s in ctrl.sellableItems) if (itemMatches(s.item, _search.text)) s.item];
    void edit(String _) => setState(() => _changed = true);
    return PageFrame(
      title: widget.existing == null ? 'New price list' : 'Change ${widget.existing!.name}',
      hasUnsavedTyping: _changed && !_saving,
      actions: [
        if (widget.existing != null)
          IconButton(
            tooltip: 'Delete this list',
            icon: Icon(LucideIcons.trash2, size: 18, color: context.colors.debit),
            onPressed: () async {
              final ok = await confirmAction(
                context,
                title: 'Delete ${widget.existing!.name}?',
                message: 'Customers with this list pay the usual prices again. Bills you already made do not change.',
                action: 'Delete',
                danger: true,
              );
              if (ok) await _finish(() => ctrl.deletePriceList(widget.existing!.id), '${widget.existing!.name} deleted.');
            },
          ),
      ],
      bottom: FilledButton(
        onPressed: _saving ? null : () => _finish(() => ctrl.savePriceList(_list), '${_name.text.trim()} saved.'),
        child: const Text('Save'),
      ),
      children: [
        TextField(
          controller: _name,
          textCapitalization: TextCapitalization.words,
          onChanged: edit,
          decoration: const InputDecoration(labelText: 'Name *', hintText: 'Wholesale'),
        ),
        const SizedBox(height: 10),
        FieldRow(children: [
          TextField(
            controller: _percent,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            onChanged: edit,
            decoration: const InputDecoration(labelText: 'All prices', suffixText: '%'),
          ),
          DropdownButtonFormField<bool>(
            initialValue: _below,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Above or below'),
            items: const [
              DropdownMenuItem(value: true, child: Text('Below the usual')),
              DropdownMenuItem(value: false, child: Text('Above the usual')),
            ],
            onChanged: (v) => setState(() {
              _below = v ?? true;
              _changed = true;
            }),
          ),
        ]),
        const SizedBox(height: 16),
        Text('Own prices', style: Theme.of(context).textTheme.titleSmall),
        Text('Leave one empty to use the percentage above.', style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 8),
        if (ctrl.sellableItems.length > 8) ...[
          TextField(
            controller: _search,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              hintText: 'Find an item',
              prefixIcon: Icon(LucideIcons.search, size: 16),
              isDense: true,
            ),
          ),
          const SizedBox(height: 8),
        ],
        for (final i in items.take(200))
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(i.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                      Text('Usually ${ctrl.formatMoney(i.salePrice)}', style: Theme.of(context).textTheme.bodySmall),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                SizedBox(
                  width: 130,
                  child: TextField(
                    key: ValueKey(i.id),
                    controller: _prices[i.id] ??= TextEditingController(),
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    onChanged: edit,
                    decoration: InputDecoration(
                      prefixText: symbol,
                      hintText: usual.priceOf(i).toInputString(trimZeroDecimals: true),
                      isDense: true,
                    ),
                  ),
                ),
              ],
            ),
          ),
        if (items.length > 200) const SheetNote('Type a name above to find more items.'),
      ],
    );
  }
}
