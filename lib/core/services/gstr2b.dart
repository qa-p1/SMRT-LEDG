import 'dart:convert';
import 'dart:typed_data';

import '../models/invoice.dart';
import '../models/money.dart';
import 'xlsx.dart';

/// One bill or note that a supplier reported, from the GSTR-2B file of the GST portal.
class Gstr2bLine {
  final String supplierGstin;
  final String supplierName;
  final String docNo;
  final DateTime docDate;

  /// A credit note lowers the credit.
  final bool isCreditNote;
  final Money total, taxable, cgst, sgst, igst, cess;
  final bool itcAvailable;
  final bool reverseCharge;

  const Gstr2bLine({
    required this.supplierGstin,
    this.supplierName = '',
    required this.docNo,
    required this.docDate,
    this.isCreditNote = false,
    this.total = Money.zero,
    required this.taxable,
    this.cgst = Money.zero,
    this.sgst = Money.zero,
    this.igst = Money.zero,
    this.cess = Money.zero,
    this.itcAvailable = true,
    this.reverseCharge = false,
  });

  Money get tax => cgst + sgst + igst + cess;
}

class Gstr2bFile {
  /// MMYYYY, when the file says so.
  final String period;
  final String gstin;
  final List<Gstr2bLine> lines;
  const Gstr2bFile({required this.period, required this.gstin, required this.lines});

  /// Reads the JSON or the Excel file that the portal offers under Returns → GSTR-2B → Download.
  static Gstr2bFile parse(Uint8List bytes) {
    if (bytes.length > 1 && bytes[0] == 0x50 && bytes[1] == 0x4B) return _fromExcel(bytes);
    try {
      return _fromJson(jsonDecode(utf8.decode(bytes)));
    } on FormatException {
      rethrow;
    } catch (_) {
      throw const FormatException('This is not a GSTR-2B file from the GST portal.');
    }
  }

  static Gstr2bFile _fromJson(Object? json) {
    if (json is! Map) throw const FormatException('This is not a GSTR-2B file from the GST portal.');
    final data = json['data'] is Map ? json['data'] as Map : json;
    final docs = data['docdata'] is Map ? data['docdata'] as Map : data;
    final lines = <Gstr2bLine>[];

    Money amount(Object? v) => Money.tryParse('${v ?? 0}') ?? Money.zero;
    void read(String section, String listKey, String noKey) {
      for (final s in (docs[section] as List?) ?? const []) {
        for (final d in ((s as Map)[listKey] as List?) ?? const []) {
          d as Map;
          // Older files give the amounts per rate only.
          Money sum(String key) => d[key] != null
              ? amount(d[key])
              : ((d['items'] as List?) ?? const []).fold(Money.zero, (t, i) => t + amount((i as Map)[key]));
          lines.add(Gstr2bLine(
            supplierGstin: '${s['ctin'] ?? ''}'.trim().toUpperCase(),
            supplierName: '${s['trdnm'] ?? ''}'.trim(),
            docNo: '${d[noKey] ?? ''}'.trim(),
            docDate: _date('${d['dt'] ?? ''}'),
            isCreditNote: listKey == 'nt' && '${d['typ'] ?? 'C'}'.toUpperCase().startsWith('C'),
            total: amount(d['val']),
            taxable: sum('txval'),
            cgst: sum('cgst'),
            sgst: sum('sgst'),
            igst: sum('igst'),
            cess: sum('cess'),
            itcAvailable: '${d['itcavl'] ?? 'Y'}'.toUpperCase() != 'N',
            reverseCharge: '${d['rev'] ?? 'N'}'.toUpperCase() == 'Y',
          ));
        }
      }
    }

    read('b2b', 'inv', 'inum');
    read('cdnr', 'nt', 'ntnum');
    if (lines.isEmpty && docs['b2b'] == null && docs['cdnr'] == null) {
      throw const FormatException('No supplier bills were found. Choose the GSTR-2B file from the GST portal.');
    }
    return Gstr2bFile(period: '${data['rtnprd'] ?? ''}', gstin: '${data['gstin'] ?? ''}', lines: lines);
  }

  static Gstr2bFile _fromExcel(Uint8List bytes) {
    final sheets = Xlsx.read(bytes);
    final lines = <Gstr2bLine>[];
    var known = false;
    for (final e in sheets.entries) {
      final name = e.key.toUpperCase().replaceAll(' ', '');
      if (name != 'B2B' && name != 'B2B-CDNR') continue;
      known = true;
      lines.addAll(_excelLines(e.value, notes: name != 'B2B'));
    }
    if (!known) {
      throw const FormatException('This Excel file has no "B2B" sheet. Choose the GSTR-2B file from the GST portal.');
    }
    return Gstr2bFile(period: '', gstin: '', lines: lines);
  }

