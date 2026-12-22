import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/models/item.dart';
import '../../core/models/money.dart';
import '../../core/models/stock.dart';
import '../../core/state/ledger_controller.dart';
import '../../core/utils/date_helpers.dart';
import '../l10n/material.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';
import '../widgets/item_widgets.dart';
import '../widgets/page_frame.dart';
import '../widgets/sheet_parts.dart';

class _Row {
  final Item item;
  final quantity = TextEditingController();
  final cost = TextEditingController();
  final batch = TextEditingController();
  final serials = TextEditingController();
  DateTime? expiry;
  _Row(this.item, [String q = '']) {
    quantity.text = q;
  }

  void dispose() {
    for (final c in [quantity, cost, batch, serials]) {
      c.dispose();
    }
  }
}

/// Changes stock without a bill: adding or taking away, moving, making from parts, counting.
class StockPaperScreen extends StatefulWidget {
  final StockPaperKind kind;
  final String? itemId;
  const StockPaperScreen({super.key, required this.kind, this.itemId});

  @override
  State<StockPaperScreen> createState() => _StockPaperScreenState();
}

class _StockPaperScreenState extends State<StockPaperScreen> {
  final List<_Row> _rows = [];
  final _reason = TextEditingController();
  final _extra = TextEditingController();
  DateTime _date = DateTime.now();
  String? _from, _to;
  bool _takeAway = true;
  bool _started = false, _changed = false, _saving = false;

