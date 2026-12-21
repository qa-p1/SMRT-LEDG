import 'package:flutter/material.dart';

import '../../core/constants/accounting_constants.dart';
import '../../core/models/bill_draft.dart';
import '../../core/models/money.dart';
import '../../core/state/ledger_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';
import '../widgets/page_frame.dart';
import '../widgets/sheet_parts.dart';

/// One item or extra charge of a bill.
class BillLineSheet extends StatefulWidget {
  final BillLine? existing;
  final bool isCharge;
  final bool forSale;
  final bool withGst;
  final bool taxInclusive;

  /// The day of the bill: it decides which GST rates there are.
  final DateTime day;
  final RateBps suggestedRate;
  final ValueChanged<BillLine> onSave;

  const BillLineSheet({
    super.key,
    this.existing,
    this.isCharge = false,
    required this.forSale,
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
    for (final c in [_name, _qty, _rate, _hsn, _discount, _cess, _cessPerUnit, _about]) {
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
      );

  void _save({required bool another}) {
    final l = _line();
    final problem = l.name.isEmpty
        ? 'Write what it is.'
        : l.quantity.milli <= 0
            ? 'The quantity must be more than zero.'
            : Money.tryParse(_rate.text.trim()) == null || l.rate.isNegative
                ? 'Enter the ${widget.isCharge ? 'amount' : 'rate'}.'
                : l.discountRate.bps > 10000
                    ? 'The discount cannot be more than 100%.'
                    : null;
    if (problem != null) {
      showSmrtSnack(context, problem, isError: true);
      setState(() => _problem = problem);
      return;
    }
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
      for (final c in [_rate, _hsn, _discount, _cess, _cessPerUnit, _about]) {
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

    return SheetBody(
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
          Autocomplete<BillLine>(
            focusNode: _nameFocus,
            textEditingController: _name,
            displayStringForOption: (o) => o.name,
            optionsBuilder: (v) {
              final q = v.text.trim().toLowerCase();
              if (q.isEmpty) return const [];
              return ctrl
                  .itemsUsedBefore(forSale: widget.forSale)
                  .where((o) => o.name.toLowerCase().contains(q) && o.name.toLowerCase() != q)
                  .take(6);
            },
            onSelected: (o) => setState(() {
              final qty = _qty.text;
              _fill(o);
              _discount.clear();
              _qty.text = qty;
            }),
            fieldViewBuilder: (_, controller, focus, submit) => TextField(
              controller: controller,
              focusNode: focus,
              autofocus: widget.existing == null,
              textCapitalization: TextCapitalization.sentences,
              onChanged: redraw,
              onSubmitted: (_) => submit(),
              decoration: const InputDecoration(labelText: 'Item or service *'),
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
                    for (final u in {...kItemUnits, _unit}) DropdownMenuItem(value: u, child: Text(u)),
                  ],
                  onChanged: (v) => setState(() => _unit = v ?? _unit),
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
    );
  }
}
