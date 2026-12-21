import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:uuid/uuid.dart';

import '../../core/constants/accounting_constants.dart';
import '../../core/constants/indian_states.dart';
import '../../core/database/ledger_database.dart';
import '../../core/models/invoice.dart';
import '../../core/models/money.dart';
import '../../core/state/ledger_controller.dart';
import '../../core/utils/date_helpers.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';

class _DraftLine {
  final String id = const Uuid().v4();
  final TextEditingController nameCtrl = TextEditingController();
  final TextEditingController hsnCtrl = TextEditingController();
  final TextEditingController qtyCtrl = TextEditingController(text: '1');
  final TextEditingController rateCtrl = TextEditingController();
  final TextEditingController discCtrl = TextEditingController(text: '0');
  String unit = 'PCS';
  int gstRateBps = 1800;

  void dispose() {
    nameCtrl.dispose();
    hsnCtrl.dispose();
    qtyCtrl.dispose();
    rateCtrl.dispose();
    discCtrl.dispose();
  }
}

/// Multi-Item GST Tax Invoice / Bill of Supply / Purchase Bill Builder backed strictly by
/// integer paise [Money], [QtyMilli], and [RateBps] (§3.1).
class InvoiceBuilderSheet extends StatefulWidget {
  final VoucherType initialType;
  final String? preselectedPartyId;

  const InvoiceBuilderSheet({
    super.key,
    this.initialType = VoucherType.saleInvoice,
    this.preselectedPartyId,
  });

  @override
  State<InvoiceBuilderSheet> createState() => _InvoiceBuilderSheetState();
}

class _InvoiceBuilderSheetState extends State<InvoiceBuilderSheet> {
  final _formKey = GlobalKey<FormState>();
  final String _idempotencyKey = const Uuid().v4();
  final List<_DraftLine> _lines = [_DraftLine()];
  final _paidNowCtrl = TextEditingController(text: '0');
  final _notesCtrl = TextEditingController();
  final _vehicleCtrl = TextEditingController();
  final _ewayCtrl = TextEditingController();