  StockPaperKind get _kind => widget.kind;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    final ctrl = LedgerScope.of(context);
    _from = ctrl.godowns.firstOrNull?.id;
    _to = ctrl.godowns.where((g) => g.id != _from).firstOrNull?.id;
    final item = widget.itemId == null ? null : ctrl.getItem(widget.itemId!);
    if (item == null) return;
    _rows.add(_Row(item, _kind == StockPaperKind.production ? item.recipeMakes.format() : ''));
    if (_kind == StockPaperKind.production) {
      for (final p in ctrl.getRecipe(item.id)) {
        _rows.add(_Row(ctrl.getItem(p.itemId)!, p.quantity.format()));
      }
      _extra.text = item.recipeExtraCost.isZero ? '' : item.recipeExtraCost.toInputString(trimZeroDecimals: true);
    }
  }

  @override
  void dispose() {
    for (final r in _rows) {
      r.dispose();
    }
    _reason.dispose();
    _extra.dispose();
    super.dispose();
  }

  void _edit(VoidCallback change) => setState(() {
        change();
        _changed = true;
      });

  /// Making more or fewer changes all parts with it.
  void _scaleParts(LedgerController ctrl) {
    final made = QtyMilli.tryParse(_rows.first.quantity.text) ?? QtyMilli.zero;
    final item = _rows.first.item;
    final recipe = {for (final p in ctrl.getRecipe(item.id)) p.itemId: p.quantity.milli};
    int scale(int one) => (one * made.milli / item.recipeMakes.milli).round();
    for (final r in _rows.skip(1)) {
      if (recipe[r.item.id] case final q?) r.quantity.text = QtyMilli(scale(q)).format();
    }
    if (item.recipeExtraCost.isPositive) {
      _extra.text = Money.paise(scale(item.recipeExtraCost.paise)).toInputString(trimZeroDecimals: true);
    }
  }

  Future<void> _addItem(LedgerController ctrl) async {
    final id = await showSmrtSheet<String>(
      context: context,
      builder: (_) => ItemPickerSheet(where: (s) => s.item.tracksStock),
    );
    if (id == null || !mounted) return;
    final item = ctrl.getItem(id)!;
    if (!item.tracksBatches && _rows.any((r) => r.item.id == id)) {
      showSmrtSnack(context, '${item.name} is in the list already.', isError: true);
      return;
    }
    _edit(() => _rows.add(_Row(item)));
  }

  bool get _comesIn => _kind == StockPaperKind.adjustment && !_takeAway;

  Future<void> _save(LedgerController ctrl) async {
    if (_saving) return;
    FocusScope.of(context).unfocus();
    final lines = <StockLine>[];
    for (final r in _rows) {
      final q = QtyMilli.tryParse(r.quantity.text.trim());
      if (q == null || q.milli < 0 || (q.milli == 0 && _kind != StockPaperKind.count)) {
        showSmrtSnack(context, 'Enter how many ${r.item.unit} of ${r.item.name}.', isError: true);
        return;
      }
      lines.add(StockLine(
        itemId: r.item.id,
        quantity: _kind == StockPaperKind.adjustment && _takeAway ? QtyMilli(-q.milli) : q,
        unitCost: _comesIn ? Money.tryParse(r.cost.text.trim()) : null,
        batchNo: r.batch.text.trim(),
        batchExpiry: r.expiry,
        serials: r.serials.text.split(RegExp(r'[,\n]')).map((s) => s.trim()).where((s) => s.isNotEmpty).toList(),
      ));
    }
    if (lines.isEmpty) {
      showSmrtSnack(context, 'Add at least one item.', isError: true);
      return;
    }
    setState(() => _saving = true);
    final ok = await runWithFeedback(
      context,
      () => ctrl.saveStockPaper(
        kind: _kind,
        date: _date,
        lines: lines,
        godownId: _from,
        toGodownId: _kind == StockPaperKind.transfer ? _to : null,
        reason: _reason.text,
        extraCost: Money.tryParse(_extra.text.trim()) ?? Money.zero,
      ),
      success: 'Stock changed.',
    );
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
    final c = context.colors;
    final text = Theme.of(context).textTheme;
    final places = ctrl.godowns;
    final here = {for (final s in ctrl.itemsIn(places.length > 1 ? _from : null)) s.item.id: s.onHand};
    const gap = SizedBox(height: 10);
    Widget place(String label, String? value, ValueChanged<String?> onChanged) => DropdownButtonFormField<String>(
          key: ValueKey('$label$value'),
          initialValue: value,
          isExpanded: true,
          decoration: InputDecoration(labelText: label),
          items: [for (final g in places) DropdownMenuItem(value: g.id, child: PlainText(g.name, overflow: TextOverflow.ellipsis))],
          onChanged: onChanged,
        );

    return PageFrame(
      title: switch (_kind) {
        StockPaperKind.adjustment => 'Add or take away stock',
        StockPaperKind.transfer => 'Move stock',
        StockPaperKind.production => 'Make ${_rows.firstOrNull?.item.name ?? ''}',
        StockPaperKind.count => 'Count the stock',
        StockPaperKind.opening => 'Opening stock',
      },
      hasUnsavedTyping: _changed && !_saving,
      onSave: _saving ? null : () => _save(ctrl),
      bottom: FilledButton(
        onPressed: _saving ? null : () => _save(ctrl),
        child: Text(_saving ? 'Saving…' : 'Save'),
      ),
      children: [
        if (_kind == StockPaperKind.adjustment) ...[
          SegmentedButton<bool>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: true, label: Text('Take away')),
              ButtonSegment(value: false, label: Text('Add')),
            ],
            selected: {_takeAway},
            onSelectionChanged: (s) => _edit(() => _takeAway = s.first),
          ),
          gap,
        ],
        if (_kind == StockPaperKind.count) ...[
          const SheetNote('Type what you really see on the shelf. The difference is booked for you.'),
          gap,
        ],
        FieldRow(children: [
          DateButton(label: 'Date', date: _date, last: DateTime.now(), onPicked: (d) => _edit(() => _date = d)),
          if (places.length > 1)
            place(_kind == StockPaperKind.transfer ? 'From' : 'Where', _from, (v) => _edit(() => _from = v)),
          if (_kind == StockPaperKind.transfer) place('To *', _to, (v) => _edit(() => _to = v)),
        ]),
        gap,
        TextField(
          controller: _reason,
          textCapitalization: TextCapitalization.sentences,
          onChanged: (_) => _edit(() {}),
          decoration: InputDecoration(labelText: _kind == StockPaperKind.adjustment ? 'Why' : 'Note'),
        ),
        if (_kind == StockPaperKind.adjustment) ...[
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            children: [
              for (final why in _takeAway
                  ? const ['Damaged', 'Expired', 'Lost', 'Used by us', 'Free sample']
                  : const ['Found', 'Forgotten before', 'Free from supplier'])
                ActionChip(label: Text(why), onPressed: () => _edit(() => _reason.text = why)),
            ],
          ),
        ],
        const SizedBox(height: 14),
        for (final (i, r) in _rows.indexed) ...[
          if (_kind == StockPaperKind.production && i == 1)
            Padding(padding: const EdgeInsets.fromLTRB(2, 6, 2, 6), child: Text('Uses', style: text.titleSmall)),
          SmrtSurface(
            padding: const EdgeInsets.fromLTRB(12, 10, 6, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    ItemThumb(r.item, size: 34),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          PlainText(r.item.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: text.titleSmall),
                          Text('${quantityText(here[r.item.id] ?? QtyMilli.zero, r.item.unit)} there now', style: text.bodySmall),
                        ],
                      ),
                    ),
                    SizedBox(
                      width: 118,
                      child: TextField(
                        controller: r.quantity,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        textAlign: TextAlign.end,
                        onChanged: (_) => _edit(() {
                          if (_kind == StockPaperKind.production && i == 0) _scaleParts(ctrl);
                        }),
                        decoration: InputDecoration(
                          labelText: _kind == StockPaperKind.count ? 'Counted' : 'How many',
                          suffixText: r.item.unit,
                          isDense: true,
                        ),
                      ),
                    ),
                    if (_kind != StockPaperKind.production || i > 0)
                      IconButton(
                        tooltip: 'Remove ${r.item.name}',
                        onPressed: () => _edit(() => _rows.removeAt(i).dispose()),
                        icon: Icon(LucideIcons.trash2, size: 16, color: c.debit),
                      ),
                  ],
                ),
                if (_kind == StockPaperKind.count)
                  if (QtyMilli.tryParse(r.quantity.text.trim()) case final counted? when !r.item.tracksBatches)
                    _difference(context, counted.milli - (here[r.item.id]?.milli ?? 0), r.item.unit),
                if (r.item.tracksBatches || r.item.tracksSerials || (_comesIn && ctrl.canSeeCosts)) ...[
                  gap,
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: FieldRow(children: [
                      if (_comesIn && ctrl.canSeeCosts)
                        TextField(
                          controller: r.cost,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          onChanged: (_) => _edit(() {}),
                          decoration: InputDecoration(
                            labelText: 'What one cost',
                            prefixText: '${ctrl.profile.currencySymbol} ',
                          ),
                        ),
                      if (r.item.tracksBatches)
                        BatchField(
                          item: r.item,
                          godownId: _from,
                          controller: r.batch,
                          canBeNew: _comesIn || _kind == StockPaperKind.count || (_kind == StockPaperKind.production && i == 0),
                          onChanged: () => _edit(() {}),
                        ),
                      if (r.item.tracksBatches && (_comesIn || (_kind == StockPaperKind.production && i == 0)))
                        DateButton(
                          label: 'Expires on',
                          date: r.expiry,
                          onPicked: (d) => _edit(() => r.expiry = d),
                          onCleared: () => _edit(() => r.expiry = null),
                        ),
                      if (r.item.tracksSerials && _kind != StockPaperKind.count)
                        TextField(
                          controller: r.serials,
                          maxLines: 3,
                          minLines: 1,
                          onChanged: (_) => _edit(() {}),
                          decoration: const InputDecoration(labelText: 'Serial numbers *', helperText: 'One on each line'),
                        ),
                    ]),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 8),
        ],
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              onPressed: () => _addItem(ctrl),
              icon: const Icon(LucideIcons.plus, size: 15),
              label: Text(_kind == StockPaperKind.production ? 'Add a part' : 'Add an item'),
            ),
            if (_kind == StockPaperKind.count && _rows.isEmpty)
              OutlinedButton.icon(
                onPressed: () => _edit(() {
                  for (final s in ctrl.items) {
                    if (s.item.tracksStock && !s.item.tracksBatches && !s.item.tracksSerials) _rows.add(_Row(s.item));
                  }
                }),
                icon: const Icon(LucideIcons.clipboardList, size: 15),
                label: const Text('List everything'),
              ),
            if (_kind == StockPaperKind.count && _rows.any((r) => r.quantity.text.trim().isEmpty) && _rows.length > 1)
              TextButton(
                onPressed: () => _edit(() => _rows.removeWhere((r) => r.quantity.text.trim().isEmpty)),
                child: const Text('Leave out what I did not count'),
              ),
          ],
        ),
        if (_kind == StockPaperKind.production && ctrl.canSeeCosts) ...[
          const SizedBox(height: 14),
          TextField(
            controller: _extra,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            onChanged: (_) => _edit(() {}),
            decoration: InputDecoration(
              labelText: 'Other cost, such as labour',
              prefixText: '${ctrl.profile.currencySymbol} ',
              helperText: 'Becomes part of what the finished goods cost',
            ),
          ),
        ],
      ],
    );
  }

  Widget _difference(BuildContext context, int milli, String unit) {
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Text(
        milli == 0
            ? 'As expected'
            : milli > 0
                ? '${quantityText(QtyMilli(milli), unit)} more than expected'
                : '${quantityText(QtyMilli(-milli), unit)} missing',
        style: TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w600,
          color: milli == 0 ? c.credit : (milli > 0 ? c.warning : c.debit),
        ),
      ),
    );
  }
}

