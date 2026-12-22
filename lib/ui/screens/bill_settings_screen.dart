import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/constants/accounting_constants.dart';
import '../../core/constants/gst_rates.dart';
import '../../core/device/printer.dart';
import '../../core/models/bill_settings.dart';
import '../../core/models/business_profile.dart';
import '../../core/models/money.dart';
import '../../core/state/ledger_controller.dart';
import '../theme/app_theme.dart';
import '../sheets/receipt_printer_sheet.dart';
import '../widgets/common_widgets.dart';
import '../widgets/page_frame.dart';
import '../widgets/sheet_parts.dart';

/// Turns GST on from a day the user chooses, or off. Returns whether anything changed.
Future<bool> switchGst(BuildContext context, LedgerController ctrl, {required bool on}) async {
  if (!on) {
    final ok = await confirmAction(
      context,
      title: 'Switch GST off?',
      message: 'New bills are made without GST, and GST fields and returns are hidden. '
          'Bills already made keep their GST.',
      action: 'Switch off',
    );
    if (!ok || !context.mounted) return false;
    return runWithFeedback(context, () => ctrl.toggleGstMode(false), success: 'GST is off.');
  }
  final from = await showDialog<DateTime>(
    context: context,
    builder: (_) => _GstStartDialog(ctrl.profile.gstEffectiveDate ?? DateTime.now()),
  );
  if (from == null || !context.mounted) return false;
  return runWithFeedback(
    context,
    () => ctrl.toggleGstMode(true, effectiveDate: from),
    success: 'GST is on. Add your GSTIN in Settings if it is not there yet.',
  );
}

class _GstStartDialog extends StatefulWidget {
  final DateTime start;
  const _GstStartDialog(this.start);

  @override
  State<_GstStartDialog> createState() => _GstStartDialogState();
}

class _GstStartDialogState extends State<_GstStartDialog> {
  late DateTime _from = widget.start;

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Switch GST on?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Bills dated from this day on have GST. Older bills stay as they are.'),
            const SizedBox(height: 14),
            DateButton(label: 'GST from', date: _from, onPicked: (v) => setState(() => _from = v)),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, _from), child: const Text('Switch on')),
        ],
      );
}

/// How bills look, how they are numbered, and how the business files GST.
class BillSettingsScreen extends StatefulWidget {
  const BillSettingsScreen({super.key});

  @override
  State<BillSettingsScreen> createState() => _BillSettingsScreenState();
}

class _BillSettingsScreenState extends State<BillSettingsScreen> {
  final _t = <String, TextEditingController>{};
  TextEditingController _text(String name, [String start = '']) =>
      _t[name] ??= TextEditingController(text: start);
  String _value(String name) => _t[name]?.text.trim() ?? '';

  late BillSettings _s;
  late BusinessProfile _p;
  late DateTime? _gstFrom;
  final List<String> _custom = [];
  bool _started = false;
  bool _changed = false;
  bool _saving = false;
  Future<List<Uint8List>>? _preview;

