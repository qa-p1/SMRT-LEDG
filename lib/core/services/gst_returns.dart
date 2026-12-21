import 'dart:convert';
import 'dart:typed_data';

import '../constants/accounting_constants.dart';
import '../constants/gst_rates.dart';
import '../constants/indian_states.dart';
import '../models/bill_draft.dart';
import '../models/business_profile.dart';
import '../models/invoice.dart';
import '../models/ledger_entry.dart';
import '../models/money.dart';
import '../utils/date_helpers.dart';
import 'xlsx.dart';

/// Everything the returns of one period are made from.
class GstData {
  final BusinessProfile business;
  final DateTime from;
  final DateTime to;

  /// Bills and notes of the period with their lines, also cancelled and deleted ones: their numbers
  /// must be listed.
  final List<Invoice> documents;

  /// The bills that credit and debit notes refer to, by id.
  final Map<String, Invoice> sources;

  /// Entries with GST that have no bill, such as a cash sale typed as "Cash in".
  final List<LedgerEntry> entriesWithoutBill;

  /// The state of each party, by id, for [entriesWithoutBill].
  final Map<String, ({String gstin, String state})> parties;

  const GstData({
    required this.business,
    required this.from,
    required this.to,
    required this.documents,
    this.sources = const {},
    this.entriesWithoutBill = const [],
    this.parties = const {},
  });

  Iterable<Invoice> get live =>
      documents.where((d) => !d.isCancelled && !d.isDraft && d.deletedAt == null);

  /// MMYYYY of the last month, as the portal writes a period.
  String get returnPeriod => '${'${to.month}'.padLeft(2, '0')}${to.year}';
}

/// Taxable value and taxes added up. A credit note is added with a minus.
class TaxSum {
  Money taxable = Money.zero, cgst = Money.zero, sgst = Money.zero, igst = Money.zero, cess = Money.zero;

  Money get tax => cgst + sgst + igst + cess;
  bool get isZero => taxable.isZero && tax.isZero;

  void addLine(InvoiceLineItem l, {bool minus = false}) =>
      add(l.taxableValue, l.cgstAmount, l.sgstAmount, l.igstAmount, l.cessAmount, minus: minus);

  void add(Money value, Money c, Money s, Money i, Money ce, {bool minus = false}) {
    Money sign(Money m) => minus ? -m : m;
    taxable += sign(value);
    cgst += sign(c);
    sgst += sign(s);
    igst += sign(i);
    cess += sign(ce);
  }

  void addSum(TaxSum o, {bool minus = false}) => add(o.taxable, o.cgst, o.sgst, o.igst, o.cess, minus: minus);
}

/// Something to put right before filing.
class GstProblem {
  final String message;
  final String? billId;
  const GstProblem(this.message, {this.billId});
}

typedef RateSums = Map<RateBps, TaxSum>;

class HsnRow {
  final String code;
  final String description;
  final String unit;
  final RateBps rate;
  int quantityMilli = 0;
  final TaxSum sum = TaxSum();
  HsnRow(this.code, this.description, this.unit, this.rate);
}

class DocSeries {
  /// The portal's number for the kind of document: 1 bills, 4 debit notes, 5 credit notes.
  final int kind;
  final String name;
  final String first;
  final String last;
  final int total;
  final int cancelled;
  const DocSeries(this.kind, this.name, this.first, this.last, this.total, this.cancelled);
}

/// GSTR-1: what was sold, in the tables of the GST portal.
class Gstr1 {
  final GstData data;

  /// Table 4: bills to buyers with a GSTIN, also SEZ and deemed exports.
  final List<Invoice> b2b = [];

  /// Table 5: large interstate bills to buyers without one.
  final List<Invoice> b2cLarge = [];

  /// Table 6A.
  final List<Invoice> exports = [];

  /// Table 7, by (interstate, place of supply, rate). Notes to small buyers are taken off here.
  final Map<(bool, String, RateBps), TaxSum> b2cSmall = {};

  /// Table 8, by (interstate, buyer has a GSTIN).
  final Map<(bool, bool), ({Money nil, Money exempt, Money nonGst})> untaxed = {};

  /// Table 9B, to buyers with a GSTIN.
  final List<Invoice> notesRegistered = [];

  /// Table 9B, about exports and large interstate bills.
  final List<(Invoice, String kind)> notesUnregistered = [];

  /// Table 12.
  final List<HsnRow> hsnB2b = [];
  final List<HsnRow> hsnB2c = [];

  /// Table 13.
  final List<DocSeries> series = [];
  final List<GstProblem> problems = [];
  final TaxSum total = TaxSum();