  /// The heading of the portal's sheet takes two or three rows, so each column is found by its words.
  static List<Gstr2bLine> _excelLines(List<List<String>> rows, {required bool notes}) {
    final start = rows.indexWhere(
      (r) => r.isNotEmpty && RegExp(r'^\d{2}[A-Z]{5}\d{4}[A-Z][0-9A-Z]{3}$').hasMatch(r.first.trim().toUpperCase()),
    );
    if (start < 0) return const [];
    final heading = <int, String>{};
    for (final r in rows.take(start)) {
      for (final (x, cell) in r.indexed) {
        if (cell.trim().isNotEmpty) heading[x] = '${heading[x] ?? ''} ${cell.toLowerCase()}';
      }
    }
    int column(List<String> words, {List<String> without = const []}) => heading.entries
        .where((h) => words.every(h.value.contains) && !without.any(h.value.contains))
        .fold(-1, (best, h) => best < 0 || h.key < best ? h.key : best);
    final no = column([notes ? 'note number' : 'invoice number']);
    final kind = notes ? column(['note type']) : -1;
    final date = column([notes ? 'note date' : 'invoice date']);
    final value = column([notes ? 'note value' : 'invoice value']);
    final taxable = column(['taxable value']);
    final igst = column(['integrated tax']);
    final cgst = column(['central tax']);
    final sgst = column(['state/ut tax']);
    final cess = column(['cess']);
    final trade = column(['trade']);
    final itc = column(['itc availability']);
    final rcm = column(['reverse charge']);
    if (no < 0 || taxable < 0) {
      throw const FormatException('The columns of this GSTR-2B file were not recognised. Try the JSON file instead.');
    }
    return [
      for (final r in rows.skip(start))
        if (r.length > no && r.first.trim().isNotEmpty && r[no].trim().isNotEmpty)
          () {
            String at(int x) => x >= 0 && x < r.length ? r[x].trim() : '';
            Money amount(int x) => Money.tryParse(at(x)) ?? Money.zero;
            return Gstr2bLine(
              supplierGstin: r.first.trim().toUpperCase(),
              supplierName: at(trade),
              docNo: at(no),
              docDate: _date(at(date)),
              isCreditNote: notes && !at(kind).toLowerCase().contains('debit'),
              total: amount(value),
              taxable: amount(taxable),
              cgst: amount(cgst),
              sgst: amount(sgst),
              igst: amount(igst),
              cess: amount(cess),
              itcAvailable: !at(itc).toLowerCase().startsWith('no'),
              reverseCharge: at(rcm).toLowerCase().startsWith('y'),
            );
          }(),
    ];
  }

  static DateTime _date(String raw) {
    final m = RegExp(r'^(\d{1,2})[-/](\d{1,2})[-/](\d{4})').firstMatch(raw.trim());
    if (m != null) return DateTime(int.parse(m[3]!), int.parse(m[2]!), int.parse(m[1]!));
    return DateTime.tryParse(raw) ?? DateTime(1900);
  }
}

enum MatchKind {
  matched('Matched'),
  different('Amounts differ'),
  onlyIn2b('Not in your books'),
  onlyInBooks('Not reported by the supplier');

  final String label;
  const MatchKind(this.label);
}

class Gstr2bMatch {
  final MatchKind kind;
  final Gstr2bLine? reported;
  final Invoice? booked;
  const Gstr2bMatch(this.kind, this.reported, this.booked);
}

/// Compares what suppliers reported with the purchase bills in the books. Numbers match however they
/// are written ("INV-007" and "inv/7"), and amounts match within ₹1 of tax and value.
///
/// Suppliers often report a bill months late, so [booked] should reach back. Bills from before
/// [missingFrom] are only used to find a match; they are not listed as missing.
List<Gstr2bMatch> match2b(List<Gstr2bLine> reported, List<Invoice> booked, {DateTime? missingFrom}) {
  String key(String gstin, String no, bool credit) {
    final parts = RegExp(r'[A-Z]+|\d+').allMatches(no.toUpperCase()).map((m) {
      final n = m[0]!.replaceFirst(RegExp(r'^0+(?=\d)'), '');
      return n;
    });
    return '$gstin|${parts.join('|')}|$credit';
  }

  final open = <String, List<Invoice>>{};
  for (final b in booked) {
    final credit = b.invoiceType.isReturnOrNote;
    // A supplier's credit note is known here by its own number, or only as our return.
    final no = credit && b.againstNo.isNotEmpty ? b.againstNo : b.invoiceNo;
    (open[key(b.partyGstin, no, credit)] ??= []).add(b);
  }
  bool near(Money a, Money b) => (a - b).abs().paise <= 100;

  final out = <Gstr2bMatch>[];
  for (final r in reported) {
    final same = open[key(r.supplierGstin, r.docNo, r.isCreditNote)];
    if (same == null || same.isEmpty) {
      out.add(Gstr2bMatch(MatchKind.onlyIn2b, r, null));
      continue;
    }
    final b = same.removeAt(0);
    final equal = near(b.taxableAmount, r.taxable) &&
        near(b.igstTotal, r.igst) &&
        near(b.cgstTotal, r.cgst) &&
        near(b.sgstTotal, r.sgst) &&
        near(b.cessTotal, r.cess);
    out.add(Gstr2bMatch(equal ? MatchKind.matched : MatchKind.different, r, b));
  }
  for (final rest in open.values) {
    for (final b in rest) {
      if (missingFrom != null && b.invoiceDate.isBefore(missingFrom)) continue;
      // Nobody reports a purchase without GST, or one from a supplier who is not registered.
      if (b.partyGstin.isEmpty || b.totalTax.isZero) continue;
      out.add(Gstr2bMatch(MatchKind.onlyInBooks, null, b));
    }
  }
  return out..sort((a, b) => a.kind == MatchKind.matched && b.kind != MatchKind.matched
      ? 1
      : b.kind == MatchKind.matched && a.kind != MatchKind.matched
          ? -1
          : a.kind.index.compareTo(b.kind.index));
}
