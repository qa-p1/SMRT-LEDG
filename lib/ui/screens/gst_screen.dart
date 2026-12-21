import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/constants/gst_rates.dart';
import '../../core/constants/indian_states.dart';
import '../../core/models/invoice.dart';
import '../../core/models/money.dart';
import '../../core/models/report_models.dart';
import '../../core/services/gst_returns.dart';
import '../../core/services/gstr2b.dart';
import '../../core/services/xlsx.dart';
import '../../core/state/ledger_controller.dart';
import '../../core/storage/vault_file_store.dart';
import '../../core/utils/date_helpers.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';
import '../widgets/page_frame.dart';
import '../widgets/sheet_parts.dart';
import 'bill_detail_screen.dart';

enum _Return {
  gstr1('GSTR-1'),
  gstr3b('GSTR-3B'),
  gstr2b('GSTR-2B'),
  cmp08('CMP-08'),
  tds('TDS and TCS');

  final String label;
  const _Return(this.label);
}

/// The GST returns of a month or quarter, made from the bills, with what to put right first.
class GstScreen extends StatefulWidget {
  const GstScreen({super.key});

  @override
  State<GstScreen> createState() => _GstScreenState();
}

class _GstScreenState extends State<GstScreen> {
  _Return? _chosen;
  int _period = 1; // The month before this one: that is the one to file.
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    if (!ctrl.canViewBusinessTotals) return const RestrictedView(what: 'Tax returns are');
    final p = ctrl.profile;
    final settings = ctrl.billSettings;
    final tabs = [
      if (p.gstEnabled && !p.compositionScheme) ...[_Return.gstr1, _Return.gstr3b, _Return.gstr2b],
      if (p.gstEnabled && p.compositionScheme) _Return.cmp08,
      _Return.tds,
    ];
    final shown = tabs.contains(_chosen) ? _chosen! : tabs.first;
    // CMP-08 is always for a quarter, GSTR-2B always for a month.
    final quarterly = shown == _Return.cmp08 || (settings.filesQuarterly && shown != _Return.gstr2b);
    final periods = returnPeriods(DateTime.now(), quarterly: quarterly);
    final period = periods[_period.clamp(0, periods.length - 1)];
    final side = context.isMobile ? 16.0 : 24.0;