  /// [hsnDigits]: 4, or 6 for a turnover above ₹5 crore (Notification 78/2020-Central Tax).
  Gstr1(this.data, {int hsnDigits = 4}) {
    final own = data.business.stateCode;
    final hsn = <(bool, String, String, RateBps), HsnRow>{};
    if (data.business.gstin.isEmpty) {
      problems.add(const GstProblem('Add your own GSTIN in Settings.'));
    }

    for (final d in data.live) {
      if (!d.isSale || d.invoiceType.isNonPostingDoc || !d.gstApplied) continue;
      final minus = d.invoiceType.isReturnOrNote;
      final isNote = minus || d.invoiceType == VoucherType.saleDebitNote;
      final registered = d.partyGstin.isNotEmpty;
      _check(d, hsnDigits);

      for (final l in d.items) {
        total.addLine(l, minus: minus);
        _addHsn(hsn, l, registered: registered, minus: minus);
        if (l.taxKind != LineTaxKind.taxable || (l.gstRate.bps == 0 && !d.supplyKind.isAlwaysInterstate)) {
          final key = (d.isInterstate, registered);
          final was = untaxed[key] ?? (nil: Money.zero, exempt: Money.zero, nonGst: Money.zero);
          final v = minus ? -l.taxableValue : l.taxableValue;
          untaxed[key] = (
            nil: was.nil + (l.taxKind == LineTaxKind.taxable || l.taxKind == LineTaxKind.nilRated ? v : Money.zero),
            exempt: was.exempt + (l.taxKind == LineTaxKind.exempt ? v : Money.zero),
            nonGst: was.nonGst + (l.taxKind == LineTaxKind.nonGst ? v : Money.zero),
          );
        }
      }
      final rates = ratesOf(d);
      if (rates.isEmpty) continue; // Everything on it is in table 8.

      if (isNote) {
        final source = data.sources[d.sourceDocId];
        final kind = (source ?? d).supplyKind;
        if (kind.isExport) {
          notesUnregistered.add((d, kind == SupplyKind.exportLut ? 'EXPWOP' : 'EXPWP'));
        } else if (registered) {
          notesRegistered.add(d);
        } else if (_isLarge(source ?? d)) {
          notesUnregistered.add((d, 'B2CL'));
        } else {
          _addSmall(d, rates, minus: minus);
        }
      } else if (d.supplyKind.isExport) {
        exports.add(d);
      } else if (registered) {
        b2b.add(d);
      } else if (_isLarge(d)) {
        b2cLarge.add(d);
      } else {
        _addSmall(d, rates, minus: false);
      }
    }

    for (final e in data.entriesWithoutBill) {
      if (!_isSaleEntry(e)) continue;
      final party = data.parties[e.partyId];
      final sum = TaxSum()..add(e.taxableAmount, e.cgstAmount, e.sgstAmount, e.igstAmount, e.cessAmount);
      total.addSum(sum);
      final state = e.isInterstate && (party?.state ?? '').isNotEmpty ? party!.state : own;
      (b2cSmall[(e.isInterstate, state, e.gstRate)] ??= TaxSum()).addSum(sum);
      problems.add(GstProblem(
        (party?.gstin ?? '').isNotEmpty
            ? '${e.voucherNo} is a sale with GST to a buyer who has a GSTIN, but there is no bill. Make a bill so that they can claim the tax.'
            : '${e.voucherNo} is a sale with GST and no bill. It is counted in table 7, but not in the HSN summary.',
      ));
    }

    b2cSmall.removeWhere((_, s) => s.isZero);
    untaxed.removeWhere((_, v) => v.nil.isZero && v.exempt.isZero && v.nonGst.isZero);
    final rows = hsn.entries.where((e) => !e.value.sum.isZero || e.value.quantityMilli != 0).toList()
      ..sort((a, b) => a.value.code != b.value.code
          ? a.value.code.compareTo(b.value.code)
          : a.value.rate.bps.compareTo(b.value.rate.bps));
    for (final e in rows) {
      (e.key.$1 ? hsnB2b : hsnB2c).add(e.value);
    }
    _listNumbers();
  }

  static bool _isSaleEntry(LedgerEntry e) =>
      e.voucherType == VoucherType.cashIn || e.voucherType == VoucherType.youGave;

  static bool _isLarge(Invoice d) =>
      d.isInterstate && d.grandTotal.paise > b2cLargeLimitPaise(d.invoiceDate);

  /// The taxable lines of a bill by rate. Lines without tax belong in table 8, except on an export,
  /// which is listed whole.
  static RateSums ratesOf(Invoice d) {
    final out = <RateBps, TaxSum>{};
    for (final l in d.items) {
      if (l.taxKind != LineTaxKind.taxable) continue;
      if (l.gstRate.bps == 0 && !d.supplyKind.isAlwaysInterstate) continue;
      (out[l.gstRate] ??= TaxSum()).addLine(l);
    }
    return out;
  }