  static final _numbered = [
    for (final t in VoucherType.values)
      if ((t.isInvoice && t != VoucherType.purchaseBill) || t == VoucherType.youGot || t == VoucherType.youGave) t,
  ];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    final ctrl = LedgerScope.of(context);
    _s = ctrl.billSettings;
    _p = ctrl.profile;
    _gstFrom = _p.gstEffectiveDate;
    _custom.addAll(_s.customFields);
    for (final t in _numbered) {
      _text(t.value, _s.prefixOf(t, _p));
    }
    _text('dueDays', _s.dueDays == 0 ? '' : '${_s.dueDays}');
    _text('top', '${_s.letterheadTopMm}');
    _text('bottom', '${_s.letterheadBottomMm}');
    _text('lut', _s.lutNumber);
    _text('terms', _p.termsAndNotes);
    _redrawPreview(ctrl);
  }

  @override
  void dispose() {
    for (final c in _t.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _edit(LedgerController ctrl, VoidCallback change) => setState(() {
        change();
        _changed = true;
        _redrawPreview(ctrl);
      });

  void _redrawPreview(LedgerController ctrl) {
    if (!Printer.canPreview) return;
    final (p, s) = _typed();
    _preview = ctrl.sampleBillPdf(p, s).then(Printer.pictures);
  }

  (BusinessProfile, BillSettings) _typed() {
    String prefix(VoucherType t) => _value(t.value).toUpperCase();
    int number(String name, int max) => (int.tryParse(_value(name)) ?? 0).clamp(0, max);
    return (
      _p.copyWith(
        invoicePrefix: prefix(VoucherType.saleInvoice),
        paymentPrefix: prefix(VoucherType.youGave),
        receiptPrefix: prefix(VoucherType.youGot),
        termsAndNotes: _value('terms'),
        gstEffectiveDate: _gstFrom,
        clearGstEffectiveDate: _gstFrom == null,
      ),
      _s.copyWith(
        letterheadTopMm: number('top', 150),
        letterheadBottomMm: number('bottom', 100),
        dueDays: number('dueDays', 365),
        lutNumber: _value('lut'),
        customFields: List.of(_custom),
        prefixes: {
          for (final t in _numbered)
            if (t != VoucherType.saleInvoice &&
                t != VoucherType.youGave &&
                t != VoucherType.youGot &&
                prefix(t).isNotEmpty &&
                prefix(t) != t.prefix)
              t: prefix(t),
        },
      ),
    );
  }

  Future<void> _save(LedgerController ctrl) async {
    setState(() => _saving = true);
    final (p, s) = _typed();
    final ok = await runWithFeedback(context, () => ctrl.saveBusinessAndBillSettings(p, s), success: 'Settings saved.');
    if (!mounted) return;
    setState(() {
      _saving = false;
      if (ok) _changed = false;
    });
    if (ok) WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? Navigator.of(context).pop() : null);
  }

  Future<void> _addField(LedgerController ctrl) async {
    final name = await _ask('New field on bills', 'Name', 'PO number');
    if (name == null || name.isEmpty || _custom.contains(name)) return;
    _edit(ctrl, () => _custom.add(name));
  }

  Future<void> _addRate(LedgerController ctrl) async {
    final raw = await _ask('A new GST rate', 'Rate in %', '7', number: true);
    final rate = RateBps.tryParse(raw ?? '');
    if (raw == null || !mounted) return;
    if (rate == null) {
      showSmrtSnack(context, '"$raw" is not a rate.', isError: true);
      return;
    }
    final from = await showDatePicker(
      context: context,
      helpText: '${rate.format()} applies from',
      initialDate: DateTime.now(),
      firstDate: DateTime(2017, 7),
      lastDate: DateTime(DateTime.now().year + 2),
    );
    if (from == null || !mounted) return;
    await runWithFeedback(context, () => ctrl.addGstRate(rate, from: from), success: '${rate.format()} added.');
  }

  Future<String?> _ask(String title, String label, String hint, {bool number = false}) async {
    final text = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (dCtx) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: text,
          autofocus: true,
          keyboardType: number ? const TextInputType.numberWithOptions(decimal: true) : null,
          decoration: InputDecoration(labelText: label, hintText: hint),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dCtx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(dCtx, true), child: const Text('Add')),
        ],
      ),
    );
    return ok == true ? text.text.trim() : null;
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final c = context.colors;
    final text = Theme.of(context).textTheme;
    final gst = ctrl.gstEnabled;
    Widget gap([double h = 10]) => SizedBox(height: h);
    Widget toggle(String title, bool value, ValueChanged<bool> set, {String? about}) => SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          dense: true,
          value: value,
          activeTrackColor: c.brand,
          onChanged: (v) => _edit(ctrl, () => set(v)),
          title: Text(title),
          subtitle: about == null ? null : Text(about),
        );
    Widget number(String name, String label, String unit) => TextField(
          controller: _text(name),
          keyboardType: TextInputType.number,
          onChanged: (_) => _edit(ctrl, () {}),
          decoration: InputDecoration(labelText: label, suffixText: unit),
        );
    Widget part(String title, List<Widget> children) => Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: SmrtSurface(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [Text(title, style: text.titleMedium), gap(), ...children],
            ),
          ),
        );

    return PageFrame(
      title: 'Bills and GST',
      hasUnsavedTyping: _changed && !_saving,
      bottom: FilledButton(
        onPressed: _saving ? null : () => _save(ctrl),
        child: Text(_saving ? 'Saving…' : 'Save'),
      ),
      children: [
        part('Paper', [
          DropdownButtonFormField<BillPaper>(
            initialValue: _s.paper,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Print and send on'),
            items: [for (final p in BillPaper.values) DropdownMenuItem(value: p, child: Text(p.label))],
            onChanged: (v) => _edit(ctrl, () => _s = _s.copyWith(paper: v)),
          ),
          if (_s.paper.isThermal) ...[gap(), const ReceiptPrinterTile()],
          if (_s.paper == BillPaper.letterhead) ...[
            gap(),
            FieldRow(
              children: [
                number('top', 'Leave free at the top', 'mm'),
                number('bottom', 'Leave free at the bottom', 'mm'),
              ],
            ),
          ],
          if (!_s.paper.isThermal) ...[
            gap(),
            DropdownButtonFormField<int>(
              initialValue: _s.copies,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Copies of a sale bill'),
              items: const [
                DropdownMenuItem(value: 1, child: Text('One')),
                DropdownMenuItem(value: 2, child: Text('Two: customer and you')),
                DropdownMenuItem(value: 3, child: Text('Three: customer, transporter and you')),
              ],
              onChanged: (v) => _edit(ctrl, () => _s = _s.copyWith(copies: v)),
            ),
            gap(4),
            toggle('Logo', _s.showLogo, (v) => _s = _s.copyWith(showLogo: v),
                about: _p.logoBase64.isEmpty ? 'Add one in Settings, under Business profile' : null),
            toggle('Signature or stamp', _s.showSignature, (v) => _s = _s.copyWith(showSignature: v),
                about: _p.signatureBase64.isEmpty ? 'Add one in Settings, under Business profile' : null),
            toggle('Bank details', _s.showBankDetails, (v) => _s = _s.copyWith(showBankDetails: v)),
          ],
          toggle('UPI code to pay by phone', _s.showUpiQr, (v) => _s = _s.copyWith(showUpiQr: v),
              about: _p.upiId.isEmpty ? 'Add your UPI ID in Settings, under Business profile' : null),
          toggle('What the customer owes in all', _s.showPartyBalance, (v) => _s = _s.copyWith(showPartyBalance: v)),
          gap(6),
          TextField(
            controller: _text('terms'),
            maxLines: 3,
            onChanged: (_) => _edit(ctrl, () {}),
            decoration: const InputDecoration(labelText: 'Terms, printed at the bottom'),
          ),
          if (_preview != null) ...[
            gap(14),
            Text('A sample bill', style: text.labelSmall),
            gap(6),
            _previewPicture(),
          ],
        ]),
        part('Bills', [
          number('dueDays', 'A new bill is due after', 'days'),
          gap(4),
          Text('A party with its own credit days uses those.', style: text.bodySmall),
          gap(14),
          Text('Extra fields on every document', style: text.titleSmall),
          gap(6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final f in _custom)
                InputChip(label: Text(f), onDeleted: () => _edit(ctrl, () => _custom.remove(f))),
              ActionChip(
                avatar: const Icon(LucideIcons.plus, size: 14),
                label: const Text('Add a field'),
                onPressed: () => _addField(ctrl),
              ),
            ],
          ),
        ]),
        part('Numbers', [
          Text(
            'Every kind of document counts on its own, for example ${_value(VoucherType.saleInvoice.value)}/26-27/0001.',
            style: text.bodySmall,
          ),
          gap(),
          FieldRow(
            minWidth: 130,
            children: [
              for (final t in _numbered)
                TextField(
                  controller: _text(t.value),
                  maxLength: 4,
                  textCapitalization: TextCapitalization.characters,
                  onChanged: (_) => _edit(ctrl, () {}),
                  decoration: InputDecoration(
                    labelText: switch (t) {
                      VoucherType.youGot => 'Receipt',
                      VoucherType.youGave => 'Payment',
                      _ => t.label,
                    },
                    counterText: '',
                  ),
                ),
            ],
          ),
          toggle('Start again from 1 each financial year', _p.resetSeriesPerFy,
              (v) => _p = _p.copyWith(resetSeriesPerFy: v)),
        ]),
        if (gst)
          part('GST', [
            DateButton(
              label: _gstFrom == null ? 'GST applies to all bills. Tap to choose a start' : 'GST applies from',
              date: _gstFrom,
              onPicked: (v) => _edit(ctrl, () => _gstFrom = v),
              onCleared: () => _edit(ctrl, () => _gstFrom = null),
            ),
            toggle(
              'Composition scheme',
              _p.compositionScheme,
              (v) => _p = _p.copyWith(compositionScheme: v),
              about: 'You charge no GST and pay a fixed part of your sales',
            ),
            if (_p.compositionScheme)
              DropdownButtonFormField<int>(
                initialValue: _s.compositionRate.bps,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Your rate'),
                items: [
                  for (final e in {..._ratesWith(_s.compositionRate.bps)}.entries)
                    DropdownMenuItem(value: e.key, child: Text(e.value, overflow: TextOverflow.ellipsis)),
                ],
                onChanged: (v) => _edit(ctrl, () => _s = _s.copyWith(compositionRate: RateBps(v!))),
              )
            else ...[
              gap(6),
              DropdownButtonFormField<int>(
                initialValue: _s.hsnDigits,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'HSN digits you must give'),
                items: const [
                  DropdownMenuItem(value: 4, child: Text('4, for sales up to ₹5 crore a year')),
                  DropdownMenuItem(value: 6, child: Text('6, for sales above ₹5 crore a year')),
                ],
                onChanged: (v) => _edit(ctrl, () => _s = _s.copyWith(hsnDigits: v)),
              ),
              toggle('Sale prices of my items include GST', _s.pricesIncludeTax,
                  (v) => _s = _s.copyWith(pricesIncludeTax: v),
                  about: 'As in most shops. New sale bills start that way too'),
              toggle('I file GSTR-1 every quarter (QRMP)', _s.filesQuarterly,
                  (v) => _s = _s.copyWith(filesQuarterly: v)),
              gap(6),
              TextField(
                controller: _text('lut'),
                onChanged: (_) => _edit(ctrl, () {}),
                decoration: const InputDecoration(
                  labelText: 'LUT number',
                  helperText: 'Letter of Undertaking, for exports without GST',
                ),
              ),
            ],
            gap(14),
            Text('Rates today', style: text.titleSmall),
            gap(6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final r in ctrl.gstRatesFor(DateTime.now())) Chip(label: Text(RateBps(r.bps).format())),
                ActionChip(
                  avatar: const Icon(LucideIcons.plus, size: 14),
                  label: const Text('New rate'),
                  onPressed: () => _addRate(ctrl),
                ),
              ],
            ),
            gap(4),
            Text(
              'Each rate has a start date, so a change never touches bills you already made.',
              style: text.bodySmall,
            ),
          ]),
      ],
    );
  }

  static Map<int, String> _ratesWith(int current) => {
        ...kCompositionRatesBps,
        if (!kCompositionRatesBps.containsKey(current)) current: RateBps(current).format(),
      };

  Widget _previewPicture() => FutureBuilder<List<Uint8List>>(
        future: _preview,
        builder: (context, shot) {
          final c = context.colors;
          if (shot.hasError) return const Text('The sample cannot be shown on this device.');
          return Center(
            child: Container(
              constraints: BoxConstraints(maxWidth: _s.paper.isThermal ? 240 : 460, minHeight: 200),
              decoration: BoxDecoration(border: Border.all(color: c.borderStrong), color: Colors.white),
              child: !shot.hasData
                  ? const SizedBox(height: 200, child: Center(child: Text('Making a sample…', style: TextStyle(color: Color(0xFF525E5B)))))
                  : Image.memory(shot.data!.first, gaplessPlayback: true),
            ),
          );
        },
      );
}
