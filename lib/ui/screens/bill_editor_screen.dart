import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:uuid/uuid.dart';

import '../../core/constants/accounting_constants.dart';
import '../../core/constants/indian_states.dart';
import '../../core/models/bill_draft.dart';
import '../../core/models/invoice.dart';
import '../../core/models/money.dart';
import '../../core/models/party.dart';
import '../../core/state/ledger_controller.dart';
import '../../core/utils/date_helpers.dart';
import '../l10n/material.dart';
import '../sheets/bill_line_sheet.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';
import '../widgets/item_widgets.dart';
import '../widgets/page_frame.dart';
import '../widgets/party_picker.dart';
import '../widgets/sheet_parts.dart';

/// Opens the bill editor. Returns the id of the saved document.
Future<String?> openBillEditor(
  BuildContext context, {
  VoucherType type = VoucherType.saleInvoice,
  String? partyId,
  BillDraft? from,
  Invoice? existing,
}) =>
    openPage<String>(
      context,
      BillEditorScreen(type: type, partyId: partyId, from: from, existing: existing),
    );

/// Makes or changes any document: bills, quotes, orders, challans, credit and debit notes.
class BillEditorScreen extends StatefulWidget {
  final VoucherType type;
  final String? partyId;

  /// What to start from: the quote a bill is made from, or the bill to repeat.
  final BillDraft? from;

  /// The document to change.
  final Invoice? existing;

  /// For a recurring bill: gives back what was typed instead of saving a bill.
  final bool justReturn;

  const BillEditorScreen({
    super.key,
    this.type = VoucherType.saleInvoice,
    this.partyId,
    this.from,
    this.existing,
    this.justReturn = false,
  });

  @override
  State<BillEditorScreen> createState() => _BillEditorScreenState();
}

class _BillEditorScreenState extends State<BillEditorScreen> {
  final _key = const Uuid().v4();
  final _t = <String, TextEditingController>{};
  TextEditingController _text(String name) => _t[name] ??= TextEditingController();
  String _value(String name) => _t[name]?.text.trim() ?? '';

  late VoucherType _type;
  String? _partyId;
  DateTime _date = DateTime.now();
  DateTime? _due;
  final List<BillLine> _lines = [];
  bool _discountInRupees = false;
  bool _inclusive = false;
  bool _roundOff = true;
  bool _reverseCharge = false;
  SupplyKind _supply = SupplyKind.regular;
  String _placeOfSupply = '';
  ItcStatus _itc = ItcStatus.eligible;
  String? _sourceId;
  String? _branchId;
  String? _godownId;
  DateTime? _againstDate;
  DateTime? _shippingBillDate;
  PaymentMode _paidBy = PaymentMode.cash;
  String? _accountId;
  bool _started = false;
  bool _changed = false;
  bool _saving = false;

