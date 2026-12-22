import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/constants/accounting_constants.dart';
import '../../core/device/scanner.dart';
import '../../core/models/bill_draft.dart';
import '../../core/models/item.dart';
import '../../core/models/money.dart';
import '../../core/models/stock.dart';
import '../../core/state/ledger_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/attachments.dart';
import '../../core/models/custom_field.dart';
import '../widgets/common_widgets.dart';
import '../widgets/custom_fields.dart';
import '../widgets/item_widgets.dart';
import '../widgets/page_frame.dart';
import '../widgets/sheet_parts.dart';

/// Adds or changes an item. Returns its id.
class ItemFormScreen extends StatefulWidget {
  final Item? existing;
  final String initialName;

  /// What a line on a bill already says about it.
  final BillLine? fromLine;
  const ItemFormScreen({super.key, this.existing, this.initialName = '', this.fromLine});

  @override
  State<ItemFormScreen> createState() => _ItemFormScreenState();
}

class _ItemFormScreenState extends State<ItemFormScreen> {
  final _t = <String, TextEditingController>{};
  TextEditingController _text(String name) => _t[name] ??= TextEditingController();
  String _value(String name) => _t[name]?.text.trim() ?? '';

  late bool _isService, _isGroup, _tracksStock, _tracksBatches, _tracksSerials;
  late String _unit;
  late RateBps _gst;
  late LineTaxKind _kind;
  String? _image;
  final List<(TextEditingController holds, TextEditingController price, TextEditingController code, String unit)>
      _units = [];
  List<RecipePart> _recipe = [];
  DateTime _openingDate = DateTime.now();
  DateTime? _openingExpiry;
  bool _started = false, _changed = false, _saving = false;