/// Chooses a batch that is there, or takes the number of a new one.
class BatchField extends StatelessWidget {
  final Item item;
  final String? godownId;
  final TextEditingController controller;
  final bool canBeNew;
  final VoidCallback onChanged;
  const BatchField({
    super.key,
    required this.item,
    this.godownId,
    required this.controller,
    required this.canBeNew,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final batches = LedgerScope.of(context).getBatches(item.id, godownId: godownId);
    if (canBeNew) {
      return TextField(
        controller: controller,
        textCapitalization: TextCapitalization.characters,
        onChanged: (_) => onChanged(),
        decoration: InputDecoration(
          labelText: 'Batch number *',
          suffixIcon: batches.isEmpty
              ? null
              : PopupMenuButton<String>(
                  tooltip: 'Batches that are here',
                  icon: const Icon(LucideIcons.chevronDown, size: 16),
                  onSelected: (v) {
                    controller.text = v;
                    onChanged();
                  },
                  itemBuilder: (_) => [for (final b in batches) PopupMenuItem(value: b.batchNo, child: Text(_label(b)))],
                ),
        ),
      );
    }
    final known = batches.any((b) => b.batchNo == controller.text);
    return DropdownButtonFormField<String>(
      key: ValueKey('${controller.text}/${batches.length}'),
      initialValue: known ? controller.text : null,
      isExpanded: true,
      decoration: InputDecoration(
        labelText: 'Batch',
        helperText: batches.isEmpty ? 'None here' : null,
      ),
      hint: const Text('First to expire'),
      items: [
        for (final b in batches)
          DropdownMenuItem(value: b.batchNo, child: Text(_label(b), overflow: TextOverflow.ellipsis)),
      ],
      onChanged: (v) {
        controller.text = v ?? '';
        onChanged();
      },
    );
  }

  String _label(ItemBatch b) => [
        b.batchNo,
        quantityText(b.onHand, item.unit),
        if (b.expiry != null) '${b.isExpiredOn(DateTime.now()) ? 'EXPIRED' : 'exp.'} ${DateHelpers.shortDate.format(b.expiry!)}',
      ].join(' · ');
}

/// All stock papers, newest first. A wrong one can be cancelled.
class StockPapersScreen extends StatelessWidget {
  const StockPapersScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final c = context.colors;
    final papers = ctrl.getStockPapers();
    String amount(StockPaper p, StockLine l) {
      final item = ctrl.getItem(l.itemId);
      final q = quantityText(l.quantity, item?.unit ?? '');
      return switch (p.kind) {
        StockPaperKind.count =>
          '${item?.name}: counted $q, expected ${l.expected?.format() ?? '?'}',
        StockPaperKind.adjustment => '${item?.name}: ${l.quantity.milli > 0 ? '+' : ''}$q',
        _ => '${item?.name}: $q',
      };
    }