  bool get _isNew => widget.existing == null || widget.existing!.isDraft;
  bool get _takesPayment =>
      _isNew &&
      !widget.justReturn &&
      (_type == VoucherType.saleInvoice || _type == VoucherType.purchaseBill);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    final ctrl = LedgerScope.of(context);
    final from = widget.existing != null ? BillDraft.of(widget.existing!) : widget.from;
    _type = from?.type ?? widget.type;
    _accountId = (ctrl.accounts.where((a) => a.isDefault).firstOrNull ?? ctrl.accounts.firstOrNull)?.id;
    for (final name in ctrl.billSettings.customFields) {
      _text('custom:$name');
    }
    if (from != null) {
      _load(from);
    } else {
      _branchId = ctrl.activeBranchId;
      _inclusive = _type.isSalesSide && ctrl.gstEnabled && ctrl.billSettings.pricesIncludeTax;
      if (widget.partyId != null) _chooseParty(ctrl, widget.partyId!);
    }
  }

  void _load(BillDraft d) {
    String amount(Money m) => m.isZero ? '' : m.toInputString(trimZeroDecimals: true);
    String pct(RateBps r) => r.bps == 0 ? '' : r.format(showPercentSign: false);
    _partyId = d.partyId;
    _date = d.date;
    _due = d.dueDate;
    _lines.addAll(d.lines);
    _discountInRupees = d.discountRate.bps == 0 && d.discountFlat.isPositive;
    _text('discount').text = _discountInRupees ? amount(d.discountFlat) : pct(d.discountRate);
    _inclusive = d.isTaxInclusive;
    _roundOff = d.roundOff;
    _reverseCharge = d.isReverseCharge;
    _supply = d.supplyKind;
    _placeOfSupply = d.placeOfSupply;
    _itc = d.itc;
    _sourceId = d.sourceId;
    _branchId = d.branchId;
    _godownId = d.godownId;
    _againstDate = d.againstDate;
    _shippingBillDate = d.shippingBillDate;
    final texts = {
      'number': d.number,
      'againstNo': d.againstNo,
      'reason': d.reason,
      'tcs': pct(d.tcsRate),
      'tds': pct(d.tdsRate),
      'section': d.taxSection,
      'vehicle': d.vehicleNo,
      'lr': d.lrNo,
      'transporter': d.transporter,
      'eway': d.ewayBillNo,
      'irn': d.irn,
      'ack': d.ackNo,
      'qr': d.einvoiceQr,
      'port': d.portCode,
      'shippingBill': d.shippingBillNo,
      'shipTo': d.shippingAddress,
      'notes': d.notes,
      'early': pct(d.earlyDiscountRate),
      'earlyDays': d.earlyDiscountDays == 0 ? '' : '${d.earlyDiscountDays}',
      for (final e in d.customFields.entries) 'custom:${e.key}': e.value,
    };
    texts.forEach((name, value) => _text(name).text = value);
  }

  @override
  void dispose() {
    for (final c in _t.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _edit(VoidCallback change) => setState(() {
        change();
        _changed = true;
      });

  /// A new party brings its own days of credit and its usual discount.
  void _chooseParty(LedgerController ctrl, String id) {
    _partyId = id;
    _placeOfSupply = '';
    final party = ctrl.getPartySummary(id)?.party;
    if (party == null || widget.existing != null) return;
    if (_type.isSalesSide && !_type.isReturnOrNote && party.discountRate.bps > 0 && _value('discount').isEmpty) {
      _discountInRupees = false;
      _text('discount').text = party.discountRate.format(showPercentSign: false);
    }
    _setUsualDueDate(ctrl, party);
  }

  void _setUsualDueDate(LedgerController ctrl, Party? party) {
    if (_type != VoucherType.saleInvoice && _type != VoucherType.purchaseBill) return;
    final days = (party?.creditDays ?? 0) > 0 ? party!.creditDays : ctrl.billSettings.dueDays;
    _due = days > 0 ? DateTime(_date.year, _date.month, _date.day + days) : null;
  }

  BillDraft _draft() {
    final discount = _value('discount');
    RateBps pct(String name) => RateBps.tryParse(_value(name)) ?? RateBps.zero;
    return BillDraft(
      type: _type,
      partyId: _partyId ?? '',
      date: _date,
      dueDate: _due,
      placeOfSupply: _placeOfSupply,
      supplyKind: _type.isSalesSide ? _supply : SupplyKind.regular,
      isReverseCharge: _reverseCharge,
      isTaxInclusive: _inclusive,
      lines: List.of(_lines),
      discountRate: _discountInRupees ? RateBps.zero : RateBps.tryParse(discount) ?? RateBps.zero,
      discountFlat: _discountInRupees ? Money.tryParse(discount) ?? Money.zero : Money.zero,
      roundOff: _roundOff,
      itc: _itc,
      number: _value('number'),
      sourceId: _sourceId,
      againstNo: _value('againstNo'),
      againstDate: _againstDate,
      reason: _value('reason'),
      tcsRate: pct('tcs'),
      tdsRate: pct('tds'),
      taxSection: _value('section'),
      vehicleNo: _value('vehicle'),
      lrNo: _value('lr'),
      transporter: _value('transporter'),
      ewayBillNo: _value('eway'),
      irn: _value('irn'),
      ackNo: _value('ack'),
      einvoiceQr: _value('qr'),
      portCode: _value('port'),
      shippingBillNo: _value('shippingBill'),
      shippingBillDate: _shippingBillDate,
      shippingAddress: _value('shipTo'),
      customFields: {
        for (final e in _t.entries)
          if (e.key.startsWith('custom:') && e.value.text.trim().isNotEmpty) e.key.substring(7): e.value.text.trim(),
      },
      notes: _value('notes'),
      branchId: _branchId,
      earlyDiscountRate: pct('early'),
      earlyDiscountDays: int.tryParse(_value('earlyDays')) ?? 0,
      godownId: _godownId,
      isCounterSale: widget.existing?.isCounterSale ?? false,
    );
  }

  String? _missing(LedgerController ctrl, BillDraft d, {required bool draft}) {
    if (_partyId == null) return 'Choose the ${_type.isSalesSide ? 'customer' : 'supplier'} first.';
    if (_lines.isEmpty) return 'Add at least one item.';
    if (_type == VoucherType.purchaseBill && !draft && !widget.justReturn && d.number.isEmpty) {
      return 'Enter the number on the supplier\'s bill.';
    }
    if (d.earlyDiscountRate.bps > 0 && d.earlyDiscountDays <= 0) {
      return 'Enter within how many days the early payment discount counts.';
    }
    if (d.tcsRate.bps > 0 || d.tdsRate.bps > 0) {
      if (d.taxSection.isEmpty) return 'Enter the income-tax section for the TDS or TCS.';
    }
    if (!draft && ctrl.gstAppliesTo(_type, _date)) {
      final known = {for (final r in ctrl.gstRatesFor(_date)) r.bps};
      final wrong = _lines.where((l) => l.taxKind == LineTaxKind.taxable && !known.contains(l.gstRate.bps));
      // An older bill that is edited keeps the rate it was made with.
      if (wrong.isNotEmpty && _isNew) {
        return '"${wrong.first.name}" has ${wrong.first.gstRate.format()} GST, which is not a rate on this date.';
      }
    }
    return null;
  }

  Future<void> _save(LedgerController ctrl, {bool draft = false}) async {
    if (_saving) return;
    FocusScope.of(context).unfocus();
    final d = _draft();
    final missing = _missing(ctrl, d, draft: draft);
    if (missing != null) {
      showSmrtSnack(context, missing, isError: true);
      return;
    }
    if (widget.justReturn) {
      Navigator.of(context).pop(d);
      return;
    }
    final paid = _takesPayment && !draft ? Money.tryParse(_value('paid')) ?? Money.zero : Money.zero;
    setState(() => _saving = true);
    String? id;
    final ok = await runWithFeedback(
      context,
      () async => id = await ctrl.saveBill(
        d,
        id: widget.existing?.id,
        draft: draft,
        paidNow: paid,
        paidBy: _paidBy,
        accountId: _accountId,
        paymentReference: _value('paidRef'),
        idempotencyKey: widget.existing == null ? _key : null,
        editReason: _value('editReason'),
      ),
      success: draft
          ? 'Draft saved. It is not in your books yet.'
          : widget.existing != null && !_isNew
              ? '${widget.existing!.invoiceNo} changed.'
              : '${_type.label} saved.',
    );
    if (!mounted) return;
    setState(() {
      _saving = false;
      if (ok) _changed = false;
    });
    // The page may only close once it no longer asks about unsaved typing.
    if (ok) WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? Navigator.of(context).pop(id) : null);
  }

  Future<void> _openLine({int? index, bool charge = false}) async {
    final ctrl = LedgerScope.of(context);
    final last = _lines.where((l) => l.taxKind == LineTaxKind.taxable).lastOrNull;
    final rates = {for (final r in ctrl.gstRatesFor(_date)) r.bps};
    await showSmrtSheet<void>(
      context: context,
      builder: (_) => BillLineSheet(
        existing: index == null ? null : _lines[index],
        isCharge: index == null ? charge : _lines[index].isCharge,
        type: _type,
        partyId: _partyId,
        godownId: _godownId ?? ctrl.godowns.firstOrNull?.id,
        withGst: ctrl.gstAppliesTo(_type, _date),
        taxInclusive: _inclusive,
        day: _date,
        suggestedRate: last != null && rates.contains(last.gstRate.bps) ? last.gstRate : const RateBps(1800),
        onSave: (l) => _edit(() {
          if (index != null) {
            _lines[index] = l;
          } else if (l.isCharge) {
            _lines.add(l);
          } else {
            // Charges stay below the goods.
            final at = _lines.indexWhere((e) => e.isCharge);
            at < 0 ? _lines.add(l) : _lines.insert(at, l);
          }
        }),
      ),
    );
  }

  String get _title {
    final name = _type == VoucherType.saleInvoice ? 'Sale bill' : _type.label;
    if (widget.justReturn) return 'What to repeat';
    if (widget.existing == null) return 'New ${name[0].toLowerCase()}${name.substring(1)}';
    return widget.existing!.isDraft ? 'Draft ${name.toLowerCase()}' : 'Change ${widget.existing!.invoiceNo}';
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final c = context.colors;
    final text = Theme.of(context).textTheme;
    final fmt = ctrl.formatMoney;
    final gst = ctrl.gstAppliesTo(_type, _date);
    final d = _draft();
    final t = ctrl.billTotals(d);
    final party = _partyId == null ? null : ctrl.getPartySummary(_partyId!);
    final source = _sourceId == null ? null : ctrl.getInvoiceById(_sourceId!);
    final symbol = '${ctrl.profile.currencySymbol} ';
    const decimal = TextInputType.numberWithOptions(decimal: true);
    void redraw(String _) => _edit(() {});
    Widget gap([double h = 10]) => SizedBox(height: h);
    Widget field(
      String name,
      String label, {
      String? helper,
      TextInputType? keyboard,
      int lines = 1,
      String? prefix,
      String? suffix,
      TextCapitalization caps = TextCapitalization.none,
    }) =>
        TextField(
          controller: _text(name),
          keyboardType: keyboard,
          maxLines: lines,
          textCapitalization: caps,
          onChanged: redraw,
          decoration: InputDecoration(
            labelText: label,
            helperText: helper,
            helperMaxLines: 2,
            prefixText: prefix,
            suffixText: suffix,
          ),
        );

    return PageFrame(
      title: _title,
      subtitle: source == null ? null : 'From ${source.invoiceNo}',
      hasUnsavedTyping: _changed && !_saving,
      onSave: _saving ? null : () => _save(ctrl),
      actions: [
        if (_isNew && !widget.justReturn)
          TextButton(
            onPressed: _saving ? null : () => _save(ctrl, draft: true),
            child: const Text('Save draft'),
          ),
      ],
      bottom: Row(
        children: [
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Total', style: text.bodySmall),
                FittedBox(
                  child: Text(fmt(t.grandTotal), style: SmrtTheme.numeric(size: 20, color: c.brand)),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          FilledButton.icon(
            onPressed: _saving ? null : () => _save(ctrl),
            icon: const Icon(LucideIcons.check, size: 17),
            label: Text(
              _saving
                  ? 'Saving…'
                  : widget.justReturn
                      ? 'Use this'
                      : _isNew
                          ? 'Save'
                          : 'Save changes',
            ),
          ),
        ],
      ),
      children: [
        PartyPickerField(
          partyId: _partyId,
          label: _type.isSalesSide ? 'Customer *' : 'Supplier *',
          onChanged: source != null ? null : (id) => _edit(() => _chooseParty(ctrl, id)),
        ),
        if (party != null) ..._partyNotes(ctrl, party, t.grandTotal),
        gap(),
        if (_type == VoucherType.purchaseBill && !widget.justReturn) ...[
          field('number', 'Number on their bill *', caps: TextCapitalization.characters),
          gap(),
        ],
        if (!widget.justReturn)
          Row(
            children: [
              Expanded(
                child: DateButton(
                  label: 'Date',
                  date: _date,
                  onPicked: (v) => _edit(() {
                    _date = v;
                    if (_isNew) _setUsualDueDate(ctrl, party?.party);
                  }),
                ),
              ),
              if (!_type.isReturnOrNote && _type != VoucherType.deliveryChallan) ...[
                const SizedBox(width: 10),
                Expanded(
                  child: DateButton(
                    label: _type.isNonPostingDoc ? 'Valid until' : 'Pay by',
                    date: _due,
                    first: _date,
                    onPicked: (v) => _edit(() => _due = v),
                    onCleared: () => _edit(() => _due = null),
                  ),
                ),
              ],
            ],
          ),
        if (ctrl.profile.isDateLocked(_date) && !_type.isNonPostingDoc) ...[
          gap(),
          SheetNote(
            'Entries up to ${DateHelpers.shortDate.format(ctrl.profile.periodLockedUntil!)} are locked. '
            'Choose a later date, or unlock the period in Settings.',
            warning: true,
            icon: LucideIcons.lock,
          ),
        ],
        if (ctrl.gstEnabled && !gst && !(ctrl.profile.compositionScheme && _type.isSalesSide)) ...[
          gap(),
          SheetNote(
            'No GST on this date: GST starts on ${DateHelpers.shortDate.format(ctrl.profile.gstEffectiveDate!)}. '
            'You can change that in Settings, under Bills and GST.',
          ),
        ],
        if (_type.isReturnOrNote || _type == VoucherType.saleDebitNote) ..._noteFields(source, field, gap),
        if (ctrl.godowns.length > 1 && _type.stockDirection != 0) ...[
          gap(),
          DropdownButtonFormField<String>(
            initialValue: _godownId ?? ctrl.godowns.first.id,
            isExpanded: true,
            decoration: InputDecoration(labelText: _type.stockDirection > 0 ? 'Goods come to' : 'Goods leave from'),
            items: [
              for (final g in ctrl.allGodowns)
                if (!g.isArchived || g.id == _godownId)
                  DropdownMenuItem(value: g.id, child: PlainText(g.name, overflow: TextOverflow.ellipsis)),
            ],
            onChanged: (v) => _edit(() => _godownId = v),
          ),
        ],
        gap(18),
        Row(
          children: [
            Expanded(child: Text('Items', style: text.titleMedium)),
            TextButton.icon(
              onPressed: () => _openLine(charge: true),
              icon: const Icon(LucideIcons.truck, size: 15),
              label: const Text('Charge'),
            ),
            const SizedBox(width: 4),
            FilledButton.tonalIcon(
              style: FilledButton.styleFrom(
                backgroundColor: c.brandSoft,
                foregroundColor: c.brand,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              ),
              onPressed: _openLine,
              icon: const Icon(LucideIcons.plus, size: 16),
              label: const Text('Item'),
            ),
          ],
        ),
        gap(8),
        if (_lines.isEmpty)
          SmrtSurface(
            onTap: _openLine,
            padding: const EdgeInsets.all(18),
            child: Row(
              children: [
                Icon(LucideIcons.packagePlus, size: 20, color: c.brand),
                const SizedBox(width: 12),
                const Expanded(child: Text('Tap to add what you sold, bought or offer.')),
              ],
            ),
          )
        else
          SmrtSurface(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              children: [
                for (final (i, l) in _lines.indexed) ...[
                  if (i > 0) const Divider(height: 1),
                  _lineTile(ctrl, i, l, t.lines[i], gst),
                ],
              ],
            ),
          ),
        gap(),
        if (_lines.isNotEmpty) ...[
          TextField(
            controller: _text('discount'),
            keyboardType: decimal,
            onChanged: redraw,
            decoration: InputDecoration(
              labelText: 'Discount on the whole bill',
              suffixIcon: TextButton(
                onPressed: () => _edit(() => _discountInRupees = !_discountInRupees),
                child: Text(_discountInRupees ? ctrl.profile.currencySymbol : '%'),
              ),
            ),
          ),
          gap(),
          _totals(ctrl, d, t),
          gap(),
        ],
        if (_takesPayment) ..._paidNow(ctrl, t, field, symbol, decimal, gap),
        field('notes', 'Note, printed on the ${_type.isInvoice ? 'document' : 'bill'}',
            lines: 2, caps: TextCapitalization.sentences),
        for (final name in _t.keys.where((k) => k.startsWith('custom:')).toList()) ...[
          gap(),
          field(name, name.substring(7)),
        ],
        if (!_isNew) ...[
          gap(),
          field('editReason', 'Why you change it', helper: 'Kept in the history with the old version',
              caps: TextCapitalization.sentences),
        ],
        gap(6),
        ..._folded(ctrl, gst, field, gap, decimal),
      ],
    );
  }

  List<Widget> _partyNotes(LedgerController ctrl, PartySummary s, Money total) {
    final c = context.colors;
    final before = s.netBalance - (_isNew ? Money.zero : widget.existing!.grandTotal);
    final over = _type == VoucherType.saleInvoice &&
        s.party.creditLimit.isPositive &&
        ctrl.canViewBalances &&
        before + total > s.party.creditLimit;
    return [
      if (ctrl.canViewBalances && !s.isSettled)
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 6, 4, 0),
          child: Text(
            s.isReceivable
                ? 'Owes you ${ctrl.formatBalance(s.netBalance)}'
                : 'You owe ${ctrl.formatBalance(s.netBalance.abs())}',
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: s.isReceivable ? c.credit : c.debit,
            ),
          ),
        ),
      if (over) ...[
        const SizedBox(height: 8),
        SheetNote(
          s.party.creditLimitAction == 'block'
              ? 'This goes above the credit limit of ${ctrl.formatMoney(s.party.creditLimit)}, so it cannot be saved unless it is paid now.'
              : 'This goes above the credit limit of ${ctrl.formatMoney(s.party.creditLimit)}.',
          warning: true,
        ),
      ],
    ];
  }

  List<Widget> _noteFields(
    Invoice? source,
    Widget Function(String, String, {String? helper, TextCapitalization caps}) field,
    Widget Function([double]) gap,
  ) =>
      [
        if (source == null) ...[
          gap(),
          FieldRow(
            children: [
              field('againstNo', 'About bill number', caps: TextCapitalization.characters),
              DateButton(
                label: 'Date of that bill',
                date: _againstDate,
                last: _date,
                onPicked: (v) => _edit(() => _againstDate = v),
                onCleared: () => _edit(() => _againstDate = null),
              ),
            ],
          ),
        ],
        gap(),
        field('reason', 'Reason', caps: TextCapitalization.sentences),
      ];

  /// "only 3 PCS there", when a new bill takes more of an item than there is.
  String? _shortOf(LedgerController ctrl, BillLine l) {
    if (!_isNew || _type.stockDirection >= 0 || l.itemId == null) return null;
    final s = ctrl
        .itemsIn(ctrl.godowns.length > 1 ? _godownId ?? ctrl.godowns.first.id : null)
        .where((s) => s.item.id == l.itemId)
        .firstOrNull;
    if (s == null || !s.item.tracksStock) return null;
    final wanted = _lines
        .where((e) => e.itemId == l.itemId)
        .fold(0, (t, e) => t + s.item.inMainUnit(e.quantity, e.unit).milli);
    final fromChallan = _sourceId != null && ctrl.getInvoiceById(_sourceId!)?.invoiceType == VoucherType.deliveryChallan;
    return wanted <= s.onHand.milli || fromChallan
        ? null
        : 'only ${quantityText(s.onHand.milli < 0 ? QtyMilli.zero : s.onHand, s.item.unit)} there';
  }

  Widget _lineTile(LedgerController ctrl, int index, BillLine l, InvoiceLineItem worked, bool gst) {
    final c = context.colors;
    final fmt = ctrl.formatMoney;
    final tax = l.taxKind == LineTaxKind.taxable ? 'GST ${l.gstRate.format()}' : l.taxKind.label;
    return ListTile(
      contentPadding: const EdgeInsets.only(left: 14, right: 4),
      onTap: () => _openLine(index: index),
      title: Text(l.name, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        [
          if (l.isCharge) 'Charge' else '${l.quantity.format()} ${l.unit} × ${fmt(l.rate)}',
          if (l.discountRate.bps > 0) 'less ${l.discountRate.format()}',
          if (l.discountFlat.isPositive) 'less ${fmt(l.discountFlat)}',
          if (gst) tax,
          if (l.batchNo.isNotEmpty) 'batch ${l.batchNo}',
          if (_shortOf(ctrl, l) case final s?) s,
        ].join(' · '),
        style: _shortOf(ctrl, l) == null ? null : TextStyle(color: c.debit),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(fmt(worked.lineTotal), style: SmrtTheme.numeric(size: 13.5)),
          IconButton(
            tooltip: 'Remove ${l.name}',
            onPressed: () => _edit(() => _lines.removeAt(index)),
            icon: Icon(LucideIcons.trash2, size: 15, color: c.debit),
          ),
        ],
      ),
    );
  }

  Widget _totals(LedgerController ctrl, BillDraft d, BillTotals t) {
    final fmt = ctrl.formatMoney;
    final pos = findIndianStateByCode(ctrl.supplyOf(d).placeOfSupply);
    final ut = findIndianStateByCode(ctrl.profile.stateCode)?.usesUtgst ?? false;
    return SmrtSurface(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (t.gstApplied)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(
                _type.isSalesSide
                    ? 'Place of supply: ${d.supplyKind.isExport ? 'outside India' : pos?.displayLabel ?? 'not known'}'
                    : t.isInterstate
                        ? 'From another state, so IGST'
                        : 'From your own state, so CGST and SGST',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          if (t.discount.isPositive || t.gstApplied) AmountRow('Items and charges', fmt(t.subtotal)),
          if (t.discount.isPositive) AmountRow('Discount', '- ${fmt(t.discount)}'),
          if (t.gstApplied) AmountRow('Taxable value', fmt(t.taxable)),
          if (t.cgst.isPositive) AmountRow('CGST', fmt(t.cgst)),
          if (t.sgst.isPositive) AmountRow(ut ? 'UTGST' : 'SGST', fmt(t.sgst)),
          if (t.igst.isPositive) AmountRow('IGST', fmt(t.igst)),
          if (t.cess.isPositive) AmountRow('Cess', fmt(t.cess)),
          if (d.isReverseCharge && t.tax.isPositive)
            AmountRow(_type.isSalesSide ? 'Paid by the buyer to the government' : 'You pay to the government', '- ${fmt(t.tax)}'),
          if (t.tcs.isPositive) AmountRow('TCS ${d.tcsRate.format()}', fmt(t.tcs)),
          if (!t.roundOff.isZero) AmountRow('Round-off', fmt(t.roundOff)),
          const Divider(height: 14),
          AmountRow('Total', fmt(t.grandTotal), strong: true),
          if (t.tds.isPositive && _type == VoucherType.purchaseBill)
            AmountRow('You keep back as TDS ${d.tdsRate.format()}', fmt(t.tds)),
        ],
      ),
    );
  }

  List<Widget> _paidNow(
    LedgerController ctrl,
    BillTotals t,
    Widget Function(String, String) field,
    String symbol,
    TextInputType decimal,
    Widget Function([double]) gap,
  ) {
    final paying = (Money.tryParse(_value('paid')) ?? Money.zero).isPositive;
    return [
      TextField(
        controller: _text('paid'),
        keyboardType: decimal,
        onChanged: (_) => _edit(() {}),
        decoration: InputDecoration(
          labelText: _type.isSalesSide ? 'Received now' : 'Paid now',
          helperText: paying ? null : 'Leave empty if it is on credit',
          prefixText: symbol,
          suffixIcon: TextButton(
            onPressed: () => _edit(() => _text('paid').text = t.grandTotal.toInputString(trimZeroDecimals: true)),
            child: const Text('All'),
          ),
        ),
      ),
      if (paying) ...[
        gap(),
        FieldRow(
          children: [
            DropdownButtonFormField<PaymentMode>(
              initialValue: _paidBy,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'How'),
              items: [
                for (final m in PaymentMode.values)
                  if (m != PaymentMode.credit)
                    DropdownMenuItem(value: m, child: Text(m.label, overflow: TextOverflow.ellipsis)),
              ],
              onChanged: (v) => _edit(() => _paidBy = v ?? _paidBy),
            ),
            DropdownButtonFormField<String>(
              initialValue: _accountId,
              isExpanded: true,
              decoration: InputDecoration(labelText: _type.isSalesSide ? 'Into' : 'From'),
              items: [
                for (final a in ctrl.accounts)
                  DropdownMenuItem(value: a.id, child: Text(a.name, overflow: TextOverflow.ellipsis)),
              ],
              onChanged: (v) => _edit(() => _accountId = v),
            ),
            if (_paidBy != PaymentMode.cash)
              field('paidRef', _paidBy == PaymentMode.cheque ? 'Cheque number' : 'Reference or UTR'),
          ],
        ),
      ],
      gap(),
    ];
  }

  List<Widget> _folded(
    LedgerController ctrl,
    bool gst,
    Widget Function(
      String,
      String, {
      String? helper,
      TextInputType? keyboard,
      int lines,
      String? suffix,
      TextCapitalization caps,
    }) field,
    Widget Function([double]) gap,
    TextInputType decimal,
  ) {
    final c = context.colors;
    final sale = _type.isSalesSide;
    final postsMoney = !_type.isNonPostingDoc && !_type.isReturnOrNote;
    Widget toggle(String label, String about, bool value, ValueChanged<bool> set) => SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          dense: true,
          value: value,
          activeTrackColor: c.brand,
          onChanged: (v) => _edit(() => set(v)),
          title: Text(label),
          subtitle: Text(about),
        );
    final caps = TextCapitalization.characters;
    return [
      MoreOptions(
        title: gst ? 'Tax and rounding' : 'Rounding and tax at source',
        children: [
          if (gst)
            toggle('Prices include GST', 'The tax is taken out of the rate instead of added to it', _inclusive,
                (v) => _inclusive = v),
          toggle('Round the total to a full rupee', 'The difference is shown as round-off', _roundOff,
              (v) => _roundOff = v),
          if (gst)
            toggle(
              'Reverse charge',
              sale ? 'The buyer pays the GST to the government' : 'You pay the GST to the government yourself',
              _reverseCharge,
              (v) => _reverseCharge = v,
            ),
          if (gst && sale) ...[
            gap(),
            FieldRow(
              minWidth: 220,
              children: [
                DropdownButtonFormField<SupplyKind>(
                  initialValue: _supply,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Kind of sale'),
                  items: [
                    for (final k in SupplyKind.values)
                      DropdownMenuItem(value: k, child: Text(k.label, overflow: TextOverflow.ellipsis)),
                  ],
                  onChanged: (v) => _edit(() => _supply = v ?? _supply),
                ),
                if (!_supply.isExport)
                  DropdownButtonFormField<String>(
                    key: ValueKey('pos-$_partyId'),
                    initialValue: findIndianStateByCode(_placeOfSupply) == null ? '' : _placeOfSupply,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Place of supply'),
                    items: [
                      const DropdownMenuItem(value: '', child: Text('State of the customer')),
                      for (final s in kIndianStates)
                        DropdownMenuItem(
                          value: s.code,
                          child: Text(s.displayLabel, overflow: TextOverflow.ellipsis),
                        ),
                    ],
                    onChanged: (v) => _edit(() => _placeOfSupply = v ?? ''),
                  ),
              ],
            ),
          ],
          if (gst && !sale && !ctrl.profile.compositionScheme) ...[
            gap(),
            DropdownButtonFormField<ItcStatus>(
              initialValue: _itc,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'GST on this purchase',
                helperText: 'Blocked: cars, food, personal use and the like',
              ),
              items: [
                for (final k in ItcStatus.values)
                  DropdownMenuItem(value: k, child: Text(k.label, overflow: TextOverflow.ellipsis)),
              ],
              onChanged: (v) => _edit(() => _itc = v ?? _itc),
            ),
          ],
          if (postsMoney) ...[
            gap(),
            FieldRow(
              minWidth: 100,
              children: [
                if (sale || _type == VoucherType.purchaseBill)
                  field('tcs', sale ? 'TCS to collect' : 'TCS on their bill', keyboard: decimal, suffix: '%'),
                if (_type == VoucherType.purchaseBill)
                  field('tds', 'TDS to keep back', keyboard: decimal, suffix: '%'),
                field('section', 'Income-tax section'),
              ],
            ),
            if (sale)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  'TDS that a customer keeps back is entered with the payment.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
          ],
          if (_type == VoucherType.saleInvoice) ...[
            gap(),
            FieldRow(
              minWidth: 120,
              children: [
                field('early', 'Early payment discount', keyboard: decimal, suffix: '%'),
                field('earlyDays', 'If paid within', keyboard: TextInputType.number, suffix: 'days'),
              ],
            ),
          ],
        ],
      ),
      MoreOptions(
        title: 'Delivery',
        children: [
          if (sale) ...[
            field('shipTo', 'Deliver to, if not the address of the customer', lines: 2, caps: TextCapitalization.words),
            gap(),
          ],
          FieldRow(
            children: [
              field('vehicle', 'Vehicle number', caps: caps),
              field('lr', 'LR number', caps: caps),
              field('transporter', 'Transporter', caps: TextCapitalization.words),
              if (gst) field('eway', 'E-way bill number', keyboard: TextInputType.number),
            ],
          ),
          if (ctrl.branches.isNotEmpty) ...[
            gap(),
            DropdownButtonFormField<String>(
              initialValue: ctrl.branches.any((b) => b.id == _branchId) ? _branchId : null,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Branch'),
              items: [
                for (final b in ctrl.branches) DropdownMenuItem(value: b.id, child: PlainText(b.name)),
              ],
              onChanged: (v) => _edit(() => _branchId = v),
            ),
          ],
        ],
      ),
      if (gst && sale && !_type.isNonPostingDoc)
        MoreOptions(
          title: 'E-invoice${_supply.isExport ? ' and export' : ''}',
          children: [
            const SheetNote(
              'Make the e-invoice on the government portal, then copy its details here to print them on the bill.',
            ),
            gap(),
            field('irn', 'IRN'),
            gap(),
            field('ack', 'Acknowledgement number', keyboard: TextInputType.number),
            gap(),
            field('qr', 'Text of the signed QR code', lines: 2),
            if (_supply.isExport) ...[
              gap(),
              FieldRow(
                children: [
                  field('port', 'Port code', caps: caps),
                  field('shippingBill', 'Shipping bill number', caps: caps),
                  DateButton(
                    label: 'Shipping bill date',
                    date: _shippingBillDate,
                    onPicked: (v) => _edit(() => _shippingBillDate = v),
                    onCleared: () => _edit(() => _shippingBillDate = null),
                  ),
                ],
              ),
            ],
          ],
        ),
    ];
  }
}