  void _addSmall(Invoice d, RateSums rates, {required bool minus}) {
    for (final e in rates.entries) {
      (b2cSmall[(d.isInterstate, d.placeOfSupplyCode, e.key)] ??= TaxSum()).addSum(e.value, minus: minus);
    }
  }

  void _addHsn(
    Map<(bool, String, String, RateBps), HsnRow> rows,
    InvoiceLineItem l, {
    required bool registered,
    required bool minus,
  }) {
    if (l.hsnSac.isEmpty) return;
    final unit = l.hsnSac.startsWith('99') ? 'NA' : gstUnitCode(l.unit);
    final row = rows[(registered, l.hsnSac, unit, l.gstRate)] ??= HsnRow(l.hsnSac, l.itemName, unit, l.gstRate);
    if (unit != 'NA') row.quantityMilli += minus ? -l.quantity.milli : l.quantity.milli;
    row.sum.addLine(l, minus: minus);
  }

  void _check(Invoice d, int hsnDigits) {
    void problem(String text) => problems.add(GstProblem('${d.invoiceNo}: $text', billId: d.id));
    if (!isValidGstNumber(d.invoiceNo)) {
      problem('the number may have at most 16 letters, digits, "-" and "/".');
    }
    if (d.partyGstin.isNotEmpty && !GstinValidator.isValid(d.partyGstin)) {
      problem('the GSTIN of ${d.partyName} is not valid.');
    }
    if (d.supplyKind.isSez && d.partyGstin.isEmpty) problem('a supply to SEZ needs the GSTIN of the buyer.');
    if (d.placeOfSupplyCode.isEmpty) problem('the place of supply is missing.');
    final required = d.partyGstin.isEmpty && hsnDigits == 4 ? 0 : hsnDigits;
    for (final l in d.items) {
      if (l.isCharge && l.hsnSac.isEmpty) continue;
      if (l.hsnSac.length < required) {
        problem(l.hsnSac.isEmpty
            ? '"${l.itemName}" has no HSN or SAC code.'
            : 'the HSN code of "${l.itemName}" needs at least $required digits.');
      }
    }
  }

  void _listNumbers() {
    const kinds = {
      VoucherType.saleInvoice: (1, 'Bills'),
      VoucherType.saleDebitNote: (4, 'Debit notes'),
      VoucherType.creditNote: (5, 'Credit notes'),
      VoucherType.salesReturn: (5, 'Credit notes'),
    };
    final groups = <(int, String, String), List<Invoice>>{};
    for (final d in data.documents) {
      final kind = kinds[d.invoiceType];
      if (kind == null || d.isDraft) continue;
      final split = RegExp(r'^(.*?)(\d+)$').firstMatch(d.invoiceNo);
      (groups[(kind.$1, kind.$2, split?.group(1) ?? d.invoiceNo)] ??= []).add(d);
    }
    BigInt sequence(Invoice d) =>
        BigInt.tryParse(RegExp(r'(\d+)$').firstMatch(d.invoiceNo)?.group(1) ?? '') ?? BigInt.zero;
    final keys = groups.keys.toList()
      ..sort((a, b) => a.$1 != b.$1 ? a.$1.compareTo(b.$1) : a.$3.compareTo(b.$3));
    for (final key in keys) {
      final docs = groups[key]!..sort((a, b) => sequence(a).compareTo(sequence(b)));
      series.add(DocSeries(
        key.$1,
        key.$2,
        docs.first.invoiceNo,
        docs.last.invoiceNo,
        docs.length,
        docs.where((d) => d.isCancelled || d.deletedAt != null).length,
      ));
    }
  }

  // ---------------------------------------------------------------------------
  // The file for the GST portal
  // ---------------------------------------------------------------------------

  /// The JSON for "Returns → GSTR-1 → Prepare offline → Upload".
  ///
  /// GSTN publishes the format only through its offline tool. This follows that tool's files, with
  /// table 12 split into B2B and B2C as required since May 2025.
  Uint8List toPortalJson() => Uint8List.fromList(utf8.encode(jsonEncode(portalMap())));