  static String _amount(Money m) => m.isZero ? '' : m.toInputString(trimZeroDecimals: true);
  static String _pct(RateBps r) => r.bps == 0 ? '' : r.format(showPercentSign: false);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    final ctrl = LedgerScope.of(context);
    final l = widget.fromLine;
    final i = widget.existing ??
        Item(
          name: l?.name ?? widget.initialName,
          hsn: l?.hsn ?? '',
          unit: (l?.unit ?? '').isEmpty ? 'PCS' : l!.unit,
          salePrice: l?.rate ?? Money.zero,
          gstRate: l?.gstRate ?? (ctrl.gstEnabled ? const RateBps(1800) : RateBps.zero),
          taxKind: l?.taxKind ?? LineTaxKind.taxable,
        );
    _isService = i.isService;
    _isGroup = i.isGroup;
    _tracksStock = i.tracksStock || i.isGroup;
    _tracksBatches = i.tracksBatches;
    _tracksSerials = i.tracksSerials;
    _unit = i.unit;
    _gst = i.gstRate;
    _kind = i.taxKind;
    if (i.id.isNotEmpty) {
      _recipe = ctrl.getRecipe(i.id);
      _image = i.hasImage ? ctrl.getItemImage(i.id) : '';
    }
    for (final u in i.otherUnits) {
      _units.add((
        TextEditingController(text: u.holds.format()),
        TextEditingController(text: u.salePrice == null ? '' : _amount(u.salePrice!)),
        TextEditingController(text: u.barcode),
        u.unit,
      ));
    }
    final texts = {
      'name': i.name,
      'sku': i.sku,
      'barcode': i.barcode,
      'hsn': i.hsn,
      'category': i.category,
      'sale': _amount(i.salePrice),
      'purchase': _amount(i.purchasePrice),
      'mrp': _amount(i.mrp),
      'cess': _pct(i.cessRate),
      'cessPerUnit': _amount(i.cessPerUnit),
      'about': i.description,
      'reorder': i.reorderLevel.milli == 0 ? '' : i.reorderLevel.format(),
      'reorderQty': i.reorderQty.milli == 0 ? '' : i.reorderQty.format(),
      'makes': i.recipeMakes.format(),
      'extra': _amount(i.recipeExtraCost),
    };
    texts.forEach((name, value) => _text(name).text = value);
  }

  @override
  void dispose() {
    _own.dispose();
    for (final c in _t.values) {
      c.dispose();
    }
    for (final (a, b, c, _) in _units) {
      a.dispose();
      b.dispose();
      c.dispose();
    }
    super.dispose();
  }

  void _edit(VoidCallback change) => setState(() {
        change();
        _changed = true;
      });

  Money _money(String name) => Money.tryParse(_value(name)) ?? Money.zero;
  QtyMilli _quantity(String name) => QtyMilli.tryParse(_value(name)) ?? QtyMilli.zero;

  List<String> get _sizes {
    final first = _split('sizes'), second = _split('colours');
    if (first.isEmpty) return second;
    if (second.isEmpty) return first;
    return [for (final b in second) for (final a in first) '$b, $a'];
  }

  List<String> _split(String name) =>
      [for (final p in _value(name).split(',')) if (p.trim().isNotEmpty) p.trim()];

  late final _own = CustomFieldDraft(widget.existing?.id);

  Future<void> _save(LedgerController ctrl) async {
    if (_saving) return;
    FocusScope.of(context).unfocus();
    if (_value('name').isEmpty) {
      showSmrtSnack(context, 'Give the item a name.', isError: true);
      return;
    }
    final old = widget.existing;
    final item = Item(
      id: old?.id ?? '',
      name: _value('name'),
      sku: _value('sku'),
      barcode: _value('barcode'),
      hsn: _value('hsn'),
      isService: _isService,
      category: _value('category'),
      unit: _unit,
      otherUnits: [
        for (final (holds, price, code, unit) in _units)
          ItemUnit(
            unit: unit,
            holds: QtyMilli.tryParse(holds.text.trim()) ?? QtyMilli.zero,
            barcode: code.text.trim(),
            salePrice: Money.tryParse(price.text.trim()),
          ),
      ],
      purchasePrice: _money('purchase'),
      salePrice: _money('sale'),
      mrp: _money('mrp'),
      gstRate: _kind == LineTaxKind.taxable ? _gst : RateBps.zero,
      cessRate: RateBps.tryParse(_value('cess')) ?? RateBps.zero,
      cessPerUnit: _money('cessPerUnit'),
      taxKind: _kind,
      description: _value('about'),
      tracksStock: _tracksStock && !_isService,
      tracksBatches: _tracksBatches,
      tracksSerials: _tracksSerials,
      reorderLevel: _quantity('reorder'),
      reorderQty: _quantity('reorderQty'),
      groupId: old?.groupId,
      variant: old?.variant ?? '',
      isGroup: _isGroup,
      recipeMakes: _quantity('makes').milli > 0 ? _quantity('makes') : QtyMilli.one,
      recipeExtraCost: _money('extra'),
    );
    final opening = _quantity('opening');
    setState(() => _saving = true);
    String? id;
    final ok = await runWithFeedback(
      context,
      () async => id = await ctrl.saveItem(
        item,
        ownFields: _own.changed,
        image: _image,
        recipe: _isService || _isGroup ? null : _recipe,
        sizes: _isGroup ? _sizes : const [],
        opening: old != null || opening.milli <= 0 || !item.tracksStock || _isGroup
            ? null
            : (
                date: _openingDate,
                lines: [
                  StockLine(
                    itemId: '',
                    quantity: opening,
                    unitCost: Money.tryParse(_value('openingCost')) ??
                        (item.purchasePrice.isPositive ? item.purchasePrice : null),
                    batchNo: _value('openingBatch'),
                    batchExpiry: _openingExpiry,
                    serials: _value('openingSerials')
                        .split(RegExp(r'[,\n]'))
                        .map((s) => s.trim())
                        .where((s) => s.isNotEmpty)
                        .toList(),
                  ),
                ],
              ),
      ),
      success: '${item.name} saved.',
    );
    if (!mounted) return;
    setState(() {
      _saving = false;
      if (ok) _changed = false;
    });
    if (ok) WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? Navigator.of(context).pop(id) : null);
  }

  Future<void> _addUnit() async {
    final unit = await showSmrtSheet<String>(
      context: context,
      builder: (ctx) => ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(10, 16, 10, 20),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: Text('Which other unit?', style: Theme.of(ctx).textTheme.titleLarge),
          ),
          for (final u in kItemUnits)
            if (u != _unit && _units.every((e) => e.$4 != u))
              ListTile(title: Text(u), onTap: () => Navigator.of(ctx).pop(u)),
        ],
      ),
    );
    if (unit != null) {
      _edit(() => _units.add((TextEditingController(), TextEditingController(), TextEditingController(), unit)));
    }
  }

  Future<void> _addPart(LedgerController ctrl) async {
    final id = await showSmrtSheet<String>(
      context: context,
      builder: (_) => ItemPickerSheet(
        title: 'Which part?',
        where: (s) => s.item.tracksStock && s.item.id != widget.existing?.id && _recipe.every((p) => p.itemId != s.item.id),
      ),
    );
    if (id != null) _edit(() => _recipe = [..._recipe, (itemId: id, quantity: QtyMilli.one)]);
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final c = context.colors;
    final text = Theme.of(context).textTheme;
    final symbol = '${ctrl.profile.currencySymbol} ';
    final isNew = widget.existing == null;
    final isSize = widget.existing?.groupId != null;
    const decimal = TextInputType.numberWithOptions(decimal: true);
    Widget gap([double h = 10]) => SizedBox(height: h);
    Widget field(
      String name,
      String label, {
      String? helper,
      String? hint,
      TextInputType? keyboard,
      int lines = 1,
      String? prefix,
      String? suffix,
      Widget? button,
      TextCapitalization caps = TextCapitalization.none,
      bool autofocus = false,
    }) =>
        TextField(
          controller: _text(name),
          autofocus: autofocus,
          keyboardType: keyboard,
          maxLines: lines,
          textCapitalization: caps,
          onChanged: (_) => _edit(() {}),
          decoration: InputDecoration(
            labelText: label,
            hintText: hint,
            helperText: helper,
            helperMaxLines: 2,
            prefixText: prefix,
            suffixText: suffix,
            suffixIcon: button,
          ),
        );
    Widget toggle(String title, String? about, bool value, ValueChanged<bool>? onChanged) => SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          value: value,
          onChanged: onChanged,
          title: Text(title, style: const TextStyle(fontSize: 13.5)),
          subtitle: about == null ? null : Text(about, style: text.bodySmall),
        );
    final categories = {for (final s in ctrl.items) if (s.item.category.isNotEmpty) s.item.category}.toList()..sort();

    return PageFrame(
      title: isNew ? 'New item' : 'Change ${widget.existing!.name}',
      hasUnsavedTyping: _changed && !_saving,
      onSave: _saving ? null : () => _save(ctrl),
      bottom: FilledButton(
        onPressed: _saving ? null : () => _save(ctrl),
        child: Text(_saving ? 'Saving…' : 'Save'),
      ),
      children: [
        if (isNew) ...[
          SegmentedButton<int>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: 0, label: Text('Goods')),
              ButtonSegment(value: 1, label: Text('With sizes')),
              ButtonSegment(value: 2, label: Text('Service')),
            ],
            selected: {_isService ? 2 : (_isGroup ? 1 : 0)},
            onSelectionChanged: (s) => _edit(() {
              _isGroup = s.first == 1;
              _isService = s.first == 2;
            }),
          ),
          gap(14),
        ],
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            PictureField(label: 'Photo', base64: _image ?? '', onChanged: (v) => _edit(() => _image = v)),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                children: [
                  if (isSize)
                    InputDecorator(
                      decoration: const InputDecoration(labelText: 'Name', enabled: false),
                      child: Text(widget.existing!.name),
                    )
                  else
                    field('name', 'Name *', caps: TextCapitalization.sentences, autofocus: isNew && _value('name').isEmpty),
                  gap(),
                  DropdownButtonFormField<String>(
                    key: ValueKey(_unit),
                    initialValue: _unit,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Unit'),
                    items: [for (final u in {...kItemUnits, _unit}) DropdownMenuItem(value: u, child: Text(u))],
                    onChanged: isSize ? null : (v) => _edit(() => _unit = v ?? _unit),
                  ),
                ],
              ),
            ),
          ],
        ),
        gap(),
        FieldRow(children: [
          field(
            'sale',
            ctrl.gstEnabled && ctrl.billSettings.pricesIncludeTax ? 'Sale price with GST' : 'Sale price',
            keyboard: decimal,
            prefix: symbol,
          ),
          if (ctrl.canSeeCosts || isNew) field('purchase', 'Purchase price', keyboard: decimal, prefix: symbol),
        ]),
        if (_isGroup) ...[
          gap(14),
          Text('Sizes and colours', style: text.titleSmall),
          gap(6),
          FieldRow(children: [
            field('sizes', 'Sizes', hint: 'S, M, L', caps: TextCapitalization.characters),
            field('colours', 'Colours or kinds', hint: 'Red, Blue', caps: TextCapitalization.words),
          ]),
          gap(6),
          Text(
            _sizes.isEmpty
                ? 'Separate them with commas. Each combination gets its own stock and price.'
                : 'Adds ${_sizes.length}: ${_sizes.take(6).map((s) => '${_value('name')} $s').join(' · ')}${_sizes.length > 6 ? ' …' : ''}',
            style: text.bodySmall,
          ),
        ],
        if (ctrl.gstEnabled && !isSize) ...[
          gap(16),
          Text('GST', style: text.labelSmall),
          gap(6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final r in ctrl.gstRatesFor(DateTime.now()))
                ChoiceChip(
                  label: Text(RateBps(r.bps).format()),
                  selected: _kind == LineTaxKind.taxable && _gst.bps == r.bps,
                  onSelected: (_) => _edit(() {
                    _kind = LineTaxKind.taxable;
                    _gst = RateBps(r.bps);
                  }),
                ),
              for (final k in [LineTaxKind.exempt, LineTaxKind.nonGst])
                ChoiceChip(
                  label: Text(k.label),
                  selected: _kind == k,
                  onSelected: (_) => _edit(() => _kind = k),
                ),
            ],
          ),
          if (_kind == LineTaxKind.taxable && !ctrl.gstRatesFor(DateTime.now()).any((r) => r.bps == _gst.bps)) ...[
            gap(8),
            SheetNote('${_gst.format()} is not a GST rate today. Choose the new one.', warning: true),
          ],
          gap(12),
          field('hsn', _isService ? 'SAC code' : 'HSN code', keyboard: TextInputType.number),
        ],
        if (!_isService && !_isGroup) ...[
          gap(14),
          toggle(
            'Count the stock',
            _tracksStock ? 'Bills change it by themselves' : 'For goods you do not want to count',
            _tracksStock,
            (v) => _edit(() => _tracksStock = v),
          ),
          if (_tracksStock && isNew) ...[
            gap(4),
            FieldRow(children: [
              field('opening', 'In stock now', keyboard: decimal, suffix: _unit),
              field('openingCost', 'What one cost', keyboard: decimal, prefix: symbol, hint: _value('purchase')),
            ]),
            if (_quantity('opening').milli > 0) ...[
              gap(),
              DateButton(
                label: 'As on',
                date: _openingDate,
                last: DateTime.now(),
                onPicked: (d) => _edit(() => _openingDate = d),
              ),
              if (_tracksBatches) ...[
                gap(),
                FieldRow(children: [
                  field('openingBatch', 'Batch number *', caps: TextCapitalization.characters),
                  DateButton(
                    label: 'Expires on',
                    date: _openingExpiry,
                    onPicked: (d) => _edit(() => _openingExpiry = d),
                    onCleared: () => _edit(() => _openingExpiry = null),
                  ),
                ]),
              ],
              if (_tracksSerials) ...[
                gap(),
                field('openingSerials', 'Serial numbers *', lines: 3, helper: 'One for each piece, on its own line'),
              ],
            ],
          ],
          if (_tracksStock) ...[
            gap(),
            FieldRow(children: [
              field('reorder', 'Warn at', keyboard: decimal, suffix: _unit),
              field('reorderQty', 'Then buy', keyboard: decimal, suffix: _unit),
            ]),
          ],
        ],
        gap(4),
        MoreOptions(
          title: 'Codes and category',
          initiallyOpen: _value('barcode').isNotEmpty || _value('sku').isNotEmpty || _value('category').isNotEmpty,
          children: [
            FieldRow(children: [
              if (!_isGroup)
                field(
                  'barcode',
                  'Barcode',
                  button: !CodeScanner.hasCamera
                      ? null
                      : IconButton(
                          tooltip: 'Scan a barcode',
                          onPressed: () async {
                            final code = await CodeScanner.scan(context);
                            if (code != null) _edit(() => _text('barcode').text = code);
                          },
                          icon: const Icon(LucideIcons.scanBarcode, size: 18),
                        ),
                ),
              field('sku', 'Your own code', caps: TextCapitalization.characters),
            ]),
            gap(),
            if (!isSize) field('category', 'Category', caps: TextCapitalization.sentences),
            if (categories.isNotEmpty && !isSize) ...[
              gap(6),
              Wrap(
                spacing: 6,
                children: [
                  for (final name in categories.take(8))
                    ActionChip(label: Text(name), onPressed: () => _edit(() => _text('category').text = name)),
                ],
              ),
            ],
          ],
        ),
        if (!_isGroup && !_isService)
          MoreOptions(
            title: 'Other units, such as a box',
            initiallyOpen: _units.isNotEmpty,
            children: [
              for (final (i, u) in _units.indexed) ...[
                SmrtSurface(
                  padding: const EdgeInsets.fromLTRB(12, 8, 6, 12),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          Expanded(child: Text('1 ${u.$4} =', style: text.titleSmall)),
                          IconButton(
                            tooltip: 'Remove this unit',
                            onPressed: () => _edit(() => _units.removeAt(i)),
                            icon: Icon(LucideIcons.trash2, size: 16, color: c.debit),
                          ),
                        ],
                      ),
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: FieldRow(minWidth: 130, children: [
                          for (final (controller, label, prefix, suffix) in [
                            (u.$1, 'How many *', null, _unit),
                            (u.$2, 'Its own price', symbol, null),
                            (u.$3, 'Its barcode', null, null),
                          ])
                            TextField(
                              controller: controller,
                              keyboardType: controller == u.$3 ? null : decimal,
                              onChanged: (_) => _edit(() {}),
                              decoration: InputDecoration(labelText: label, prefixText: prefix, suffixText: suffix),
                            ),
                        ]),
                      ),
                    ],
                  ),
                ),
                gap(8),
              ],
              OutlinedButton.icon(
                onPressed: _addUnit,
                icon: const Icon(LucideIcons.plus, size: 15),
                label: const Text('Add a unit'),
              ),
            ],
          ),
        if (!_isGroup && !_isService && _tracksStock)
          MoreOptions(
            title: 'Batches and serial numbers',
            initiallyOpen: _tracksBatches || _tracksSerials,
            children: [
              toggle('Keep by batch, with an expiry date', 'For medicine, food and cosmetics', _tracksBatches,
                  (v) => _edit(() => _tracksBatches = v)),
              toggle('Each piece has a serial number', 'For phones (IMEI), machines and jewellery', _tracksSerials,
                  (v) => _edit(() => _tracksSerials = v)),
            ],
          ),
        if (!_isGroup && !_isService && _tracksStock)
          MoreOptions(
            title: 'Made from other items',
            initiallyOpen: _recipe.isNotEmpty,
            children: [
              Text('What goes into it. Making it takes these from the stock.', style: text.bodySmall),
              gap(8),
              for (final (i, p) in _recipe.indexed)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(
                    children: [
                      Expanded(child: Text(ctrl.getItem(p.itemId)?.name ?? '', maxLines: 2, overflow: TextOverflow.ellipsis)),
                      const SizedBox(width: 10),
                      SizedBox(
                        width: 120,
                        child: TextFormField(
                          key: ValueKey(p.itemId),
                          initialValue: p.quantity.format(),
                          keyboardType: decimal,
                          onChanged: (v) => _edit(() => _recipe = [
                                for (final (j, q) in _recipe.indexed)
                                  j == i ? (itemId: q.itemId, quantity: QtyMilli.tryParse(v) ?? QtyMilli.zero) : q,
                              ]),
                          decoration: InputDecoration(suffixText: ctrl.getItem(p.itemId)?.unit, isDense: true),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Remove this part',
                        onPressed: () => _edit(() => _recipe = [..._recipe]..removeAt(i)),
                        icon: Icon(LucideIcons.trash2, size: 16, color: c.debit),
                      ),
                    ],
                  ),
                ),
              OutlinedButton.icon(
                onPressed: () => _addPart(ctrl),
                icon: const Icon(LucideIcons.plus, size: 15),
                label: const Text('Add a part'),
              ),
              if (_recipe.isNotEmpty) ...[
                gap(12),
                FieldRow(children: [
                  field('makes', 'This makes', keyboard: decimal, suffix: _unit),
                  field('extra', 'Other cost, such as labour', keyboard: decimal, prefix: symbol),
                ]),
              ],
            ],
          ),
        MoreOptions(
          initiallyOpen: _value('about').isNotEmpty || _value('mrp').isNotEmpty || _value('cess').isNotEmpty,
          children: [
            FieldRow(children: [
              field('mrp', 'MRP', keyboard: decimal, prefix: symbol),
              if (ctrl.gstEnabled) field('cess', 'Cess', keyboard: decimal, suffix: '%'),
              if (ctrl.gstEnabled) field('cessPerUnit', 'Cess per $_unit', keyboard: decimal, prefix: symbol),
            ]),
            gap(),
            field('about', 'Description, printed on bills', lines: 2, caps: TextCapitalization.sentences),
            CustomFieldInputs(record: RecordKind.item, draft: _own, onChanged: () => _edit(() {})),
          ],
        ),
      ],
    );
  }
}