    return PageFrame(
      title: 'Stock papers',
      children: [
        if (papers.isEmpty)
          const EmptyStateView(
            icon: LucideIcons.clipboardList,
            title: 'No stock papers yet',
            description: 'Opening stock, adjustments, moves and counts are listed here. Bills change stock by themselves.',
          ),
        for (final p in papers)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: SmrtSurface(
              padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          p.kind == StockPaperKind.transfer
                              ? '${ctrl.godownName(p.godownId)} → ${ctrl.godownName(p.toGodownId)}'
                              : p.kind.label,
                          style: TextStyle(
                            fontWeight: FontWeight.w600,
                            decoration: p.isCancelled ? TextDecoration.lineThrough : null,
                          ),
                        ),
                        Text(
                          [
                            DateHelpers.shortDate.format(p.date),
                            p.docNo,
                            p.createdBy,
                            if (p.reason.isNotEmpty) p.reason,
                            if (p.isCancelled) 'cancelled',
                          ].join(' · '),
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                        const SizedBox(height: 4),
                        for (final l in p.lines.take(6)) Text(amount(p, l), style: const TextStyle(fontSize: 13)),
                        if (p.lines.length > 6)
                          Text('and ${p.lines.length - 6} more', style: Theme.of(context).textTheme.bodySmall),
                      ],
                    ),
                  ),
                  if (!p.isCancelled && ctrl.canDelete)
                    IconButton(
                      tooltip: 'Cancel ${p.docNo}',
                      icon: Icon(LucideIcons.undo2, size: 17, color: c.debit),
                      onPressed: () async {
                        final ok = await confirmAction(
                          context,
                          title: 'Cancel ${p.docNo}?',
                          message: 'The stock goes back to what it was without it. The paper stays in this list.',
                          action: 'Cancel it',
                          danger: true,
                        );
                        if (ok && context.mounted) {
                          await runWithFeedback(context, () => ctrl.cancelStockPaper(p.id), success: '${p.docNo} cancelled.');
                        }
                      },
                    ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
