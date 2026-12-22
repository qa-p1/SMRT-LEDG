import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:uuid/uuid.dart';

import '../../core/constants/accounting_constants.dart';
import '../../core/models/invoice.dart';
import '../../core/models/money.dart';
import '../../core/state/ledger_controller.dart';
import '../../core/utils/date_helpers.dart';
import '../l10n/material.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';
import '../widgets/page_frame.dart';
import '../widgets/party_picker.dart';
import '../widgets/keys.dart';
import '../widgets/sheet_parts.dart';

/// Money received from a party or paid to one, for one bill, several, or on account.
class PaymentSheet extends StatefulWidget {
  final bool received;
  final String? partyId;

  /// The bill it is for, when opened from one.
  final Invoice? bill;
  final PaymentMode mode;

  const PaymentSheet({
    super.key,
    this.received = true,
    this.partyId,
    this.bill,
    this.mode = PaymentMode.cash,
  });

  @override
  State<PaymentSheet> createState() => _PaymentSheetState();
}

class _PaymentSheetState extends State<PaymentSheet> {
  final _key = const Uuid().v4();
  final _amount = TextEditingController();
  final _reference = TextEditingController();
  final _bank = TextEditingController();
  final _note = TextEditingController();
  final _discount = TextEditingController();
  final _tds = TextEditingController();
  final _tdsSection = TextEditingController();
  late String? _partyId = widget.bill?.partyId ?? widget.partyId;
  late bool _received = widget.bill?.isSale ?? widget.received;
  DateTime _date = DateTime.now();
  DateTime _chequeDate = DateTime.now();
  late PaymentMode _mode = widget.mode;
  String? _accountId;