  Map<String, Object?> portalMap() {
    final byGstin = <String, List<Invoice>>{};
    for (final d in b2b) {
      (byGstin[d.partyGstin] ??= []).add(d);
    }
    final largeByState = <String, List<Invoice>>{};
    for (final d in b2cLarge) {
      (largeByState[d.placeOfSupplyCode] ??= []).add(d);
    }
    final notesByGstin = <String, List<Invoice>>{};
    for (final d in notesRegistered) {
      (notesByGstin[d.partyGstin] ??= []).add(d);
    }
    String noteType(Invoice d) => d.invoiceType == VoucherType.saleDebitNote ? 'D' : 'C';

    return {
      'gstin': data.business.gstin,
      'fp': data.returnPeriod,
      'version': 'GST3.2.1',
      'hash': 'hash',
      if (byGstin.isNotEmpty)
        'b2b': [
          for (final e in byGstin.entries)
            {
              'ctin': e.key,
              'inv': [
                for (final d in e.value)
                  {
                    'inum': d.invoiceNo,
                    'idt': _date(d.invoiceDate),
                    'val': _num(d.grandTotal),
                    'pos': d.placeOfSupplyCode,
                    'rchrg': d.isReverseCharge ? 'Y' : 'N',
                    'inv_typ': _supplyCode(d.supplyKind),
                    'itms': _items(d),
                  },
              ],
            },
        ],
      if (largeByState.isNotEmpty)
        'b2cl': [
          for (final e in largeByState.entries)
            {
              'pos': e.key,
              'inv': [
                for (final d in e.value)
                  {
                    'inum': d.invoiceNo,
                    'idt': _date(d.invoiceDate),
                    'val': _num(d.grandTotal),
                    'itms': _items(d),
                  },
              ],
            },
        ],
      if (b2cSmall.isNotEmpty)
        'b2cs': [
          for (final e in b2cSmall.entries)
            {
              'sply_ty': e.key.$1 ? 'INTER' : 'INTRA',
              'rt': _rate(e.key.$3),
              'typ': 'OE',
              'pos': e.key.$2,
              'txval': _num(e.value.taxable),
              ..._taxes(e.value, interstate: e.key.$1),
            },
        ],
      if (exports.isNotEmpty)
        'exp': [
          for (final (code, kind) in [('WPAY', SupplyKind.exportWithTax), ('WOPAY', SupplyKind.exportLut)])
            if (exports.any((d) => d.supplyKind == kind))
              {
                'exp_typ': code,
                'inv': [
                  for (final d in exports.where((d) => d.supplyKind == kind))
                    {
                      'inum': d.invoiceNo,
                      'idt': _date(d.invoiceDate),
                      'val': _num(d.grandTotal),
                      if (d.portCode.isNotEmpty) 'sbpcode': d.portCode,
                      if (d.shippingBillNo.isNotEmpty) 'sbnum': d.shippingBillNo,
                      if (d.shippingBillDate != null) 'sbdt': _date(d.shippingBillDate!),
                      'itms': [
                        for (final r in ratesOf(d).entries)
                          {
                            'txval': _num(r.value.taxable),
                            'rt': _rate(r.key),
                            'iamt': _num(r.value.igst),
                            'csamt': _num(r.value.cess),
                          },
                      ],
                    },
                ],
              },
        ],
      if (notesByGstin.isNotEmpty)
        'cdnr': [
          for (final e in notesByGstin.entries)
            {
              'ctin': e.key,
              'nt': [
                for (final d in e.value)
                  {
                    'nt_num': d.invoiceNo,
                    'nt_dt': _date(d.invoiceDate),
                    'ntty': noteType(d),
                    'val': _num(d.grandTotal),
                    'pos': d.placeOfSupplyCode,
                    'rchrg': d.isReverseCharge ? 'Y' : 'N',
                    'inv_typ': _supplyCode(d.supplyKind),
                    'itms': _items(d),
                  },
              ],
            },
        ],
      if (notesUnregistered.isNotEmpty)
        'cdnur': [
          for (final (d, kind) in notesUnregistered)
            {
              'typ': kind,
              'nt_num': d.invoiceNo,
              'nt_dt': _date(d.invoiceDate),
              'ntty': noteType(d),
              'val': _num(d.grandTotal),
              if (kind == 'B2CL') 'pos': d.placeOfSupplyCode,
              'itms': _items(d),
            },
        ],
      if (untaxed.isNotEmpty)
        'nil': {
          'inv': [
            for (final e in untaxed.entries)
              {
                'sply_ty': '${e.key.$1 ? 'INTR' : 'INTRA'}${e.key.$2 ? 'B2B' : 'B2C'}',
                'expt_amt': _num(e.value.exempt),
                'nil_amt': _num(e.value.nil),
                'ngsup_amt': _num(e.value.nonGst),
              },
          ],
        },
      if (hsnB2b.isNotEmpty || hsnB2c.isNotEmpty)
        'hsn': {
          if (hsnB2b.isNotEmpty) 'hsn_b2b': _hsnJson(hsnB2b),
          if (hsnB2c.isNotEmpty) 'hsn_b2c': _hsnJson(hsnB2c),
        },
      if (series.isNotEmpty)
        'doc_issue': {
          'doc_det': [
            for (final kind in {for (final s in series) s.kind})
              {
                'doc_num': kind,
                'docs': [
                  for (final (i, s) in series.where((s) => s.kind == kind).indexed)
                    {
                      'num': i + 1,
                      'from': s.first,
                      'to': s.last,
                      'totnum': s.total,
                      'cancel': s.cancelled,
                      'net_issue': s.total - s.cancelled,
                    },
                ],
              },
          ],
        },
    };
  }

