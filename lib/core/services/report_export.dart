import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../models/business_profile.dart';
import '../models/money.dart';
import '../models/report_table.dart';
import '../utils/date_helpers.dart';
import 'csv.dart';
import 'pdf_export_service.dart';
import 'xlsx.dart';

/// A [ReportTable] as a file.
class ReportExport {
  static Object? _raw(Object? v) => switch (v) {
        final Money m => m.toInputString(),
        final QtyMilli q => q.format(),
        final RateBps r => r.format(showPercentSign: false),
        final DateTime d => DateHelpers.isoDate.format(d),
        _ => v,
      };

  static Uint8List csv(ReportTable t) => Csv.write([
        [for (final c in t.columns) c.title],
        for (final r in [...t.rows, ?t.totals]) [for (final v in r) _raw(v)],
      ]);

  static Object? _excel(Object? v) => switch (v) {
        final QtyMilli q => num.parse(q.format()),
        final RateBps r => num.parse(r.format(showPercentSign: false)),
        _ => v,
      };

  static Uint8List excel(ReportTable t) => Xlsx.write({
        t.title: [
          [for (final c in t.columns) c.title],
          for (final r in [...t.rows, ?t.totals]) [for (final v in r) _excel(v)],
        ],
      });

  static Future<Uint8List> pdf(ReportTable t, BusinessProfile business) async {
    final doc = pw.Document(theme: await PdfExportService.theme());
    final wide = t.columns.length > 6;
    final muted = PdfColor.fromHex('#5A6562');
    final border = PdfColor.fromHex('#DCDAD0');
    final size = t.columns.length > 9 ? 7.0 : 8.5;
    String text(Object? v) => ReportTable.text(
          v,
          money: (m) => m.format(symbol: '', indianGrouping: business.indianNumbering),
        );
    pw.Widget cell(String s, {required bool right, bool bold = false}) => pw.Padding(
          padding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 3.5),
          child: pw.Text(
            s,
            textAlign: right ? pw.TextAlign.right : pw.TextAlign.left,
            style: pw.TextStyle(fontSize: size, fontWeight: bold ? pw.FontWeight.bold : null),
          ),
        );
    pw.TableRow row(List<Object?> values, {bool bold = false, String? fill}) => pw.TableRow(
          decoration: fill == null ? null : pw.BoxDecoration(color: PdfColor.fromHex(fill)),
          children: [
            for (final (i, v) in values.indexed) cell(text(v), right: t.columns[i].isNumber, bold: bold),
          ],
        );
    doc.addPage(pw.MultiPage(
      pageFormat: wide ? PdfPageFormat.a4.landscape : PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(28),
      maxPages: 2000,
      footer: (c) => pw.Container(
        padding: const pw.EdgeInsets.only(top: 8),
        child: pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Text(
              '${business.businessName} · made on ${DateHelpers.dateTime.format(DateTime.now())}',
              style: pw.TextStyle(fontSize: 7.5, color: muted),
            ),
            pw.Text('Page ${c.pageNumber} of ${c.pagesCount}', style: pw.TextStyle(fontSize: 7.5, color: muted)),
          ],
        ),
      ),
      build: (_) => [
        pw.Text(business.businessName, style: pw.TextStyle(fontSize: 10, color: muted)),
        pw.Text(
          t.title,
          style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold, color: PdfColor.fromHex('#0F3D3E')),
        ),
        if (t.about.isNotEmpty) pw.Text(t.about, style: pw.TextStyle(fontSize: 9, color: muted)),
        pw.SizedBox(height: 10),
        pw.Table(
          border: pw.TableBorder(
            horizontalInside: pw.BorderSide(color: border, width: 0.5),
            top: pw.BorderSide(color: border, width: 0.5),
            bottom: pw.BorderSide(color: border, width: 0.5),
          ),
          columnWidths: {for (final (i, c) in t.columns.indexed) i: pw.FlexColumnWidth(c.flex)},
          children: [
            pw.TableRow(
              repeat: true,
              decoration: pw.BoxDecoration(color: PdfColor.fromHex('#F6F5F1')),
              children: [for (final c in t.columns) cell(c.title, right: c.isNumber, bold: true)],
            ),
            for (final (i, r) in t.rows.indexed) row(r, bold: t.bold.contains(i)),
            if (t.totals != null) row(t.totals!, bold: true, fill: '#F6F5F1'),
          ],
        ),
      ],
    ));
    return doc.save();
  }
}
