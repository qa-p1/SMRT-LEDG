import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/constants/accounting_constants.dart';
import '../../core/device/scanner.dart';
import '../../core/models/bill_draft.dart';
import '../../core/models/item.dart';
import '../../core/models/money.dart';
import '../../core/state/ledger_controller.dart';
import '../../core/utils/date_helpers.dart';
import '../screens/stock_paper_screen.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';
import '../widgets/item_widgets.dart';
import '../widgets/page_frame.dart';
import '../widgets/keys.dart';
import '../widgets/sheet_parts.dart';

/// One item or extra charge of a bill.
class BillLineSheet extends StatefulWidget {
  final BillLine? existing;
  final bool isCharge;
  final VoucherType type;

  /// Whose prices to use, and where the goods are.
  final String? partyId;
  final String? godownId;
  final bool withGst;
  final bool taxInclusive;

  /// The day of the bill: it decides which GST rates there are.
  final DateTime day;
  final RateBps suggestedRate;
  final ValueChanged<BillLine> onSave;

  bool get forSale => type.isSalesSide;

  const BillLineSheet({
    super.key,
    this.existing,
    this.isCharge = false,
    required this.type,
    this.partyId,
    this.godownId,
    required this.withGst,
    this.taxInclusive = false,
    required this.day,
    required this.suggestedRate,
    required this.onSave,
  });

  @override
  State<BillLineSheet> createState() => _BillLineSheetState();
}

class _BillLineSheetState extends State<BillLineSheet> {
  late final TextEditingController _name = TextEditingController(text: widget.existing?.name ?? '');
  final _nameFocus = FocusNode();
  final _qty = TextEditingController(text: '1');
  final _rate = TextEditingController();
  final _hsn = TextEditingController();
  final _discount = TextEditingController();
  final _cess = TextEditingController();
  final _cessPerUnit = TextEditingController();
  final _about = TextEditingController();
  final _batch = TextEditingController();
  final _serials = TextEditingController();
  DateTime? _expiry;
  bool _keepAsItem = false;
  String _unit = 'PCS';
  String? _itemId;
  bool _discountInRupees = false;
  late RateBps _gst = widget.suggestedRate;
  LineTaxKind _kind = LineTaxKind.taxable;

  @override
  void initState() {
    super.initState();
    if (widget.existing != null) _fill(widget.existing!);
  }

  @override
  void dispose() {
    for (final c in [_name, _qty, _rate, _hsn, _discount, _cess, _cessPerUnit, _about, _batch, _serials]) {
      c.dispose();
    }
    _nameFocus.dispose();
    super.dispose();
  }

  static String _pct(RateBps r) => r.bps == 0 ? '' : r.format(showPercentSign: false);
  static String _amount(Money m) => m.isZero ? '' : m.toInputString(trimZeroDecimals: true);

  void _fill(BillLine l) {
    _itemId = l.itemId;
    _qty.text = l.quantity.format();
    _rate.text = _amount(l.rate);
    _hsn.text = l.hsn;
    _discountInRupees = l.discountRate.bps == 0 && l.discountFlat.isPositive;
    _discount.text = _discountInRupees ? _amount(l.discountFlat) : _pct(l.discountRate);
    _cess.text = _pct(l.cessRate);
    _cessPerUnit.text = _amount(l.cessPerUnit);
    _about.text = l.description;
    if (l.unit.isNotEmpty) _unit = l.unit;
    _batch.text = l.batchNo;
    _expiry = l.batchExpiry;
    _serials.text = l.serials.join('\n');
    _gst = l.gstRate;
    _kind = l.taxKind;
  }