    return ListView(
      padding: EdgeInsets.fromLTRB(side, 14, side, 96),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1000),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (final t in tabs)
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: ChoiceChip(
                            label: Text(t.label),
                            selected: t == shown,
                            onSelected: (_) => setState(() => _chosen = t),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<int>(
                        key: ValueKey(quarterly),
                        initialValue: _period.clamp(0, periods.length - 1),
                        isExpanded: true,
                        decoration: const InputDecoration(labelText: 'For', isDense: true),
                        items: [
                          for (final (i, r) in periods.indexed) DropdownMenuItem(value: i, child: Text(r.label)),
                        ],
                        onChanged: (v) => setState(() => _period = v ?? _period),
                      ),
                    ),
                    if (shown == _Return.gstr1 || shown == _Return.gstr3b) ...[
                      const SizedBox(width: 10),
                      FilterChip(
                        label: const Text('Quarterly'),
                        selected: settings.filesQuarterly,
                        onSelected: !ctrl.canManageSettings
                            ? null
                            : (v) => runWithFeedback(
                                  context,
                                  () => ctrl.saveBillSettings(settings.copyWith(filesQuarterly: v)),
                                ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 14),
                ...switch (shown) {
                  _Return.gstr1 => _gstr1(ctrl, period, settings.hsnDigits),
                  _Return.gstr3b => _gstr3b(ctrl, period),
                  _Return.gstr2b => _gstr2b(ctrl, period),
                  _Return.cmp08 => _cmp08(ctrl, period, settings.compositionRate),
                  _Return.tds => _tds(ctrl, period),
                },
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _card(String title, List<Widget> children, {String? about}) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: SmrtSurface(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: Theme.of(context).textTheme.titleSmall),
              if (about != null) Text(about, style: Theme.of(context).textTheme.bodySmall),
              const SizedBox(height: 6),
              ...children,
            ],
          ),
        ),
      );

  Widget _buttons(List<(IconData, String, VoidCallback)> buttons) => Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final (icon, label, onTap) in buttons)
              OutlinedButton.icon(
                onPressed: _busy ? null : onTap,
                icon: Icon(icon, size: 16),
                label: Text(label),
              ),
          ],
        ),
      );

  static String _name(String form, GstData data, LedgerController ctrl) =>
      '${form}_${ctrl.profile.gstin.isEmpty ? '' : '${ctrl.profile.gstin}_'}${data.returnPeriod}';

  List<Widget> _gstr1(LedgerController ctrl, ({String label, DateTime from, DateTime to}) period, int digits) {
    final data = ctrl.getGstData(period.from, period.to);
    final r = Gstr1(data, hsnDigits: digits);
    final fmt = ctrl.formatMoney;
    String count(int n, String one) => '$n $one${n == 1 ? '' : 's'}';
    TaxSum of(Iterable<Invoice> docs, {bool notes = false}) {
      final s = TaxSum();
      for (final d in docs) {
        for (final v in Gstr1.ratesOf(d).values) {
          s.addSum(v, minus: notes && d.invoiceType.isReturnOrNote);
        }
      }
      return s;
    }

    final small = TaxSum();
    r.b2cSmall.values.forEach(small.addSum);
    final untaxed = r.untaxed.values.fold(Money.zero, (t, v) => t + v.nil + v.exempt + v.nonGst);
    Widget table(String name, String about, TaxSum s) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(name, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5)),
                    Text(about, style: Theme.of(context).textTheme.bodySmall),
                  ],
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(fmt(s.taxable), style: SmrtTheme.numeric(size: 13.5)),
                  Text('GST ${fmt(s.tax)}', style: Theme.of(context).textTheme.bodySmall),
                ],
              ),
            ],
          ),
        );

    return [
      _problems(r.problems),
      if (ctrl.canExport)
        _buttons([
          (
            LucideIcons.fileJson,
            'File for the GST portal',
            () => _export(ctrl, _name('GSTR1', data, ctrl), r.toPortalJson(), json: true, problems: r.problems.length),
          ),
          (LucideIcons.sheet, 'Excel', () => _export(ctrl, _name('GSTR1', data, ctrl), r.toExcel())),
        ]),
      _card('Sales with GST', about: 'By the tables of the form', [
        table('To buyers with a GSTIN', 'Table 4 and 6 · ${count(r.b2b.length, 'bill')}', of(r.b2b)),
        table('Large bills to other states', 'Table 5 · ${count(r.b2cLarge.length, 'bill')}', of(r.b2cLarge)),
        table('Exports', 'Table 6 · ${count(r.exports.length, 'bill')}', of(r.exports)),
        table('Other sales without a GSTIN', 'Table 7, added up by state and rate', small),
        table(
          'Credit and debit notes',
          'Table 9 · ${count(r.notesRegistered.length + r.notesUnregistered.length, 'note')}',
          of([...r.notesRegistered, for (final n in r.notesUnregistered) n.$1], notes: true),
        ),
        const Divider(height: 16),
        AmountRow('Nil rated, exempt and outside GST (table 8)', fmt(untaxed)),
        AmountRow('All sales', fmt(r.total.taxable), strong: true),
        AmountRow('GST on them', fmt(r.total.tax)),
      ]),
      _card('Goods and services by HSN', about: 'Table 12', [
        if (r.hsnB2b.isEmpty && r.hsnB2c.isEmpty) const Text('Nothing to list.'),
        for (final (title, rows) in [('To buyers with a GSTIN', r.hsnB2b), ('To others', r.hsnB2c)])
          if (rows.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(title, style: Theme.of(context).textTheme.labelSmall),
            ),
            for (final h in rows)
              AmountRow(
                '${h.code} · ${h.rate.format()}${h.unit == 'NA' ? '' : ' · ${QtyMilli(h.quantityMilli).format()} ${h.unit}'}',
                fmt(h.sum.taxable),
              ),
          ],
      ]),
      _card('Numbers used', about: 'Table 13', [
        if (r.series.isEmpty) const Text('No documents in this period.'),
        for (final s in r.series)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Text(
              '${s.name}: ${s.first} to ${s.last}, ${s.total} in all${s.cancelled == 0 ? '' : ', ${s.cancelled} cancelled'}',
              style: const TextStyle(fontSize: 13),
            ),
          ),
      ]),
    ];
  }

  Widget _problems(List<GstProblem> problems) {
    final c = context.colors;
    if (problems.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: SmrtSurface(
        color: c.warningSoft,
        padding: const EdgeInsets.fromLTRB(14, 10, 6, 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Put right before you file (${problems.length})',
              style: Theme.of(context).textTheme.titleSmall?.copyWith(color: c.warning),
            ),
            for (final p in problems.take(30))
              InkWell(
                onTap: p.billId == null ? null : () => openBill(context, p.billId!),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 7),
                  child: Row(
                    children: [
                      Expanded(child: Text(p.message, style: const TextStyle(fontSize: 13))),
                      if (p.billId != null) const Icon(LucideIcons.chevronRight, size: 15),
                    ],
                  ),
                ),
              ),
            if (problems.length > 30) Text('and ${problems.length - 30} more'),
          ],
        ),
      ),
    );
  }

  List<Widget> _taxRow(LedgerController ctrl, String label, TaxSum s) => [
        AmountRow(label, ctrl.formatMoney(s.taxable)),
        if (!s.tax.isZero)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(
              [
                if (!s.igst.isZero) 'IGST ${ctrl.formatMoney(s.igst)}',
                if (!s.cgst.isZero) 'CGST ${ctrl.formatMoney(s.cgst)}',
                if (!s.sgst.isZero) 'SGST ${ctrl.formatMoney(s.sgst)}',
                if (!s.cess.isZero) 'Cess ${ctrl.formatMoney(s.cess)}',
              ].join(' · '),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
      ];

  List<Widget> _gstr3b(LedgerController ctrl, ({String label, DateTime from, DateTime to}) period) {
    final data = ctrl.getGstData(period.from, period.to);
    final r = Gstr3b(data);
    final fmt = ctrl.formatMoney;
    final pay = r.payment;
    return [
      if (ctrl.canExport)
        _buttons([(LucideIcons.sheet, 'Excel', () => _export(ctrl, _name('GSTR3B', data, ctrl), r.toExcel()))]),
      _card('To pay in cash', about: 'After using the credit of this period only. Credit left from earlier '
          'months is on the portal and lowers it further.', [
        for (final t in pay.rows)
          if (t.payable.isPositive || t.creditLeft.isPositive) ...[
            AmountRow(t.name, fmt(t.cash)),
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                '${fmt(t.payable)} due, ${fmt(t.byCredit)} paid by credit'
                '${t.creditLeft.isPositive ? ', ${fmt(t.creditLeft)} credit left over' : ''}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ],
        if (pay.reverseCharge.isPositive) AmountRow('Reverse charge', fmt(pay.reverseCharge)),
        AmountRow('Total', fmt(pay.totalCash), strong: true),
      ]),
      _card('Sales', about: 'Table 3.1', [
        ..._taxRow(ctrl, '(a) Taxable sales', r.outward),
        ..._taxRow(ctrl, '(b) Exports and SEZ', r.zeroRated),
        AmountRow('(c) Nil rated and exempt', fmt(r.nilAndExempt)),
        ..._taxRow(ctrl, '(d) Purchases under reverse charge', r.reverseCharge),
        AmountRow('(e) Outside GST', fmt(r.nonGst)),
        if (r.soldUnderReverseCharge.isPositive)
          AmountRow('Sales on which the buyer pays the GST', fmt(r.soldUnderReverseCharge)),
      ]),
      if (r.interstateUnregistered.isNotEmpty)
        _card('To other states, buyers without a GSTIN', about: 'Table 3.2', [
          for (final e in r.interstateUnregistered.entries)
            ..._taxRow(ctrl, findIndianStateByCode(e.key)?.displayLabel ?? e.key, e.value),
        ]),
      _card('Input tax credit', about: 'Table 4. Check it against GSTR-2B before you claim it.', [
        ..._taxRow(ctrl, '(A)(3) Reverse charge', r.itcReverseCharge),
        ..._taxRow(ctrl, '(A)(5) All other purchases', r.itcOther),
        ..._taxRow(ctrl, '(B)(1) Blocked by law', r.itcBlocked),
        ..._taxRow(ctrl, '(B)(2) Not claimed', r.itcNotClaimed),
        const Divider(height: 14),
        AmountRow('(C) Credit to use', fmt(r.itc.tax), strong: true),
      ]),
      _card('Purchases without GST', about: 'Table 5', [
        AmountRow('From other states', fmt(r.exemptPurchasesInter)),
        AmountRow('Within the state', fmt(r.exemptPurchasesIntra)),
      ]),
    ];
  }

  Future<void> _import2b(LedgerController ctrl, String period) async {
    final picked = await FilePicker.pickFile(type: FileType.custom, allowedExtensions: const ['json', 'xlsx']);
    if (picked == null || !mounted) return;
    setState(() => _busy = true);
    String? month;
    await runWithFeedback(context, () async {
      final bytes = await picked.readAsBytes();
      await VaultFileStore.discardPickedCopy(picked.path);
      month = await ctrl.importGstr2b(bytes, fallbackPeriod: period);
      return 'Read ${ctrl.getGstr2b(month!).length} supplier bills.';
    });
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (month == null) return;
      // Show the month the file is for.
      final at = returnPeriods(DateTime.now(), quarterly: false)
          .indexWhere((p) => '${'${p.to.month}'.padLeft(2, '0')}${p.to.year}' == month);
      if (at >= 0) _period = at;
    });
  }

  List<Widget> _gstr2b(LedgerController ctrl, ({String label, DateTime from, DateTime to}) period) {
    final month = '${'${period.to.month}'.padLeft(2, '0')}${period.to.year}';
    final lines = ctrl.getGstr2b(month);
    final fmt = ctrl.formatMoney;
    final load = ctrl.canCreate
        ? (LucideIcons.fileInput, lines.isEmpty ? 'Open the GSTR-2B file' : 'Open a newer file', () => _import2b(ctrl, month))
        : null;
    if (lines.isEmpty) {
      return [
        const SheetNote(
          'On the GST portal choose Returns, GSTR-2B, Download, and take the JSON or Excel file. '
          'Then open it here to see which purchase bills your suppliers have reported.',
        ),
        const SizedBox(height: 12),
        if (load != null) _buttons([load]),
      ];
    }
    final booked = ctrl
        .getGstData(DateTime(period.from.year - 1, period.from.month), period.to)
        .live
        .where((d) => !d.isSale && !d.invoiceType.isNonPostingDoc && !d.isReverseCharge)
        .toList();
    final matches = match2b(lines, booked, missingFrom: period.from);
    final c = context.colors;
    final claimable = lines.fold(
      Money.zero,
      (t, l) => !l.itcAvailable ? t : (l.isCreditNote ? t - l.tax : t + l.tax),
    );
    (Color, Color) tint(MatchKind k) => switch (k) {
          MatchKind.matched => (c.credit, c.creditSoft),
          MatchKind.different => (c.warning, c.warningSoft),
          _ => (c.debit, c.debitSoft),
        };
    return [
      _buttons([
        ?load,
        if (ctrl.canExport)
          (
            LucideIcons.sheet,
            'Excel',
            () => _export(
                  ctrl,
                  'GSTR2B_check_$month',
                  Xlsx.write({
                    'Compared': [
                      ['Result', 'Supplier GSTIN', 'Supplier', 'Bill', 'Date', 'Value in 2B', 'GST in 2B', 'Value in books', 'GST in books'],
                      for (final m in matches)
                        [
                          m.kind.label,
                          m.reported?.supplierGstin ?? m.booked!.partyGstin,
                          m.reported?.supplierName ?? m.booked!.partyName,
                          m.reported?.docNo ?? m.booked!.invoiceNo,
                          m.reported?.docDate ?? m.booked!.invoiceDate,
                          m.reported?.taxable, m.reported?.tax, m.booked?.taxableAmount, m.booked?.totalTax, //
                        ],
                    ],
                  }),
                ),
          ),
      ]),
      _card('In short', [
        AmountRow('Credit you can claim by GSTR-2B', fmt(claimable), strong: true),
        for (final k in MatchKind.values) AmountRow(k.label, '${matches.where((m) => m.kind == k).length}'),
      ]),
      for (final m in matches)
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: SmrtSurface(
            padding: EdgeInsets.zero,
            child: ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 14),
              onTap: m.booked == null ? null : () => openBill(context, m.booked!.id),
              title: Text(
                m.reported == null || m.reported!.supplierName.isEmpty
                    ? m.booked?.partyName ?? m.reported!.supplierGstin
                    : m.reported!.supplierName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                [
                  '${m.reported?.docNo ?? m.booked!.invoiceNo} · ${DateHelpers.shortDate.format(m.reported?.docDate ?? m.booked!.invoiceDate)}',
                  if (m.kind == MatchKind.different)
                    'GST ${fmt(m.reported!.tax)} reported, ${fmt(m.booked!.totalTax)} in your books',
                  if (m.reported?.itcAvailable == false) 'credit not available',
                ].join('\n'),
              ),
              trailing: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(fmt(m.reported?.tax ?? m.booked!.totalTax), style: SmrtTheme.numeric(size: 13.5)),
                  const SizedBox(height: 3),
                  StatusTag(
                    label: switch (m.kind) {
                      MatchKind.matched => 'Matched',
                      MatchKind.different => 'Differs',
                      MatchKind.onlyIn2b => 'Not in books',
                      MatchKind.onlyInBooks => 'Not reported',
                    },
                    fg: tint(m.kind).$1,
                    bg: tint(m.kind).$2,
                  ),
                ],
              ),
            ),
          ),
        ),
    ];
  }

  List<Widget> _cmp08(LedgerController ctrl, ({String label, DateTime from, DateTime to}) period, RateBps rate) {
    final data = ctrl.getGstData(period.from, period.to);
    final r = Cmp08(data, rate: rate);
    final fmt = ctrl.formatMoney;
    return [
      if (ctrl.canExport)
        _buttons([(LucideIcons.sheet, 'Excel', () => _export(ctrl, _name('CMP08', data, ctrl), r.toExcel(data)))]),
      _card('This quarter', about: 'For GSTR-4, add up the four quarters.', [
        AmountRow('Sales, exempt ones too', fmt(r.turnover)),
        AmountRow('CGST', fmt(r.tax.cgst)),
        AmountRow('SGST', fmt(r.tax.sgst)),
        ..._taxRow(ctrl, 'Purchases under reverse charge', r.reverseCharge),
        const Divider(height: 14),
        AmountRow('To pay', fmt(r.payable), strong: true),
      ]),
      SheetNote('Worked out at ${rate.format()}: ${kCompositionRatesBps[rate.bps] ?? 'your own rate'}. '
          'You can change it in Settings, under Bills and GST.'),
    ];
  }

  List<Widget> _tds(LedgerController ctrl, ({String label, DateTime from, DateTime to}) period) {
    final rows = ctrl.getTaxAtSource(period.from, period.to);
    final fmt = ctrl.formatMoney;
    const kinds = {
      'tds_receivable': ('TDS kept back from you', 'Claim it in your income-tax return'),
      'tds_payable': ('TDS you kept back', 'Pay it to the government'),
      'tcs_payable': ('TCS you collected', 'Pay it to the government'),
      'tcs_receivable': ('TCS you paid to suppliers', 'Claim it in your income-tax return'),
    };
    if (rows.isEmpty) {
      return const [
        SheetNote('No TDS or TCS in this period. You enter TDS with a payment or on a purchase bill, and TCS on a bill.'),
      ];
    }
    return [
      if (ctrl.canExport)
        _buttons([
          (
            LucideIcons.sheet,
            'Excel',
            () => _export(ctrl, 'TDS_TCS_${DateHelpers.isoDate.format(period.from)}', _tdsExcel(rows, kinds)),
          ),
        ]),
      for (final MapEntry(key: kind, value: (title, about)) in kinds.entries)
        if (rows.any((r) => r.kind == kind))
          _card(title, about: about, [
            for (final r in rows.where((r) => r.kind == kind)) ...[
              AmountRow(r.partyName, fmt(r.tax)),
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  [
                    r.document,
                    DateHelpers.shortDate.format(r.date),
                    if (r.section.isNotEmpty) 'section ${r.section}',
                    r.pan.isEmpty ? 'PAN missing' : 'PAN ${r.pan}',
                    'on ${fmt(r.base)}',
                  ].join(' · '),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            ],
            const Divider(height: 14),
            AmountRow(
              'Total',
              fmt(rows.where((r) => r.kind == kind).fold(Money.zero, (t, r) => t + r.tax)),
              strong: true,
            ),
          ]),
    ];
  }

  static Uint8List _tdsExcel(List<TaxAtSourceRow> rows, Map<String, (String, String)> kinds) => Xlsx.write({
        'TDS and TCS': [
          ['Kind', 'Party', 'PAN', 'Document', 'Date', 'Section', 'Rate %', 'On', 'Tax'],
          for (final r in rows)
            [kinds[r.kind]!.$1, r.partyName, r.pan, r.document, r.date, r.section, r.rate.bps / 100, r.base, r.tax],
        ],
      });

  Future<void> _export(LedgerController ctrl, String name, Uint8List bytes, {bool json = false, int problems = 0}) async {
    if (problems > 0) {
      final go = await confirmAction(
        context,
        title: 'Make the file anyway?',
        message: 'There ${problems == 1 ? 'is 1 thing' : 'are $problems things'} to put right. The portal may refuse the file.',
        action: 'Make it',
      );
      if (!go || !mounted) return;
    }
    await runWithFeedback(context, () => ctrl.exportReturn(name, bytes, json: json));
  }
}