  static List<Map<String, Object?>> _items(Invoice d) => [
        for (final r in ratesOf(d).entries)
          {
            // The offline tool numbers an item after its rate: 1801 for 18%.
            'num': r.key.bps + 1,
            'itm_det': {
              'txval': _num(r.value.taxable),
              'rt': _rate(r.key),
              ..._taxes(r.value, interstate: d.isInterstate),
            },
          },
      ];

  static Map<String, Object?> _taxes(TaxSum s, {required bool interstate}) => {
        if (interstate) 'iamt': _num(s.igst) else ...{'camt': _num(s.cgst), 'samt': _num(s.sgst)},
        'csamt': _num(s.cess),
      };

  static List<Map<String, Object?>> _hsnJson(List<HsnRow> rows) => [
        for (final (i, r) in rows.indexed)
          {
            'num': i + 1,
            'hsn_sc': r.code,
            'desc': r.description.length > 30 ? r.description.substring(0, 30) : r.description,
            'uqc': r.unit,
            'qty': r.quantityMilli % 1000 == 0 ? r.quantityMilli ~/ 1000 : _round(r.quantityMilli / 1000),
            'rt': _rate(r.rate),
            'txval': _num(r.sum.taxable),
            'iamt': _num(r.sum.igst),
            'camt': _num(r.sum.cgst),
            'samt': _num(r.sum.sgst),
            'csamt': _num(r.sum.cess),
          },
      ];

  static double _round(double v) => double.parse(v.toStringAsFixed(2));
  static num _num(Money m) => m.paise % 100 == 0 ? m.paise ~/ 100 : m.paise / 100;
  static num _rate(RateBps r) => r.bps % 100 == 0 ? r.bps ~/ 100 : r.bps / 100;
  static String _date(DateTime d) => '${'${d.day}'.padLeft(2, '0')}-${'${d.month}'.padLeft(2, '0')}-${d.year}';

  static String _supplyCode(SupplyKind k) => switch (k) {
        SupplyKind.sezWithTax => 'SEWP',
        SupplyKind.sezLut => 'SEWOP',
        SupplyKind.deemedExport => 'DE',
        _ => 'R',
      };

  // ---------------------------------------------------------------------------
  // The same as an Excel file, to check or to give to an accountant
  // ---------------------------------------------------------------------------

  Uint8List toExcel() => Xlsx.write(excelSheets());

  Map<String, List<List<Object?>>> excelSheets() {
    String place(String code) => findIndianStateByCode(code)?.displayLabel ?? code;
    List<List<Object?>> bills(List<Invoice> docs, {bool notes = false}) => [
          [
            'GSTIN', 'Party', notes ? 'Note no.' : 'Bill no.', 'Date', if (notes) 'Kind', 'Value',
            'Place of supply', 'Reverse charge', 'Type', 'Rate %', 'Taxable value', 'IGST', 'CGST', 'SGST/UTGST', 'Cess',
          ],
          for (final d in docs)
            for (final r in ratesOf(d).entries)
              [
                d.partyGstin, d.partyName, d.invoiceNo, d.invoiceDate,
                if (notes) d.invoiceType == VoucherType.saleDebitNote ? 'Debit note' : 'Credit note',
                d.grandTotal, place(d.placeOfSupplyCode), d.isReverseCharge ? 'Yes' : 'No', d.supplyKind.label,
                _rate(r.key), r.value.taxable, r.value.igst, r.value.cgst, r.value.sgst, r.value.cess,
              ],
        ];
    List<List<Object?>> hsn(List<HsnRow> rows) => [
          ['HSN/SAC', 'Description', 'Unit', 'Quantity', 'Rate %', 'Taxable value', 'IGST', 'CGST', 'SGST/UTGST', 'Cess'],
          for (final r in rows)
            [
              r.code, r.description, r.unit, r.quantityMilli / 1000, _rate(r.rate), r.sum.taxable,
              r.sum.igst, r.sum.cgst, r.sum.sgst, r.sum.cess,
            ],
        ];
    return {
      'b2b': bills(b2b),
      'b2cl': bills(b2cLarge),
      'b2cs': [
        ['Type', 'Place of supply', 'Rate %', 'Taxable value', 'IGST', 'CGST', 'SGST/UTGST', 'Cess'],
        for (final e in b2cSmall.entries)
          [
            e.key.$1 ? 'Interstate' : 'Within the state', place(e.key.$2), _rate(e.key.$3), e.value.taxable,
            e.value.igst, e.value.cgst, e.value.sgst, e.value.cess,
          ],
      ],
      'exp': bills(exports),
      'cdnr': bills(notesRegistered, notes: true),
      'cdnur': bills([for (final n in notesUnregistered) n.$1], notes: true),
      'exemp': [
        ['Supply', 'Buyer', 'Nil rated', 'Exempt', 'Outside GST'],
        for (final e in untaxed.entries)
          [
            e.key.$1 ? 'Interstate' : 'Within the state', e.key.$2 ? 'With GSTIN' : 'Without GSTIN',
            e.value.nil, e.value.exempt, e.value.nonGst,
          ],
      ],
      'hsn(b2b)': hsn(hsnB2b),
      'hsn(b2c)': hsn(hsnB2c),
      'docs': [
        ['Document', 'From', 'To', 'Total', 'Cancelled'],
        for (final s in series) [s.name, s.first, s.last, s.total, s.cancelled],
      ],
    };
  }
}

