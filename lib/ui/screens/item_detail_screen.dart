import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/models/custom_field.dart';
import '../../core/models/item.dart';
import '../../core/models/money.dart';
import '../../core/models/stock.dart';
import '../../core/state/ledger_controller.dart';
import '../../core/utils/date_helpers.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';
import '../widgets/favourite_button.dart';
import '../widgets/item_widgets.dart';
import '../widgets/page_frame.dart';
import '../widgets/report_view.dart';
import '../widgets/sheet_parts.dart';
import 'bill_detail_screen.dart';
import 'item_form_screen.dart';
import 'labels_screen.dart';
import 'stock_paper_screen.dart';
import 'stock_reports_view.dart';

Future<void> openItem(BuildContext context, String id) {
  LedgerScope.of(context).noteOpenedRecord('item:$id');
  return openPage<void>(context, ItemDetailScreen(itemId: id));
}

/// One item: its price, what is there and where, and everything that came in and went out.
class ItemDetailScreen extends StatefulWidget {
  final String itemId;
  const ItemDetailScreen({super.key, required this.itemId});

  @override
  State<ItemDetailScreen> createState() => _ItemDetailScreenState();
}

class _ItemDetailScreenState extends State<ItemDetailScreen> {
  bool _allMoves = false;

  Future<void> _leave(Future<void> Function() action, {required String title, required String message, required String button, required String done}) async {
    if (!await confirmAction(context, title: title, message: message, action: button, danger: true) || !mounted) return;
    if (await runWithFeedback(context, action, success: done) && mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final c = context.colors;
    final text = Theme.of(context).textTheme;
    final s = ctrl.stockOf(widget.itemId);
    if (s == null) {
      return const PageFrame(title: 'Item', children: [SheetNote('This item no longer exists.')]);
    }
    final item = s.item;
    final sizes = [for (final x in ctrl.items) if (x.item.groupId == item.id) x];
    final group = item.groupId == null ? null : ctrl.getItem(item.groupId!);
    final recipe = ctrl.getRecipe(item.id);
    final moves = item.tracksStock ? ctrl.getStockMoves(item.id) : const <StockMove>[];
    final places = ctrl.allGodowns.length > 1 ? ctrl.getStockByGodown(item.id) : const <String, QtyMilli>{};
    final batches = item.tracksBatches ? ctrl.getBatches(item.id) : const <ItemBatch>[];
    final serials = item.tracksSerials ? ctrl.getSerialsInStock(item.id) : const <String>[];
    final canMake = recipe.isNotEmpty && ctrl.canCreate && !item.isArchived;
    void paper(StockPaperKind kind) =>
        openPage<void>(context, StockPaperScreen(kind: kind, itemId: item.id));

    // Newest on top, each with what was there after it.
    var there = 0;
    final rows = [for (final m in moves) (m, there += m.quantity.milli)].reversed.toList();
    final shown = _allMoves ? rows : rows.take(15).toList();

    Widget head(String title) => Padding(
          padding: const EdgeInsets.fromLTRB(2, 16, 2, 6),
          child: Text(title, style: text.titleSmall),
        );

    return PageFrame(
      title: item.name,
      subtitle: [
        if (item.sku.isNotEmpty) item.sku,
        if (item.category.isNotEmpty) item.category,
        if (item.isArchived) 'Archived',
      ].join(' · '),
      actions: [
        FavouriteButton('item:${item.id}'),
        if (ctrl.canEdit && !item.isArchived)
          IconButton(
            tooltip: 'Change',
            onPressed: () => openPage<String>(context, ItemFormScreen(existing: item)),
            icon: const Icon(LucideIcons.pencil, size: 18),
          ),
        PopupMenuButton<String>(
          tooltip: 'More',
          icon: const Icon(LucideIcons.ellipsisVertical, size: 19),
          onSelected: (v) => switch (v) {
            'count' => paper(StockPaperKind.count),
            'move' => paper(StockPaperKind.transfer),
            'label' => openPage<void>(context, LabelsScreen(itemId: item.id)),
            'back' => runWithFeedback(context, () => ctrl.archiveItem(item.id, archived: false), success: '${item.name} is back.'),
            'archive' => _leave(
                () => ctrl.archiveItem(item.id),
                title: 'Archive ${item.name}?',
                message: 'It leaves your lists. Its bills and history stay, and you can bring it back.',
                button: 'Archive',
                done: '${item.name} archived.',
              ),
            _ => _leave(
                () => ctrl.deleteItem(item.id),
                title: 'Delete ${item.name}?',
                message: 'Only an item that was never used can be deleted.',
                button: 'Delete',
                done: '${item.name} deleted.',
              ),
          },
          itemBuilder: (_) => [
            if (item.tracksStock && ctrl.canCreate && !item.isArchived) ...[
              const PopupMenuItem(value: 'count', child: Text('Count it')),
              if (ctrl.godowns.length > 1) const PopupMenuItem(value: 'move', child: Text('Move to another godown')),
            ],
            if (!item.isGroup && ctrl.canExport) const PopupMenuItem(value: 'label', child: Text('Print labels')),
            if (item.isArchived && ctrl.canEdit) const PopupMenuItem(value: 'back', child: Text('Bring back')),
            if (ctrl.canDelete) ...[
              if (!item.isArchived) const PopupMenuItem(value: 'archive', child: Text('Archive')),
              if (moves.isEmpty && sizes.isEmpty) const PopupMenuItem(value: 'delete', child: Text('Delete')),
            ],
          ],
        ),
      ],
      bottom: !item.tracksStock || !ctrl.canCreate || item.isArchived
          ? null
          : Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => paper(StockPaperKind.adjustment),
                    icon: const Icon(LucideIcons.slidersHorizontal, size: 16),
                    label: const Text('Add or take away'),
                  ),
                ),
                if (canMake) ...[
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: () => paper(StockPaperKind.production),
                      icon: const Icon(LucideIcons.hammer, size: 16),
                      label: const Text('Make some'),
                    ),
                  ),
                ],
              ],
            ),
      children: [
        SmrtSurface(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ItemThumb(item, size: 72),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (item.isGroup)
                      Text('${sizes.length} sizes or colours', style: text.titleMedium)
                    else if (item.tracksStock)
                      FittedBox(
                        child: Text(
                          quantityText(s.onHand, item.unit),
                          style: SmrtTheme.numeric(size: 26, color: s.isOut ? c.debit : (s.isLow ? c.warning : c.brand)),
                        ),
                      )
                    else
                      Text(item.isService ? 'Service' : 'Stock is not counted', style: text.titleMedium),
                    if (s.isLow)
                      Text(
                        'Time to buy${item.reorderQty.milli > 0 ? ' ${quantityText(item.reorderQty, item.unit)}' : ''}',
                        style: TextStyle(color: c.warning, fontSize: 12.5, fontWeight: FontWeight.w600),
                      ),
                    const SizedBox(height: 6),
                    AmountRow('Sale price', ctrl.formatMoney(item.salePrice)),
                    if (ctrl.canSeeCosts) AmountRow('Purchase price', ctrl.formatMoney(item.purchasePrice)),
                    if (item.mrp.isPositive) AmountRow('MRP', ctrl.formatMoney(item.mrp)),
                    if (ctrl.gstEnabled) AmountRow('GST', item.gstRate.bps == 0 ? item.taxKind.label : item.gstRate.format()),
                    if (item.hsn.isNotEmpty) AmountRow(item.isService ? 'SAC' : 'HSN', item.hsn),
                    if (item.barcode.isNotEmpty) AmountRow('Barcode', item.barcode),
                    for (final (f, v) in ctrl.customTexts(RecordKind.item, item.id)) AmountRow(f.name, v),
                    for (final u in item.otherUnits)
                      AmountRow(
                        '1 ${u.unit} = ${quantityText(u.holds, item.unit)}',
                        ctrl.formatMoney(item.priceIn(u.unit, item.salePrice)),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (group != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: TextButton.icon(
              onPressed: () => openItem(context, group.id),
              icon: const Icon(LucideIcons.boxes, size: 16),
              label: Text('All sizes of ${group.name}'),
            ),
          ),
        if (item.isGroup) ...[
          head('Sizes and colours'),
          SmrtSurface(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              children: [
                for (final x in sizes)
                  ListTile(
                    title: Text(x.item.variant),
                    subtitle: Text(ctrl.formatMoney(x.item.salePrice)),
                    trailing: StockText(x),
                    onTap: () => openItem(context, x.item.id),
                  ),
                if (sizes.isEmpty) const ListTile(title: Text('None yet. Change the item to add some.')),
              ],
            ),
          ),
        ],
        if (places.isNotEmpty) ...[
          head('Where it is'),
          SmrtSurface(
            child: Column(
              children: [
                for (final g in ctrl.allGodowns)
                  if ((places[g.id]?.milli ?? 0) != 0) AmountRow(g.name, quantityText(places[g.id]!, item.unit)),
              ],
            ),
          ),
        ],
        if (batches.isNotEmpty) ...[
          head('Batches'),
          SmrtSurface(
            child: Column(
              children: [
                for (final b in batches)
                  AmountRow(
                    '${b.batchNo}${b.expiry == null ? '' : ' · ${b.isExpiredOn(DateTime.now()) ? 'expired' : 'expires'} ${DateHelpers.shortDate.format(b.expiry!)}'}',
                    quantityText(b.onHand, item.unit),
                    color: b.isExpiredOn(DateTime.now()) ? c.debit : null,
                  ),
              ],
            ),
          ),
        ],
        if (serials.isNotEmpty) ...[
          head('Serial numbers here'),
          SmrtSurface(child: SelectableText(serials.join(', '), style: const TextStyle(fontSize: 13, height: 1.5))),
        ],
        if (recipe.isNotEmpty) ...[
          head('${quantityText(item.recipeMakes, item.unit)} is made from'),
          SmrtSurface(
            child: Column(
              children: [
                for (final p in recipe)
                  if (ctrl.getItem(p.itemId) case final part?) AmountRow(part.name, quantityText(p.quantity, part.unit)),
                if (item.recipeExtraCost.isPositive && ctrl.canSeeCosts)
                  AmountRow('Other cost', ctrl.formatMoney(item.recipeExtraCost)),
              ],
            ),
          ),
        ],
        if (item.tracksStock) ...[
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(child: head('In and out')),
              if (rows.isNotEmpty)
                Padding(padding: const EdgeInsets.only(top: 14, bottom: 6), child: ReportExportButton(stockLedger(ctrl, item))),
            ],
          ),
          if (rows.isEmpty)
            const SheetNote('Nothing yet. Bills with this item show here, and so does every change you make.')
          else
            SmrtSurface(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(
                children: [
                  for (final (m, after) in shown)
                    ListTile(
                      dense: true,
                      title: Text([m.kind.label, if (m.about.isNotEmpty) m.about].join(' · '),
                          maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: Text(
                        [
                          DateHelpers.shortDate.format(m.day),
                          m.docNo,
                          if (m.batchNo.isNotEmpty) 'batch ${m.batchNo}',
                          if (places.isNotEmpty) ctrl.godownName(m.godownId),
                        ].join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text(
                            '${m.quantity.milli > 0 ? '+' : ''}${m.quantity.format()}',
                            style: SmrtTheme.numeric(size: 14, color: m.quantity.milli > 0 ? c.credit : c.debit),
                          ),
                          Text('${QtyMilli(after).format()} left', style: text.bodySmall),
                        ],
                      ),
                      onTap: m.billId == null ? null : () => openBill(context, m.billId!),
                    ),
                  if (rows.length > shown.length)
                    TextButton(
                      onPressed: () => setState(() => _allMoves = true),
                      child: Text('Show all ${rows.length}'),
                    ),
                ],
              ),
            ),
        ],
      ],
    );
  }
}
