import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/device/scanner.dart';
import '../../core/models/item.dart';
import '../../core/models/stock.dart';
import '../../core/state/ledger_controller.dart';
import '../sheets/stock_sheets.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';
import '../widgets/item_widgets.dart';
import '../widgets/page_frame.dart';
import 'item_detail_screen.dart';
import 'item_form_screen.dart';
import 'item_import_screen.dart';
import 'labels_screen.dart';
import 'price_lists_screen.dart';
import 'stock_paper_screen.dart';

enum _Show {
  all('All'),
  low('Running low'),
  out('None left'),
  services('Services'),
  archived('Archived');

  final String label;
  const _Show(this.label);
}

/// Everything the business buys, makes and sells, with what is there now.
class ItemsScreen extends StatefulWidget {
  const ItemsScreen({super.key});

  @override
  State<ItemsScreen> createState() => _ItemsScreenState();
}

class _ItemsScreenState extends State<ItemsScreen> {
  final _search = TextEditingController();
  _Show _show = _Show.all;
  String? _category;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _addFromBills(LedgerController ctrl, int count) async {
    final counted = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Add $count items from your bills?'),
        content: const Text(
          'They get the last price, unit and GST rate you used. Do you also want to count their stock? '
          'Then open each item and enter how many are there now.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Only the items')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Count stock too')),
        ],
      ),
    );
    if (counted == null || !mounted) return;
    await runWithFeedback(context, () async => '${await ctrl.addItemsFromBills(tracksStock: counted)} items added.');
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final c = context.colors;
    final all = _show == _Show.archived ? ctrl.archivedItems : ctrl.items;
    final categories = {for (final s in ctrl.items) if (s.item.category.isNotEmpty) s.item.category}.toList()..sort();
    if (!categories.contains(_category)) _category = null;
    final list = [
      for (final s in all)
        if (itemMatches(s.item, _search.text) &&
            (_category == null || s.item.category == _category) &&
            switch (_show) {
              _Show.low => s.isLow,
              _Show.out => s.isOut && !s.item.isGroup,
              _Show.services => s.item.isService,
              _ => true,
            })
          s,
    ];
    final low = ctrl.items.where((s) => s.isLow).length;
    final side = context.isMobile ? 16.0 : 24.0;
    final onBills = ctrl.items.isEmpty && ctrl.canCreate ? ctrl.itemsOnBillsOnly : 0;
    final sizes = <String, int>{};
    for (final s in ctrl.items) {
      if (s.item.groupId != null) sizes[s.item.groupId!] = (sizes[s.item.groupId!] ?? 0) + 1;
    }

    return Column(
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(side, 12, side, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _search,
                      onChanged: (_) => setState(() {}),
                      decoration: InputDecoration(
                        hintText: 'Name, code or barcode',
                        prefixIcon: const Icon(LucideIcons.search, size: 17),
                        isDense: true,
                        suffixIcon: !CodeScanner.hasCamera
                            ? null
                            : IconButton(
                                tooltip: 'Scan a barcode',
                                onPressed: () async {
                                  final found = await scanItem(context);
                                  if (found != null && context.mounted) await openItem(context, found.item.id);
                                },
                                icon: const Icon(LucideIcons.scanBarcode, size: 18),
                              ),
                      ),
                    ),
                  ),
                  if (!context.isMobile && ctrl.canCreate) ...[
                    const SizedBox(width: 10),
                    FilledButton.icon(
                      onPressed: () => openPage<String>(context, const ItemFormScreen()),
                      icon: const Icon(LucideIcons.plus, size: 16),
                      label: const Text('New item'),
                    ),
                  ],
                  const SizedBox(width: 4),
                  const StockToolsButton(),
                ],
              ),
              const SizedBox(height: 10),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final s in _Show.values)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ChoiceChip(
                          label: Text(s == _Show.low && low > 0 ? '${s.label} ($low)' : s.label),
                          selected: _show == s,
                          onSelected: (_) => setState(() => _show = s),
                        ),
                      ),
                    if (categories.isNotEmpty) ...[
                      Container(width: 1, height: 22, color: c.border, margin: const EdgeInsets.only(right: 6)),
                      for (final name in categories)
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: ChoiceChip(
                            label: Text(name),
                            selected: _category == name,
                            onSelected: (on) => setState(() => _category = on ? name : null),
                          ),
                        ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: list.isEmpty
              ? SingleChildScrollView(
                  child: Column(
                    children: [
                      EmptyStateView(
                        icon: LucideIcons.package,
                        title: ctrl.items.isEmpty && _show == _Show.all ? 'No items yet' : 'Nothing matches',
                        description: ctrl.items.isEmpty
                            ? 'Add what you sell. Bills then fill in the price and GST, and keep the stock right.'
                            : 'Try another name, or choose "All".',
                        actionLabel: ctrl.canCreate && ctrl.items.isEmpty ? 'New item' : null,
                        onAction: () => openPage<String>(context, const ItemFormScreen()),
                      ),
                      if (ctrl.items.isEmpty && ctrl.canCreate) ...[
                        if (onBills > 0)
                          TextButton.icon(
                            onPressed: () => _addFromBills(ctrl, onBills),
                            icon: const Icon(LucideIcons.receiptText, size: 16),
                            label: Text('Add $onBills from your bills'),
                          ),
                        if (ctrl.canEdit)
                          TextButton.icon(
                            onPressed: () => openPage<void>(context, const ItemImportScreen()),
                            icon: const Icon(LucideIcons.fileUp, size: 16),
                            label: const Text('Add from an Excel or CSV list'),
                          ),
                        const SizedBox(height: 30),
                      ],
                    ],
                  ),
                )
              : ListView.separated(
                  padding: EdgeInsets.fromLTRB(side, 0, side, 96),
                  itemCount: list.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 6),
                  itemBuilder: (context, i) {
                    final s = list[i];
                    return SmrtSurface(
                      padding: EdgeInsets.zero,
                      child: ListTile(
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
                        leading: ItemThumb(s.item),
                        title: Text(s.item.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                        subtitle: Text(
                          [
                            if (s.item.isGroup) '${sizes[s.item.id] ?? 0} sizes',
                            if (s.item.sku.isNotEmpty) s.item.sku,
                            if (s.item.category.isNotEmpty) s.item.category,
                            if (s.item.sku.isEmpty && s.item.category.isEmpty && !s.item.isGroup) s.item.unit,
                          ].join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(ctrl.formatMoney(s.item.salePrice), style: SmrtTheme.numeric(size: 14)),
                            const SizedBox(height: 3),
                            if (!s.item.isGroup) StockText(s),
                          ],
                        ),
                        onTap: () => openItem(context, s.item.id),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

/// The menu with everything that is done to stock or to many items at once.
class StockToolsButton extends StatelessWidget {
  const StockToolsButton({super.key});

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final hasItems = ctrl.items.isNotEmpty;
    final many = ctrl.godowns.length > 1;
    void page(Widget w) => openPage<void>(context, w);
    void sheet(Widget w) => showSmrtSheet<void>(context: context, builder: (_) => w);
    final tools = <(IconData, String, VoidCallback)>[
      if (hasItems && ctrl.canCreate) ...[
        (LucideIcons.slidersHorizontal, 'Add or take away stock',
            () => page(const StockPaperScreen(kind: StockPaperKind.adjustment))),
        (LucideIcons.clipboardList, 'Count the stock', () => page(const StockPaperScreen(kind: StockPaperKind.count))),
        if (many)
          (LucideIcons.arrowLeftRight, 'Move to another godown',
              () => page(const StockPaperScreen(kind: StockPaperKind.transfer))),
      ],
      if (hasItems) (LucideIcons.history, 'Stock papers', () => page(const StockPapersScreen())),
      if (hasItems && ctrl.canExport) (LucideIcons.barcode, 'Print barcode labels', () => page(const LabelsScreen())),
      if (hasItems && ctrl.canManageSettings) (LucideIcons.tags, 'Price lists', () => page(const PriceListsScreen())),
      if (ctrl.canCreate && ctrl.canEdit)
        (LucideIcons.fileUp, 'Import a list', () => page(const ItemImportScreen())),
      if (hasItems && ctrl.canExport)
        (LucideIcons.fileDown, 'Export the list', () => runWithFeedback(context, () => exportItemList(ctrl))),
      if (ctrl.canManageSettings) (LucideIcons.warehouse, 'Godowns and shops', () => sheet(const GodownsSheet())),
      if (ctrl.canManageSettings)
        (LucideIcons.settings, 'Stock settings', () => sheet(const StockSettingsSheet())),
    ];
    if (tools.isEmpty) return const SizedBox.shrink();
    return PopupMenuButton<int>(
      tooltip: 'Stock tools',
      icon: const Icon(LucideIcons.ellipsisVertical, size: 19),
      onSelected: (i) => tools[i].$3(),
      itemBuilder: (_) => [
        for (final (i, (icon, label, _)) in tools.indexed)
          PopupMenuItem(
            value: i,
            child: Row(
              children: [
                Icon(icon, size: 17, color: context.colors.brand),
                const SizedBox(width: 12),
                Flexible(child: Text(label)),
              ],
            ),
          ),
      ],
    );
  }
}

/// Items that should be bought now.
List<ItemStock> itemsRunningLow(LedgerController ctrl) => [for (final s in ctrl.items) if (s.isLow) s];