/// Rule 46 of the CGST Rules: at most 16 characters, letters, digits, "-" and "/".
bool isValidGstNumber(String number) => RegExp(r'^[A-Za-z0-9/-]{1,16}$').hasMatch(number);

/// The unit codes (UQC) of the GST portal.
String gstUnitCode(String unit) {
  const known = {
    'BAG', 'BAL', 'BDL', 'BKL', 'BOU', 'BOX', 'BTL', 'BUN', 'CAN', 'CBM', 'CCM', 'CMS', 'CTN', 'DOZ', 'DRM',
    'GGK', 'GMS', 'GRS', 'GYD', 'KGS', 'KLR', 'KME', 'LTR', 'MLT', 'MTR', 'MTS', 'NOS', 'PAC', 'PCS', 'PRS',
    'QTL', 'ROL', 'SET', 'SQF', 'SQM', 'SQY', 'TBS', 'TGM', 'THD', 'TON', 'TUB', 'UGS', 'UNT', 'YDS', 'OTH',
  };
  const other = {
    'KG': 'KGS', 'GM': 'GMS', 'G': 'GMS', 'PKT': 'PAC', 'PACK': 'PAC', 'L': 'LTR', 'ML': 'MLT', 'M': 'MTR',
    'PC': 'PCS', 'NO': 'NOS', 'PAIR': 'PRS', 'ROLL': 'ROL', 'BOTTLE': 'BTL', 'CARTON': 'CTN', 'QUINTAL': 'QTL',
    'SQFT': 'SQF', 'SQMT': 'SQM', 'CM': 'CMS', 'UNIT': 'UNT', 'DOZEN': 'DOZ', 'TABLET': 'TBS',
  };
  final u = unit.trim().toUpperCase();
  return known.contains(u) ? u : other[u] ?? 'OTH';
}

/// GSTR-3B: the monthly summary and what is to be paid.
class Gstr3b {
  /// 3.1(a), (b), (d); the value alone of 3.1(c) and (e).
  final TaxSum outward = TaxSum(), zeroRated = TaxSum(), reverseCharge = TaxSum();
  Money nilAndExempt = Money.zero, nonGst = Money.zero;

  /// Sales on which the buyer pays the tax. They are in GSTR-1 but not in 3.1(a).
  Money soldUnderReverseCharge = Money.zero;

  /// 3.2: interstate to buyers without a GSTIN, by place of supply.
  final Map<String, TaxSum> interstateUnregistered = {};

  /// Table 4: (A)(3), (A)(5), (B)(1) and (B)(2).
  final TaxSum itcReverseCharge = TaxSum(), itcOther = TaxSum(), itcBlocked = TaxSum(), itcNotClaimed = TaxSum();

  /// Table 5, purchases without tax.
  Money exemptPurchasesInter = Money.zero, exemptPurchasesIntra = Money.zero;