  /// Null: the oldest bills first. Otherwise the ticked bills, in the order they were ticked.
  late List<String>? _chosen = widget.bill == null ? null : [widget.bill!.id];
  bool _started = false;
  bool _saving = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    final ctrl = LedgerScope.of(context);
    _accountId = (ctrl.accounts.where((a) => a.isDefault).firstOrNull ?? ctrl.accounts.firstOrNull)?.id;
    if (widget.bill != null) {
      _amount.text = widget.bill!.balanceDue.toInputString(trimZeroDecimals: true);
    }
  }

  @override
  void dispose() {
    for (final c in [_amount, _reference, _bank, _note, _discount, _tds, _tdsSection]) {
      c.dispose();
    }
    super.dispose();
  }

  Money _read(TextEditingController c) => Money.tryParse(c.text.trim()) ?? Money.zero;
  Money get _total => _read(_amount) + _read(_discount) + _read(_tds);

  /// How the money is spread over the ticked bills, first ticked first.
  Map<String, Money> _spread(List<Invoice> unpaid) {
    var left = _total;
    final out = <String, Money>{};
    for (final id in _chosen ?? const <String>[]) {
      final bill = unpaid.where((b) => b.id == id).firstOrNull;
      if (bill == null || !left.isPositive) continue;
      final part = bill.balanceDue < left ? bill.balanceDue : left;
      out[id] = part;
      left -= part;
    }
    return out;
  }

  bool get _isLaterCheque {
    final now = DateTime.now();
    return _mode == PaymentMode.cheque && _chequeDate.isAfter(DateTime(now.year, now.month, now.day));
  }

  Future<void> _save(LedgerController ctrl, List<Invoice> unpaid) async {
    if (_partyId == null || !_read(_amount).isPositive) {
      showSmrtSnack(context, _partyId == null ? 'Choose who it is from.' : 'Enter the amount.', isError: true);
      return;
    }
    if (_read(_tds).isPositive && _tdsSection.text.trim().isEmpty) {
      showSmrtSnack(context, 'Enter the income-tax section for the TDS.', isError: true);
      return;
    }
    setState(() => _saving = true);
    final later = _isLaterCheque;
    final ok = await runWithFeedback(
      context,
      () => ctrl.recordPayment(
        partyId: _partyId!,
        received: _received,
        amount: _read(_amount),
        date: _date,
        mode: _mode,
        accountId: _accountId,
        referenceNo: _reference.text.trim(),
        narration: _note.text.trim(),
        bills: _spread(unpaid),
        discount: _read(_discount),
        tds: _read(_tds),
        tdsSection: _tdsSection.text.trim(),
        chequeBank: _bank.text.trim(),
        chequeDate: _mode == PaymentMode.cheque ? _chequeDate : null,
        idempotencyKey: _key,
      ),
      success: later
          ? 'Noted in the cheque list. It counts once the cheque is deposited.'
          : _received
              ? 'Payment received.'
              : 'Payment saved.',
    );
    if (!mounted) return;
    setState(() => _saving = false);
    if (ok) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final c = context.colors;
    final fmt = ctrl.formatMoney;
    final symbol = '${ctrl.profile.currencySymbol} ';
    const decimal = TextInputType.numberWithOptions(decimal: true);
    final unpaid = _partyId == null ? const <Invoice>[] : ctrl.getUnpaidBills(_partyId!, received: _received);
    final spread = _spread(unpaid);
    final left = _total - spread.values.fold(Money.zero, (t, m) => t + m);
    final early = _earlyDiscount(unpaid);
    void redraw(String _) => setState(() {});

    return SaveKeys(
      onSave: _saving ? null : () => _save(ctrl, unpaid),
      child: SheetBody(
      title: _received ? 'Money received' : 'Money paid',
      subtitle: widget.bill == null
          ? null
          : '${widget.bill!.invoiceNo} · ${fmt(widget.bill!.balanceDue)} ${_received ? 'still to come' : 'still to pay'}',
      children: [
        if (widget.bill == null) ...[
          SegmentedButton<bool>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: true, label: Text('Received')),
              ButtonSegment(value: false, label: Text('Paid')),
            ],
            selected: {_received},
            onSelectionChanged: (s) => setState(() {
              _received = s.first;
              _chosen = null;
            }),
          ),
          const SizedBox(height: 12),
        ],
        PartyPickerField(
          partyId: _partyId,
          label: _received ? 'From *' : 'To *',
          onChanged: widget.bill != null
              ? null
              : (id) => setState(() {
                    _partyId = id;
                    _chosen = null;
                  }),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _amount,
          autofocus: true,
          keyboardType: decimal,
          onChanged: redraw,
          style: SmrtTheme.numeric(size: 20),
          decoration: InputDecoration(labelText: 'Amount *', prefixText: symbol),
        ),
        const SizedBox(height: 10),
        FieldRow(
          children: [
            DropdownButtonFormField<PaymentMode>(
              initialValue: _mode,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'How'),
              items: [
                for (final m in PaymentMode.values)
                  if (m != PaymentMode.credit)
                    DropdownMenuItem(value: m, child: Text(m.label, overflow: TextOverflow.ellipsis)),
              ],
              onChanged: (v) => setState(() => _mode = v ?? _mode),
            ),
            DropdownButtonFormField<String>(
              initialValue: _accountId,
              isExpanded: true,
              decoration: InputDecoration(labelText: _received ? 'Into' : 'From'),
              items: [
                for (final a in ctrl.accounts)
                  DropdownMenuItem(value: a.id, child: Text(a.name, overflow: TextOverflow.ellipsis)),
              ],
              onChanged: (v) => setState(() => _accountId = v),
            ),
            DateButton(label: 'Date', date: _date, onPicked: (v) => setState(() => _date = v)),
            if (_mode != PaymentMode.cash)
              TextField(
                controller: _reference,
                decoration: InputDecoration(
                  labelText: _mode == PaymentMode.cheque ? 'Cheque number' : 'Reference or UTR',
                ),
              ),
            if (_mode == PaymentMode.cheque) ...[
              TextField(
                controller: _bank,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(labelText: 'Bank on the cheque'),
              ),
              DateButton(
                label: 'Date on the cheque',
                date: _chequeDate,
                onPicked: (v) => setState(() => _chequeDate = v),
              ),
            ],
          ],
        ),
        if (_isLaterCheque) ...[
          const SizedBox(height: 10),
          const SheetNote(
            'This cheque is for a later day. It goes into the cheque list, and counts as paid once you deposit it.',
            icon: LucideIcons.calendarClock,
          ),
        ],
        if (early != null) ...[
          const SizedBox(height: 10),
          SmrtSurface(
            color: c.brassSoft,
            padding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '${early.$1.earlyDiscountRate.format()} off for paying early: ${fmt(early.$2)}',
                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                  ),
                ),
                TextButton(
                  onPressed: () => setState(() {
                    _discount.text = early.$2.toInputString(trimZeroDecimals: true);
                    _amount.text = (early.$1.balanceDue - early.$2).toInputString(trimZeroDecimals: true);
                  }),
                  child: const Text('Give it'),
                ),
              ],
            ),
          ),
        ],
        if (widget.bill == null && unpaid.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text('For which bills', style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 6),
          RadioGroup<bool>(
            groupValue: _chosen != null,
            onChanged: (v) => setState(() => _chosen = v == true ? [] : null),
            child: const Column(
              children: [
                RadioListTile<bool>(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  value: false,
                  title: Text('The oldest first, automatically'),
                ),
                RadioListTile<bool>(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  value: true,
                  title: Text('I choose'),
                ),
              ],
            ),
          ),
          if (_chosen != null)
            for (final b in unpaid)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                controlAffinity: ListTileControlAffinity.leading,
                value: _chosen!.contains(b.id),
                onChanged: (v) => setState(() => v == true ? _chosen!.add(b.id) : _chosen!.remove(b.id)),
                title: Text('${b.invoiceNo} · ${fmt(b.balanceDue)}'),
                subtitle: Text(
                  spread[b.id] == null
                      ? DateHelpers.shortDate.format(b.invoiceDate)
                      : spread[b.id] == b.balanceDue
                          ? 'Paid in full with this'
                          : '${fmt(spread[b.id]!)} of it paid with this',
                ),
              ),
        ],
        if (_chosen != null && left.isPositive) ...[
          const SizedBox(height: 6),
          SheetNote(
            '${fmt(left)} is more than the chosen ${_chosen!.length == 1 ? 'bill' : 'bills'}. '
            'It pays the oldest other amounts, and what is left stays as an advance.',
          ),
        ],
        MoreOptions(
          title: 'Discount, TDS and note',
          children: [
            FieldRow(
              children: [
                TextField(
                  controller: _discount,
                  keyboardType: decimal,
                  enabled: !_isLaterCheque,
                  onChanged: redraw,
                  decoration: InputDecoration(
                    labelText: _received ? 'Discount given' : 'Discount received',
                    prefixText: symbol,
                  ),
                ),
                TextField(
                  controller: _tds,
                  keyboardType: decimal,
                  enabled: !_isLaterCheque,
                  onChanged: redraw,
                  decoration: InputDecoration(
                    labelText: _received ? 'TDS they kept back' : 'TDS you keep back',
                    prefixText: symbol,
                  ),
                ),
                if (_read(_tds).isPositive)
                  TextField(
                    controller: _tdsSection,
                    decoration: const InputDecoration(labelText: 'Income-tax section *'),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _note,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(labelText: 'Note'),
            ),
          ],
        ),
        if (_read(_discount).isPositive || _read(_tds).isPositive)
          AmountRow('Counts as paid', fmt(_total), strong: true),
        const SizedBox(height: 14),
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            onPressed: _saving ? null : () => _save(ctrl, unpaid),
            child: Text(_saving ? 'Saving…' : 'Save'),
          ),
        ),
      ],
    ),
    );
  }

  /// The discount that was promised on the one bill being paid, while its days last.
  (Invoice, Money)? _earlyDiscount(List<Invoice> unpaid) {
    if (_chosen?.length != 1 || _discount.text.trim().isNotEmpty || _isLaterCheque) return null;
    final b = unpaid.where((b) => b.id == _chosen!.single).firstOrNull;
    if (b == null || b.earlyDiscountRate.bps == 0 || !b.isSale) return null;
    final last = DateTime(b.invoiceDate.year, b.invoiceDate.month, b.invoiceDate.day + b.earlyDiscountDays, 23, 59);
    if (_date.isAfter(last)) return null;
    final off = b.grandTotal.multiplyBps(b.earlyDiscountRate.bps);
    return off.isPositive && off < b.balanceDue ? (b, off) : null;
  }
}