  late VoucherType _invoiceType;
  String? _partyId;
  DateTime _invoiceDate = DateTime.now();
  DateTime? _dueDate;
  late bool _gstOnBill;
  bool _taxInclusive = false;
  bool _autoRoundOff = true;
  PaymentMode _paymentMode = PaymentMode.upi;
  String? _accountId;
  bool _initialized = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _invoiceType = widget.initialType;
    _partyId = widget.preselectedPartyId;
    _dueDate = DateTime.now().add(const Duration(days: 15));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_initialized) {
      final ctrl = LedgerScope.of(context);
      _gstOnBill = ctrl.gstEnabled;
      if (_partyId == null && ctrl.parties.isNotEmpty) {
        _partyId = ctrl.parties.first.party.id;
      }
      if (ctrl.accounts.isNotEmpty) {
        _accountId = ctrl.accounts.first.id;
      }
      _initialized = true;
    }
  }

  @override
  void dispose() {
    for (final l in _lines) {
      l.dispose();
    }
    _paidNowCtrl.dispose();
    _notesCtrl.dispose();
    _vehicleCtrl.dispose();
    _ewayCtrl.dispose();
    super.dispose();
  }

  bool _isInterstate(LedgerController ctrl) {
    if (_partyId == null) return false;
    final party = ctrl.getPartySummary(_partyId!)?.party;
    if (party == null ||
        party.stateCode.isEmpty ||
        ctrl.profile.stateCode.isEmpty) {
      return false;
    }
    return party.stateCode != ctrl.profile.stateCode;
  }

  String _placeOfSupply(LedgerController ctrl) {
    if (_partyId == null) return ctrl.profile.stateCode;
    final code = ctrl.getPartySummary(_partyId!)?.party.stateCode ?? '';
    return code.isNotEmpty ? code : ctrl.profile.stateCode;
  }

  List<InvoiceLineItem> _computedItems(LedgerController ctrl) {
    final interstate = _isInterstate(ctrl);
    final result = <InvoiceLineItem>[];
    for (final l in _lines) {
      final qty = QtyMilli.tryParse(l.qtyCtrl.text.trim()) ?? QtyMilli.one;
      final rate = Money.tryParse(l.rateCtrl.text.trim()) ?? Money.zero;
      final disc = RateBps.tryParse(l.discCtrl.text.trim()) ?? RateBps.zero;
      if (l.nameCtrl.text.trim().isEmpty && rate.isZero) continue;
      result.add(
        InvoiceLineItem.calculate(
          id: l.id,
          itemName:
              l.nameCtrl.text.trim().isEmpty ? 'Item' : l.nameCtrl.text.trim(),
          hsnSac: l.hsnCtrl.text.trim(),
          quantity: qty.milli <= 0 ? QtyMilli.one : qty,
          unit: l.unit,
          unitPrice: rate.isNegative ? Money.zero : rate,
          discountRate: disc,
          gstRate: RateBps(l.gstRateBps),
          gstApplied: _gstOnBill,
          isInterstate: interstate,
          isTaxInclusive: _taxInclusive,
        ),
      );
    }
    return result;
  }

  Future<void> _submit() async {
    if (_saving) return;
    if (!_formKey.currentState!.validate()) return;
    final ctrl = LedgerScope.of(context);
    if (_partyId == null) {
      showSmrtSnack(context, 'Add or select a Party first.', isError: true);
      return;
    }
    final items = _computedItems(ctrl);
    if (items.isEmpty || items.every((i) => !i.lineTotal.isPositive)) {
      showSmrtSnack(context, 'Add at least one item with a rate > 0.',
          isError: true);
      return;
    }

    setState(() => _saving = true);
    try {
      final paid = Money.tryParse(_paidNowCtrl.text.trim()) ?? Money.zero;
      final invId = await ctrl.createInvoice(
        invoiceType: _invoiceType,
        partyId: _partyId!,
        invoiceDate: _invoiceDate,
        dueDate: _dueDate,
        placeOfSupplyCode: _placeOfSupply(ctrl),
        gstApplied: _gstOnBill,
        isInterstate: _isInterstate(ctrl),
        isTaxInclusive: _taxInclusive,
        items: items,
        autoRoundOff: _autoRoundOff,
        paidAmount: paid,
        paymentMode: paid.isPositive ? _paymentMode : PaymentMode.credit,
        accountId: paid.isPositive ? _accountId : null,
        vehicleNo: _vehicleCtrl.text.trim(),
        ewayBillNo: _ewayCtrl.text.trim(),
        notes: _notesCtrl.text.trim(),
        idempotencyKey: _idempotencyKey,
      );
      if (mounted) {
        Navigator.of(context).pop(invId);
        showSmrtSnack(
          context,
          '${_invoiceType.label} saved & posted to double-entry ledger.',
        );
      }
    } on PeriodLockedException catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        showSmrtSnack(context, e.message, isError: true);
      }
    } catch (e) {
      if (mounted) {
        showSmrtSnack(context, 'Failed to create bill: $e', isError: true);
        setState(() => _saving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final c = context.colors;
    final items = _computedItems(ctrl);
    final interstate = _isInterstate(ctrl);
    final posState = findIndianStateByCode(_placeOfSupply(ctrl));
    final sgstLabel = (posState?.usesUtgst ?? false) ? 'UTGST' : 'SGST';

    final taxable =
        items.fold(Money.zero, (s, i) => s + i.taxableValue);
    final cgst = items.fold(Money.zero, (s, i) => s + i.cgstAmount);
    final sgst = items.fold(Money.zero, (s, i) => s + i.sgstAmount);
    final igst = items.fold(Money.zero, (s, i) => s + i.igstAmount);
    final rawTotal = taxable + cgst + sgst + igst;
    final grand = _autoRoundOff ? rawTotal.roundToRupee() : rawTotal;
    final roundOff = grand - rawTotal;

    String fmt(Money v) => v.format(
          symbol: ctrl.profile.currencySymbol,
          indianGrouping: ctrl.profile.indianNumbering,
        );

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(22, 16, 22, 24),
      child: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _invoiceType == VoucherType.saleInvoice
                            ? (_gstOnBill ? 'Create Tax Invoice' : 'Create Sale Bill')
                            : 'Record Purchase Bill',
                        style: Theme.of(context).textTheme.headlineSmall,
                      ),
                      if (_gstOnBill)
                        Text(
                          interstate
                              ? 'Inter-State Supply → IGST · PoS: ${posState?.displayLabel ?? ""}'
                              : 'Intra-State Supply → CGST + $sgstLabel · PoS: ${posState?.displayLabel ?? ""}',
                          style: Theme.of(context)
                              .textTheme
                              .bodySmall
                              ?.copyWith(color: c.brand),
                        ),
                    ],
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(LucideIcons.x, size: 18),
                ),
              ],
            ),
            const SizedBox(height: 12),

            Wrap(
              spacing: 10,
              runSpacing: 10,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SegmentedButton<VoucherType>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(
                      value: VoucherType.saleInvoice,
                      label: Text('Sale Bill'),
                    ),
                    ButtonSegment(
                      value: VoucherType.purchaseBill,
                      label: Text('Purchase Bill'),
                    ),
                  ],
                  selected: {_invoiceType},
                  onSelectionChanged: (s) =>
                      setState(() => _invoiceType = s.first),
                ),
                GstModePill(
                  enabled: _gstOnBill,
                  onTap: () => setState(() => _gstOnBill = !_gstOnBill),
                ),
                if (_gstOnBill)
                  FilterChip(
                    label: const Text('Tax Inclusive'),
                    selected: _taxInclusive,
                    onSelected: (v) => setState(() => _taxInclusive = v),
                  ),
                FilterChip(
                  label: const Text('Round Off'),
                  selected: _autoRoundOff,
                  onSelected: (v) => setState(() => _autoRoundOff = v),
                ),
              ],
            ),
            const SizedBox(height: 14),

            DropdownButtonFormField<String>(
              initialValue: ctrl.parties.any((p) => p.party.id == _partyId)
                  ? _partyId
                  : null,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Party Account *',
                prefixIcon: Icon(LucideIcons.building2, size: 17),
              ),
              items: ctrl.parties
                  .map(
                    (s) => DropdownMenuItem(
                      value: s.party.id,
                      child: Text(
                        '${s.party.name}${s.party.state != null ? " · ${s.party.state!.shortCode}" : ""}',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  )
                  .toList(),
              onChanged: (v) => setState(() => _partyId = v),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () async {
                      final d = await showDatePicker(
                        context: context,
                        initialDate: _invoiceDate,
                        firstDate: DateTime(2015),
                        lastDate: DateTime(2035),
                      );
                      if (d != null) setState(() => _invoiceDate = d);
                    },
                    icon: const Icon(LucideIcons.calendar, size: 15),
                    label: Text(
                        'Bill: ${DateHelpers.compactDate.format(_invoiceDate)}'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () async {
                      final d = await showDatePicker(
                        context: context,
                        initialDate: _dueDate ??
                            DateTime.now().add(const Duration(days: 15)),
                        firstDate: DateTime(2015),
                        lastDate: DateTime(2035),
                      );
                      if (d != null) setState(() => _dueDate = d);
                    },
                    icon: const Icon(LucideIcons.clock, size: 15),
                    label: Text(
                      _dueDate == null
                          ? 'Due Date'
                          : 'Due: ${DateHelpers.compactDate.format(_dueDate!)}',
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),

            SectionHeader(
              title: 'Line Items (${_lines.length})',
              trailing: TextButton.icon(
                onPressed: () => setState(() => _lines.add(_DraftLine())),
                icon: const Icon(LucideIcons.plus, size: 15),
                label: const Text('Add Item'),
              ),
            ),
            const SizedBox(height: 8),
            ...List.generate(_lines.length, (idx) {
              final l = _lines[idx];
              return Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: SmrtSurface(
                  color: c.surfaceElevated,
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          Expanded(
                            flex: 3,
                            child: TextFormField(
                              controller: l.nameCtrl,
                              onChanged: (_) => setState(() {}),
                              decoration: InputDecoration(
                                labelText: 'Item #${idx + 1} Description *',
                                isDense: true,
                              ),
                              validator: (v) => (v == null || v.trim().isEmpty)
                                  ? 'Required'
                                  : null,
                            ),
                          ),
                          if (_gstOnBill) ...[
                            const SizedBox(width: 8),
                            Expanded(
                              flex: 2,
                              child: TextFormField(
                                controller: l.hsnCtrl,
                                decoration: const InputDecoration(
                                  labelText: 'HSN / SAC',
                                  isDense: true,
                                ),
                              ),
                            ),
                          ],
                          if (_lines.length > 1)
                            IconButton(
                              onPressed: () {
                                setState(() {
                                  l.dispose();
                                  _lines.removeAt(idx);
                                });
                              },
                              icon: Icon(LucideIcons.trash2,
                                  size: 16, color: c.debit),
                            ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: TextFormField(
                              controller: l.qtyCtrl,
                              onChanged: (_) => setState(() {}),
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                      decimal: true),
                              decoration: const InputDecoration(
                                labelText: 'Qty',
                                isDense: true,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: DropdownButtonFormField<String>(
                              initialValue: l.unit,
                              isExpanded: true,
                              decoration: const InputDecoration(
                                labelText: 'Unit',
                                isDense: true,
                              ),
                              items: kItemUnits
                                  .map((u) => DropdownMenuItem(
                                      value: u, child: Text(u)))
                                  .toList(),
                              onChanged: (v) =>
                                  setState(() => l.unit = v ?? 'PCS'),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            flex: 2,
                            child: TextFormField(
                              controller: l.rateCtrl,
                              onChanged: (_) => setState(() {}),
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                      decimal: true),
                              decoration: const InputDecoration(
                                labelText: 'Rate (₹)',
                                isDense: true,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: TextFormField(
                              controller: l.discCtrl,
                              onChanged: (_) => setState(() {}),
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                      decimal: true),
                              decoration: const InputDecoration(
                                labelText: 'Disc%',
                                isDense: true,
                              ),
                            ),
                          ),
                        ],
                      ),
                      if (_gstOnBill) ...[
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Text('GST:',
                                style: Theme.of(context).textTheme.bodySmall),
                            const SizedBox(width: 8),
                            ...kStandardGstRatesBps.map((bps) {
                              final sel = l.gstRateBps == bps;
                              return Padding(
                                padding: const EdgeInsets.only(right: 4),
                                child: InkWell(
                                  onTap: () =>
                                      setState(() => l.gstRateBps = bps),
                                  borderRadius: BorderRadius.circular(6),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 8, vertical: 4),
                                    decoration: BoxDecoration(
                                      color: sel ? c.brand : c.surface,
                                      borderRadius: BorderRadius.circular(6),
                                      border: Border.all(
                                        color: sel ? c.brand : c.border,
                                      ),
                                    ),
                                    child: Text(
                                      RateBps(bps).format(),
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w700,
                                        color:
                                            sel ? c.brandOn : c.inkSecondary,
                                      ),
                                    ),
                                  ),
                                ),
                              );
                            }),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              );
            }),

            SmrtSurface(
              color: c.brandSoft.withValues(alpha: 0.45),
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _summaryRow('Taxable Subtotal', fmt(taxable)),
                  if (_gstOnBill && cgst.isPositive)
                    _summaryRow('CGST', fmt(cgst)),
                  if (_gstOnBill && sgst.isPositive)
                    _summaryRow(sgstLabel, fmt(sgst)),
                  if (_gstOnBill && igst.isPositive)
                    _summaryRow('IGST', fmt(igst)),
                  if (!roundOff.isZero) _summaryRow('Round Off', fmt(roundOff)),
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 6),
                    child: Divider(),
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('Grand Total',
                          style: Theme.of(context).textTheme.titleMedium),
                      Text(
                        fmt(grand),
                        style: SmrtTheme.numeric(size: 20, color: c.brand),
                      ),
                    ],
                  ),
                  if (grand.isPositive) ...[
                    const SizedBox(height: 4),
                    Text(
                      grand.toIndianWords(),
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            fontSize: 11.5,
                            fontStyle: FontStyle.italic,
                          ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 14),

            Row(
              children: [
                Expanded(
                  flex: 2,
                  child: TextFormField(
                    controller: _paidNowCtrl,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(
                      labelText: _invoiceType == VoucherType.saleInvoice
                          ? 'Received Now (₹)'
                          : 'Paid Now (₹)',
                      suffixIcon: TextButton(
                        onPressed: () => setState(
                          () => _paidNowCtrl.text = grand.toInputString(),
                        ),
                        child: const Text('Full'),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 2,
                  child: DropdownButtonFormField<PaymentMode>(
                    initialValue: _paymentMode,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Mode'),
                    items: PaymentMode.values
                        .where((m) => m != PaymentMode.credit)
                        .map((m) => DropdownMenuItem(
                            value: m,
                            child: Text(m.label,
                                overflow: TextOverflow.ellipsis)))
                        .toList(),
                    onChanged: (v) =>
                        setState(() => _paymentMode = v ?? PaymentMode.upi),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    controller: _vehicleCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Vehicle / LR No (Optional)',
                    ),
                  ),
                ),
                if (_gstOnBill) ...[
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextFormField(
                      controller: _ewayCtrl,
                      decoration: const InputDecoration(
                        labelText: 'E-Way Bill No (Optional)',
                      ),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 10),
            TextFormField(
              controller: _notesCtrl,
              decoration: const InputDecoration(
                labelText: 'Invoice Notes / Terms',
              ),
            ),
            const SizedBox(height: 18),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: _saving ? null : _submit,
                icon: const Icon(LucideIcons.fileCheck, size: 17),
                label: Text(
                  _saving
                      ? 'Saving Bill...'
                      : 'Post ${_invoiceType.label} · ${fmt(grand)}',
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _summaryRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: const TextStyle(fontSize: 13)),
          Text(value,
              style: SmrtTheme.numeric(size: 13.5, weight: FontWeight.w600)),
        ],
      ),
    );
  }
}