  Gstr3b(GstData data) {
    for (final d in data.live) {
      if (d.invoiceType.isNonPostingDoc) continue;
      final minus = d.invoiceType.isReturnOrNote;
      Money sign(Money m) => minus ? -m : m;
      if (d.isSale) {
        if (!d.gstApplied) continue;
        for (final l in d.items) {
          if (l.taxKind == LineTaxKind.nonGst) {
            nonGst += sign(l.taxableValue);
          } else if (d.supplyKind.isAlwaysInterstate) {
            zeroRated.addLine(l, minus: minus);
          } else if (l.taxKind != LineTaxKind.taxable || l.gstRate.bps == 0) {
            nilAndExempt += sign(l.taxableValue);
          } else if (d.isReverseCharge) {
            soldUnderReverseCharge += sign(l.taxableValue);
          } else {
            outward.addLine(l, minus: minus);
            if (d.isInterstate && d.partyGstin.isEmpty) {
              (interstateUnregistered[d.placeOfSupplyCode] ??= TaxSum()).addLine(l, minus: minus);
            }
          }
        }
      } else {
        for (final l in d.items) {
          if (l.totalTax.isZero) {
            if (d.isInterstate) {
              exemptPurchasesInter += sign(l.taxableValue);
            } else {
              exemptPurchasesIntra += sign(l.taxableValue);
            }
            continue;
          }
          if (d.isReverseCharge) {
            reverseCharge.addLine(l, minus: minus);
            itcReverseCharge.addLine(l, minus: minus);
          } else {
            itcOther.addLine(l, minus: minus);
          }
          if (d.itc == ItcStatus.blocked) itcBlocked.addLine(l, minus: minus);
          if (d.itc == ItcStatus.ineligible) itcNotClaimed.addLine(l, minus: minus);
        }
      }
    }
    for (final e in data.entriesWithoutBill) {
      final sum = TaxSum()..add(e.taxableAmount, e.cgstAmount, e.sgstAmount, e.igstAmount, e.cessAmount);
      if (Gstr1._isSaleEntry(e)) {
        outward.addSum(sum);
        final party = data.parties[e.partyId];
        if (e.isInterstate && (party?.gstin ?? '').isEmpty && (party?.state ?? '').isNotEmpty) {
          (interstateUnregistered[party!.state] ??= TaxSum()).addSum(sum);
        }
      } else {
        itcOther.addSum(sum);
      }
    }
  }

  /// 4(C): the credit that can be used.
  late final TaxSum itc = TaxSum()
    ..addSum(itcReverseCharge)
    ..addSum(itcOther)
    ..addSum(itcBlocked, minus: true)
    ..addSum(itcNotClaimed, minus: true);

  late final GstPayment payment = GstPayment.of(
    cgst: outward.cgst + zeroRated.cgst,
    sgst: outward.sgst + zeroRated.sgst,
    igst: outward.igst + zeroRated.igst,
    cess: outward.cess + zeroRated.cess,
    creditCgst: itc.cgst,
    creditSgst: itc.sgst,
    creditIgst: itc.igst,
    creditCess: itc.cess,
    reverseCharge: reverseCharge.tax,
  );

  Uint8List toExcel() {
    List<Object?> row(String name, TaxSum s) => [name, s.taxable, s.igst, s.cgst, s.sgst, s.cess];
    final p = payment;
    return Xlsx.write({
      '3.1 Sales': [
        ['Kind of supply', 'Taxable value', 'IGST', 'CGST', 'SGST/UTGST', 'Cess'],
        row('(a) Taxable sales', outward),
        row('(b) Exports and SEZ (zero rated)', zeroRated),
        ['(c) Nil rated and exempt', nilAndExempt],
        row('(d) Purchases under reverse charge', reverseCharge),
        ['(e) Outside GST', nonGst],
      ],
      '3.2 Interstate': [
        ['Place of supply', 'Taxable value', 'IGST'],
        for (final e in interstateUnregistered.entries)
          [findIndianStateByCode(e.key)?.displayLabel ?? e.key, e.value.taxable, e.value.igst],
      ],
      '4 Input tax credit': [
        ['Details', 'Taxable value', 'IGST', 'CGST', 'SGST/UTGST', 'Cess'],
        row('(A)(3) Purchases under reverse charge', itcReverseCharge),
        row('(A)(5) All other credit', itcOther),
        row('(B)(1) Blocked, section 17(5)', itcBlocked),
        row('(B)(2) Not claimed', itcNotClaimed),
        row('(C) Net credit', itc),
      ],
      '5 Untaxed purchases': [
        ['Kind', 'Interstate', 'Within the state'],
        ['Nil rated, exempt and composition', exemptPurchasesInter, exemptPurchasesIntra],
      ],
      '6.1 Payment': [
        ['Tax', 'Payable', 'Paid by credit', 'Paid in cash', 'Credit left'],
        for (final t in p.rows) [t.name, t.payable, t.byCredit, t.cash, t.creditLeft],
        ['Reverse charge, always in cash', p.reverseCharge, Money.zero, p.reverseCharge],
        ['To pay in cash', null, null, p.totalCash],
      ],
    });
  }
}

/// Which credit pays which tax, in the order of section 49, 49A and 49B of the CGST Act and rule 88A:
/// IGST credit is used up first, on IGST and then on CGST and SGST as is best for the business. CGST
/// credit pays CGST and then IGST, SGST credit SGST and then IGST, and never each other.
class GstPayment {
  final List<({String name, Money payable, Money byCredit, Money cash, Money creditLeft})> rows;
  final Money reverseCharge;

  const GstPayment._(this.rows, this.reverseCharge);

  Money get totalCash => rows.fold(reverseCharge, (t, r) => t + r.cash);