  BillLine _line() => BillLine(
        itemId: _itemId,
        name: _name.text.trim(),
        description: _about.text.trim(),
        hsn: _hsn.text.trim(),
        quantity: widget.isCharge ? QtyMilli.one : QtyMilli.tryParse(_qty.text.trim()) ?? const QtyMilli(0),
        unit: widget.isCharge ? '' : _unit,
        rate: Money.tryParse(_rate.text.trim()) ?? Money.zero,
        discountRate:
            _discountInRupees ? RateBps.zero : RateBps.tryParse(_discount.text.trim()) ?? RateBps.zero,
        discountFlat:
            _discountInRupees ? Money.tryParse(_discount.text.trim()) ?? Money.zero : Money.zero,
        gstRate: widget.withGst && _kind == LineTaxKind.taxable ? _gst : RateBps.zero,
        cessRate: widget.withGst ? RateBps.tryParse(_cess.text.trim()) ?? RateBps.zero : RateBps.zero,
        cessPerUnit: widget.withGst ? Money.tryParse(_cessPerUnit.text.trim()) ?? Money.zero : Money.zero,
        taxKind: widget.withGst ? _kind : LineTaxKind.taxable,
        isCharge: widget.isCharge,
        batchNo: _batch.text.trim(),
        batchExpiry: _expiry,
        serials: _serials.text.split(RegExp(r'[,\n]')).map((s) => s.trim()).where((s) => s.isNotEmpty).toList(),
      );

  Item? _item(LedgerController ctrl) => _itemId == null ? null : ctrl.getItem(_itemId!);

  bool get _comesIn => widget.type.stockDirection > 0 || widget.type == VoucherType.purchaseOrder;

  void _choose(LedgerController ctrl, Item item, {String? unit, String? serial}) => setState(() {
        final qty = _qty.text;
        final serials = _itemId == item.id ? _serials.text.trim() : '';
        _fill(ctrl.lineFor(
          item,
          forSale: widget.forSale,
          withGst: widget.withGst,
          taxInclusive: widget.taxInclusive,
          unit: unit,
          partyId: widget.partyId,
        ));
        _qty.text = qty;
        if (item.tracksBatches && !_comesIn) {
          _batch.text = ctrl.getBatches(item.id, godownId: widget.godownId).firstOrNull?.batchNo ?? '';
        }
        if (serial != null) {
          _serials.text = [if (serials.isNotEmpty) serials, serial].join('\n');
          _qty.text = '${_serials.text.split('\n').length}';
        }
      });

  Future<void> _scan(LedgerController ctrl) async {
    final found = await scanItem(context);
    if (found != null && mounted) _choose(ctrl, found.item, unit: found.unit, serial: found.serial);
  }

