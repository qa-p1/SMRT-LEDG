import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/device/scanner.dart';
import '../../core/models/item.dart';
import '../../core/models/money.dart';
import '../../core/state/ledger_controller.dart';
import '../screens/item_form_screen.dart';
import '../theme/app_theme.dart';
import 'common_widgets.dart';
import 'page_frame.dart';

/// "12.5 KG"
String quantityText(QtyMilli q, String unit) => '${q.format()} $unit'.trim();

/// How much is there: red when nothing, amber when it is time to buy.
class StockText extends StatelessWidget {
  final ItemStock stock;
  const StockText(this.stock, {super.key});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    if (!stock.item.tracksStock) {
      return Text(stock.item.isService ? 'Service' : 'Not counted', style: Theme.of(context).textTheme.bodySmall);
    }
    return Text(
      quantityText(stock.onHand, stock.item.unit),
      style: SmrtTheme.numeric(
        size: 13,
        color: stock.isOut
            ? c.debit
            : stock.isLow
                ? c.warning
                : c.credit,
      ),
    );
  }
}

/// The picture of an item, or a plain square with an icon.
class ItemThumb extends StatelessWidget {
  final Item item;
  final double size;
  const ItemThumb(this.item, {super.key, this.size = 40});

  /// Reading a picture out of the file again for every row while scrolling would be slow.
  static final Map<String, MemoryImage> _seen = {};

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final key = '${item.id}/${item.version}';
    if (item.hasImage && !_seen.containsKey(key)) {
      if (_seen.length > 300) _seen.clear();
      final raw = LedgerScope.of(context).getItemImage(item.id);
      if (raw.isNotEmpty) _seen[key] = MemoryImage(base64Decode(raw));
    }
    final image = item.hasImage ? _seen[key] : null;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: c.surfaceSubtle,
        borderRadius: BorderRadius.circular(size / 4),
        image: image == null ? null : DecorationImage(image: image, fit: BoxFit.cover),
      ),
      child: image != null
          ? null
          : Icon(
              item.isService
                  ? LucideIcons.wrench
                  : item.isGroup
                      ? LucideIcons.boxes
                      : LucideIcons.package,
              size: size * 0.45,
              color: c.inkSecondary,
            ),
    );
  }
}

bool itemMatches(Item i, String query) {
  final q = query.trim().toLowerCase();
  return q.isEmpty ||
      [i.name, i.sku, i.barcode, i.category, i.hsn].any((t) => t.toLowerCase().contains(q)) ||
      i.otherUnits.any((u) => u.barcode.contains(q));
}

/// Opens the camera and finds the item of the code. Says so when there is none.
Future<({Item item, String unit, String? serial})?> scanItem(BuildContext context) async {
  final code = await CodeScanner.scan(context);
  if (code == null || !context.mounted) return null;
  final found = LedgerScope.of(context).findItemByCode(code);
  if (found == null) showSmrtSnack(context, 'No item has the code $code.', isError: true);
  return found;
}

/// Chooses one item. Returns its id.
class ItemPickerSheet extends StatefulWidget {
  final String title;
  final bool Function(ItemStock)? where;
  const ItemPickerSheet({super.key, this.title = 'Choose an item', this.where});

  @override
  State<ItemPickerSheet> createState() => _ItemPickerSheetState();
}

class _ItemPickerSheetState extends State<ItemPickerSheet> {
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  /// A scanner that works like a keyboard ends with Enter, so the code opens its item at once.
  void _enter(List<ItemStock> list) {
    final byCode = LedgerScope.of(context).findItemByCode(_search.text)?.item.id;
    final id = list.any((s) => s.item.id == byCode) ? byCode : (list.length == 1 ? list.single.item.id : null);
    if (id != null) Navigator.of(context).pop(id);
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final c = context.colors;
    final text = Theme.of(context).textTheme;
    final list = [
      for (final s in ctrl.sellableItems)
        if ((widget.where?.call(s) ?? true) && itemMatches(s.item, _search.text)) s,
    ];
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.75,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 16, 12, 10),
            child: Row(
              children: [
                Expanded(child: Text(widget.title, style: text.headlineSmall)),
                IconButton(
                  tooltip: 'Close',
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(LucideIcons.x, size: 18),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 22),
            child: TextField(
              controller: _search,
              autofocus: true,
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) => _enter(list),
              decoration: InputDecoration(
                hintText: 'Name, code or barcode',
                prefixIcon: const Icon(LucideIcons.search, size: 17),
                suffixIcon: !CodeScanner.hasCamera
                    ? null
                    : IconButton(
                        tooltip: 'Scan a barcode',
                        onPressed: () async {
                          final found = await scanItem(context);
                          if (found != null && context.mounted) Navigator.of(context).pop(found.item.id);
                        },
                        icon: const Icon(LucideIcons.scanBarcode, size: 18),
                      ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.fromLTRB(10, 0, 10, 16),
              itemCount: list.length + 1,
              itemBuilder: (context, i) {
                if (i == 0) {
                  if (!ctrl.canCreate) {
                    return list.isEmpty
                        ? const ListTile(title: Text('No item matches.'))
                        : const SizedBox.shrink();
                  }
                  final name = _search.text.trim();
                  return ListTile(
                    leading: Icon(LucideIcons.packagePlus, size: 20, color: c.brand),
                    title: Text(
                      name.isEmpty ? 'Add a new item' : 'Add "$name"',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: c.brand, fontWeight: FontWeight.w600),
                    ),
                    onTap: () async {
                      final id = await openPage<String>(context, ItemFormScreen(initialName: name));
                      if (id != null && context.mounted) Navigator.of(context).pop(id);
                    },
                  );
                }
                final s = list[i - 1];
                return ListTile(
                  leading: ItemThumb(s.item, size: 36),
                  title: Text(s.item.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text(
                    [if (s.item.sku.isNotEmpty) s.item.sku, ctrl.formatMoney(s.item.salePrice)].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: StockText(s),
                  onTap: () => Navigator.of(context).pop(s.item.id),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