  static GstPayment of({
    required Money cgst,
    required Money sgst,
    required Money igst,
    required Money cess,
    required Money creditCgst,
    required Money creditSgst,
    required Money creditIgst,
    required Money creditCess,
    Money reverseCharge = Money.zero,
  }) {
    Money positive(Money m) => m.isNegative ? Money.zero : m;
    final due = {'C': positive(cgst), 'S': positive(sgst), 'I': positive(igst), 'X': positive(cess)};
    // More credit notes than sales: the tax comes back as credit.
    final credit = {
      'C': creditCgst + positive(-cgst),
      'S': creditSgst + positive(-sgst),
      'I': creditIgst + positive(-igst),
      'X': creditCess + positive(-cess),
    };
    final payable = Map.of(due);
    void pay(String tax, String from, [Money? atMost]) {
      var part = due[tax]! < credit[from]! ? due[tax]! : positive(credit[from]!);
      if (atMost != null && atMost < part) part = atMost;
      due[tax] = due[tax]! - part;
      credit[from] = credit[from]! - part;
    }

    pay('I', 'I');
    // What their own credit cannot cover comes first, so that the least cash is needed.
    for (final t in ['C', 'S']) {
      pay(t, 'I', positive(due[t]! - positive(credit[t]!)));
    }
    pay('C', 'I');
    pay('S', 'I');
    pay('C', 'C');
    pay('S', 'S');
    pay('I', 'C');
    pay('I', 'S');
    pay('X', 'X');
    return GstPayment._([
      for (final (key, name) in const [('I', 'IGST'), ('C', 'CGST'), ('S', 'SGST/UTGST'), ('X', 'Cess')])
        (
          name: name,
          payable: payable[key]!,
          byCredit: payable[key]! - due[key]!,
          cash: due[key]!,
          creditLeft: credit[key]!,
        ),
    ], positive(reverseCharge));
  }
}

/// CMP-08 for a composition dealer: the quarter's turnover and the tax on it. GSTR-4 is the same for
/// the whole year.
class Cmp08 {
  /// All sales, exempt ones too, less returns.
  Money turnover = Money.zero;
  final TaxSum reverseCharge = TaxSum();
  final RateBps rate;

  Cmp08(GstData data, {required this.rate}) {
    for (final d in data.live) {
      if (d.invoiceType.isNonPostingDoc) continue;
      final minus = d.invoiceType.isReturnOrNote;
      if (d.isSale) {
        turnover += minus ? -d.taxableAmount : d.taxableAmount;
      } else if (d.isReverseCharge) {
        for (final l in d.items) {
          reverseCharge.addLine(l, minus: minus);
        }
      }
    }
    for (final e in data.entriesWithoutBill) {
      if (Gstr1._isSaleEntry(e)) turnover += e.taxableAmount;
    }
  }

  late final GstTaxBreakdown tax =
      (turnover.isNegative ? Money.zero : turnover).calculateGst(gstRateBps: rate.bps, isInterstate: false);
  Money get payable => tax.totalTax + reverseCharge.tax;

  Uint8List toExcel(GstData data) => Xlsx.write({
        'CMP-08': [
          ['Details', 'Value', 'IGST', 'CGST', 'SGST/UTGST', 'Cess'],
          ['Sales, exempt ones too', turnover, null, tax.cgst, tax.sgst],
          [
            'Purchases under reverse charge', reverseCharge.taxable, reverseCharge.igst, reverseCharge.cgst,
            reverseCharge.sgst, reverseCharge.cess,
          ],
          ['To pay', null, reverseCharge.igst, tax.cgst + reverseCharge.cgst, tax.sgst + reverseCharge.sgst, reverseCharge.cess],
        ],
        'Purchases': [
          ['Supplier GSTIN', 'Supplier', 'Bill no.', 'Date', 'Value', 'Taxable value', 'IGST', 'CGST', 'SGST/UTGST', 'Cess'],
          for (final d in data.live)
            if (!d.isSale && !d.invoiceType.isNonPostingDoc)
              [
                d.partyGstin, d.partyName, d.invoiceNo, d.invoiceDate, d.grandTotal, d.taxableAmount,
                d.igstTotal, d.cgstTotal, d.sgstTotal, d.cessTotal,
              ],
        ],
      });
}

/// The months and quarters a return can be made for, newest first.
List<({String label, DateTime from, DateTime to})> returnPeriods(DateTime today, {required bool quarterly}) => [
      for (var i = 0; i < (quarterly ? 8 : 18); i++)
        () {
          final from = quarterly
              ? DateTime(today.year, ((today.month - 1) ~/ 3) * 3 + 1 - 3 * i)
              : DateTime(today.year, today.month - i);
          final to = DateTime(from.year, from.month + (quarterly ? 3 : 1), 0);
          return (
            label: quarterly
                ? '${DateHelpers.monthYear.format(from).split(' ').first} – ${DateHelpers.monthYear.format(to)}'
                : DateHelpers.monthYear.format(from),
            from: from,
            to: to,
          );
        }(),
    ];