  Future<void> _save({required bool another}) async {
    final ctrl = LedgerScope.of(context);
    var l = _line();
    final item = _item(ctrl);
    final moves = widget.type.stockDirection != 0 && (item?.tracksStock ?? false);
    final problem = l.name.isEmpty
        ? 'Write what it is.'
        : l.quantity.milli <= 0
            ? 'The quantity must be more than zero.'
            : Money.tryParse(_rate.text.trim()) == null || l.rate.isNegative
                ? 'Enter the ${widget.isCharge ? 'amount' : 'rate'}.'
                : l.discountRate.bps > 10000
                    ? 'The discount cannot be more than 100%.'
                    : moves && item!.tracksBatches && l.batchNo.isEmpty
                        ? 'Enter the batch.'
                        : moves && item!.tracksSerials && l.serials.length * 1000 != item.inMainUnit(l.quantity, l.unit).milli
                            ? 'Enter a serial number for each piece.'
                            : null;
    if (problem != null) {
      showSmrtSnack(context, problem, isError: true);
      setState(() => _problem = problem);
      return;
    }
    if (_keepAsItem && item == null) {
      String? id;
      final ok = await runWithFeedback(context, () async {
        id = await ctrl.saveItem(Item(
          name: l.name,
          hsn: l.hsn,
          unit: l.unit.isEmpty ? 'PCS' : l.unit,
          isService: l.hsn.startsWith('99'),
          salePrice: widget.forSale ? l.rate : Money.zero,
          purchasePrice: widget.forSale ? Money.zero : l.rate,
          gstRate: l.gstRate,
          cessRate: l.cessRate,
          cessPerUnit: l.cessPerUnit,
          taxKind: l.taxKind,
          description: l.description,
        ));
      });
      if (!ok || !mounted) return;
      l = BillLine.fromJson({...l.toJson(), 'itemId': id});
    }
    // "Enter the batch" must not cover the buttons below once it is entered.
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    widget.onSave(l);
    if (!another) {
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _problem = null;
      _itemId = null;
      _name.clear();
      _qty.text = '1';
      _expiry = null;
      _keepAsItem = false;
      for (final c in [_rate, _hsn, _discount, _cess, _cessPerUnit, _about, _batch, _serials]) {
        c.clear();
      }
      _discountInRupees = false;
      _added++;
    });
    _nameFocus.requestFocus();
  }

  String? _problem;
  int _added = 0;

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final c = context.colors;
    final symbol = '${ctrl.profile.currencySymbol} ';
    const decimal = TextInputType.numberWithOptions(decimal: true);
    final l = _line();
    final rates = ctrl.gstRatesFor(widget.day);
    final isOldRate = widget.withGst &&
        _kind == LineTaxKind.taxable &&
        !rates.any((r) => r.bps == _gst.bps);
    void redraw(String _) => setState(() {});
    final item = _item(ctrl);
    final there = item == null
        ? null
        : ctrl.itemsIn(ctrl.godowns.length > 1 ? widget.godownId : null).where((s) => s.item.id == item.id).firstOrNull;
    final needed = item?.inMainUnit(l.quantity, l.unit) ?? QtyMilli.zero;
    final last = item == null || widget.partyId == null || widget.existing != null
        ? null
        : ctrl.lastPriceFor(item.id, widget.partyId!, forSale: widget.forSale);

    return SaveKeys(
      onSave: () => _save(another: false),
      child: SheetBody(
      title: widget.isCharge
          ? 'Extra charge'
          : widget.existing == null
              ? 'Add an item'
              : 'Change the item',
      subtitle: _added == 0 ? null : '$_added added so far',
      children: [
        if (widget.isCharge)
          TextField(
            controller: _name,
            autofocus: widget.existing == null,
            textCapitalization: TextCapitalization.sentences,
            onChanged: redraw,
            decoration: const InputDecoration(labelText: 'What for *', hintText: 'Delivery, packing'),
          )
        else
          Autocomplete<Object>(
            focusNode: _nameFocus,
            textEditingController: _name,
            displayStringForOption: (o) => o is Item ? o.name : (o as BillLine).name,
            optionsBuilder: (v) {
              final q = v.text.trim().toLowerCase();
              if (q.isEmpty || item?.name.toLowerCase() == q) return const [];
              final items = [for (final s in ctrl.sellableItems) if (itemMatches(s.item, q)) s.item];
              final names = {for (final s in ctrl.items) s.item.name.toLowerCase()};
              return [
                ...items,
                for (final o in ctrl.itemsUsedBefore(forSale: widget.forSale))
                  if (o.name.toLowerCase().contains(q) && o.name.toLowerCase() != q && !names.contains(o.name.toLowerCase())) o,
              ].take(7);
            },
            onSelected: (o) {
              if (o is Item) return _choose(ctrl, o);
              setState(() {
                final qty = _qty.text;
                _fill(o as BillLine);
                _itemId = null;
                _discount.clear();
                _qty.text = qty;
              });
            },
            optionsViewBuilder: (_, onSelected, options) => Align(
              alignment: Alignment.topLeft,
              child: Material(
                elevation: 6,
                borderRadius: BorderRadius.circular(12),
                color: c.surface,
                clipBehavior: Clip.antiAlias,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 300, maxWidth: 480),
                  child: ListView(
                    shrinkWrap: true,
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    children: [
                      for (final o in options)
                        ListTile(
                          dense: true,
                          title: Text(o is Item ? o.name : (o as BillLine).name, maxLines: 1, overflow: TextOverflow.ellipsis),
                          subtitle: Text(o is Item
                              ? ctrl.formatMoney(widget.forSale ? o.salePrice : o.purchasePrice)
                              : 'From an earlier bill · ${ctrl.formatMoney((o as BillLine).rate)}'),
                          trailing: o is Item ? StockText(ctrl.stockOf(o.id)!) : null,
                          onTap: () => onSelected(o),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            fieldViewBuilder: (_, controller, focus, submit) => TextField(
              controller: controller,
              focusNode: focus,
              autofocus: widget.existing == null,
              textCapitalization: TextCapitalization.sentences,
              onChanged: (v) => setState(() {
                if (v.trim().isEmpty) _itemId = null;
              }),
              onSubmitted: (v) {
                // A scanner that works like a keyboard types the code and presses Enter.
                final found = ctrl.findItemByCode(v);
                found == null ? submit() : _choose(ctrl, found.item, unit: found.unit, serial: found.serial);
              },
              decoration: InputDecoration(
                labelText: 'Item or service *',
                suffixIcon: !CodeScanner.hasCamera
                    ? null
                    : IconButton(
                        tooltip: 'Scan a barcode',
                        onPressed: () => _scan(ctrl),
                        icon: const Icon(LucideIcons.scanBarcode, size: 18),
                      ),
              ),
            ),
          ),
        if (there != null && item!.tracksStock)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 6, 4, 0),
            child: Text(
              widget.type.stockDirection < 0 && needed > there.onHand
                  ? there.onHand.milli <= 0
                      ? 'None there'
                      : 'Only ${quantityText(there.onHand, item.unit)} there'
                  : '${quantityText(there.onHand, item.unit)} there',
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: widget.type.stockDirection < 0 && needed > there.onHand ? c.debit : c.credit,
              ),
            ),
          ),
        const SizedBox(height: 10),
        if (widget.isCharge)
          TextField(
            controller: _rate,
            keyboardType: decimal,
            onChanged: redraw,
            decoration: InputDecoration(labelText: 'Amount *', prefixText: symbol),
          )
        else ...[
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _qty,
                  keyboardType: decimal,
                  onChanged: redraw,
                  decoration: const InputDecoration(labelText: 'Quantity'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: DropdownButtonFormField<String>(
                  key: ValueKey(_unit),
                  initialValue: _unit,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Unit'),
                  items: [
                    for (final u in item == null ? {...kItemUnits, _unit} : {...item.units, _unit})
                      DropdownMenuItem(value: u, child: Text(u)),
                  ],
                  onChanged: (v) => item == null || v == null
                      ? setState(() => _unit = v ?? _unit)
                      : _choose(ctrl, item, unit: v),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _rate,
                  keyboardType: decimal,
                  onChanged: redraw,
                  decoration: InputDecoration(
                    labelText: widget.withGst && widget.taxInclusive ? 'Rate with GST *' : 'Rate *',
                    prefixText: symbol,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  controller: _discount,
                  keyboardType: decimal,
                  onChanged: redraw,
                  decoration: InputDecoration(
                    labelText: 'Discount',
                    suffixIcon: TextButton(
                      onPressed: () => setState(() => _discountInRupees = !_discountInRupees),
                      child: Text(_discountInRupees ? ctrl.profile.currencySymbol : '%'),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
        if (last != null && (last.rate != l.rate || last.unit != l.unit) && last.unit == l.unit)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: () => setState(() => _rate.text = _amount(last.rate)),
              child: Text(
                '${ctrl.formatMoney(last.rate)}${last.isTaxInclusive ? ' with GST' : ''} last time, on ${DateHelpers.shortDate.format(last.date)}',
                style: const TextStyle(fontSize: 12.5),
              ),
            ),
          ),
        if (item != null && item.tracksBatches) ...[
          const SizedBox(height: 10),
          FieldRow(children: [
            BatchField(
              item: item,
              godownId: widget.godownId,
              controller: _batch,
              canBeNew: _comesIn,
              onChanged: () => setState(() {
                _expiry = ctrl
                        .getBatches(item.id, includeEmpty: true)
                        .where((b) => b.batchNo == _batch.text.trim())
                        .firstOrNull
                        ?.expiry ??
                    _expiry;
              }),
            ),
            if (_comesIn)
              DateButton(
                label: 'Expires on',
                date: _expiry,
                onPicked: (d) => setState(() => _expiry = d),
                onCleared: () => setState(() => _expiry = null),
              ),
          ]),
        ],
        if (item != null && item.tracksSerials) ...[
          const SizedBox(height: 10),
          TextField(
            controller: _serials,
            minLines: 1,
            maxLines: 5,
            onChanged: redraw,
            decoration: InputDecoration(
              labelText: 'Serial numbers *',
              helperText: 'One on each line. ${l.serials.length} entered.',
              suffixIcon: _comesIn
                  ? null
                  : PopupMenuButton<String>(
                      tooltip: 'Numbers that are here',
                      icon: const Icon(LucideIcons.chevronDown, size: 16),
                      onSelected: (v) => setState(() {
                        _serials.text = [...l.serials, v].join('\n');
                        _qty.text = '${l.serials.length + 1}';
                      }),
                      itemBuilder: (_) => [
                        for (final n in ctrl.getSerialsInStock(item.id, godownId: widget.godownId))
                          if (!l.serials.contains(n)) PopupMenuItem(value: n, child: Text(n)),
                      ],
                    ),
            ),
          ),
        ],
        if (widget.withGst) ...[
          const SizedBox(height: 14),
          Text('GST', style: Theme.of(context).textTheme.labelSmall),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final r in rates)
                ChoiceChip(
                  label: Text(RateBps(r.bps).format()),
                  selected: _kind == LineTaxKind.taxable && _gst.bps == r.bps,
                  onSelected: (_) => setState(() {
                    _kind = LineTaxKind.taxable;
                    _gst = RateBps(r.bps);
                  }),
                ),
              for (final k in [LineTaxKind.exempt, LineTaxKind.nonGst])
                ChoiceChip(
                  label: Text(k.label),
                  selected: _kind == k,
                  onSelected: (_) => setState(() => _kind = k),
                ),
            ],
          ),
          if (isOldRate) ...[
            const SizedBox(height: 8),
            SheetNote(
              '${_gst.format()} is not a GST rate on the date of this bill. Choose another one.',
              warning: true,
            ),
          ],
          const SizedBox(height: 12),
          TextField(
            controller: _hsn,
            keyboardType: TextInputType.number,
            onChanged: redraw,
            decoration: InputDecoration(
              labelText: 'HSN or SAC code',
              helperText: 'At least ${ctrl.billSettings.hsnDigits} digits for the GST return',
            ),
          ),
        ],
        MoreOptions(
          initiallyOpen: _about.text.isNotEmpty || _cess.text.isNotEmpty || _cessPerUnit.text.isNotEmpty,
          children: [
            TextField(
              controller: _about,
              maxLines: 2,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(labelText: 'Description, printed below the name'),
            ),
            if (widget.withGst) ...[
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _cess,
                      keyboardType: decimal,
                      onChanged: redraw,
                      decoration: const InputDecoration(labelText: 'Cess', suffixText: '%'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _cessPerUnit,
                      keyboardType: decimal,
                      onChanged: redraw,
                      decoration: InputDecoration(labelText: 'Cess per unit', prefixText: symbol),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
        if (item == null && !widget.isCharge && ctrl.canCreate && l.name.isNotEmpty)
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            dense: true,
            value: _keepAsItem,
            onChanged: (v) => setState(() => _keepAsItem = v),
            title: const Text('Add it to my items'),
            subtitle: const Text('Fills in the price next time and counts the stock'),
          ),
        AmountRow(
          widget.withGst && !widget.taxInclusive ? 'Before GST' : 'Amount',
          ctrl.formatMoney(l.net),
          strong: true,
        ),
        if (_problem != null) ...[
          const SizedBox(height: 6),
          Text(_problem!, style: TextStyle(color: c.debit, fontSize: 12.5, fontWeight: FontWeight.w600)),
        ],
        const SizedBox(height: 14),
        Row(
          children: [
            if (widget.existing == null && !widget.isCharge) ...[
              Expanded(
                child: OutlinedButton(
                  onPressed: () => _save(another: true),
                  child: const FittedBox(child: Text('Save, add another')),
                ),
              ),
              const SizedBox(width: 10),
            ],
            Expanded(
              child: FilledButton(
                onPressed: () => _save(another: false),
                child: const Text('Done'),
              ),
            ),
          ],
        ),
      ],
    ),
    );
  }
}
