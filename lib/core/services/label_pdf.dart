import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../models/item.dart';
import 'pdf_export_service.dart';

/// Sheets and rolls of labels sold in India.
enum LabelPaper {
  a4x24('A4 sheet, 24 labels (64 × 34 mm)', 3, 8),
  a4x40('A4 sheet, 40 labels (52 × 29 mm)', 4, 10),
  a4x65('A4 sheet, 65 labels (38 × 21 mm)', 5, 13),
  roll50x25('Label printer, 50 × 25 mm', 1, 1);

  final String label;
  final int across, down;
  const LabelPaper(this.label, this.across, this.down);

  bool get isRoll => this == roll50x25;

  PdfPageFormat get format => isRoll
      ? const PdfPageFormat(50 * PdfPageFormat.mm, 25 * PdfPageFormat.mm)
      : PdfPageFormat.a4.copyWith(marginTop: 0, marginBottom: 0, marginLeft: 0, marginRight: 0);
}

/// Barcodes made by the shop itself, and labels with them.
class LabelPdf {
  /// An EAN-13 number starting with 2. That range is kept free for shops' own codes, so it never
  /// collides with a barcode printed by a maker.
  static String ownBarcode(int number) {
    final body = '2${'$number'.padLeft(11, '0')}';
    var sum = 0;
    for (var i = 0; i < 12; i++) {
      sum += int.parse(body[i]) * (i.isEven ? 1 : 3);
    }
    return '$body${(10 - sum % 10) % 10}';
  }

  static bool isEan13(String code) =>
      RegExp(r'^\d{13}$').hasMatch(code) && _checkDigit(code) == int.parse(code[12]);

  static int _checkDigit(String code) {
    var sum = 0;
    for (var i = 0; i < 12; i++) {
      sum += int.parse(code[i]) * (i.isEven ? 1 : 3);
    }
    return (10 - sum % 10) % 10;
  }

  /// [skip] leaves the first labels of a sheet that was partly used before empty.
  static Future<Uint8List> labels(
    List<({Item item, int copies})> wanted, {
    required LabelPaper paper,
    required String business,
    required String Function(Item) price,
    int skip = 0,
  }) async {
    final doc = pw.Document(theme: await PdfExportService.theme());
    final all = <Item?>[
      if (!paper.isRoll) ...List.filled(skip, null),
      for (final w in wanted) ...List.filled(w.copies, w.item),
    ];
    final perPage = paper.across * paper.down;
    final w = paper.format.width / paper.across, h = paper.format.height / paper.down;
    for (var at = 0; at < all.length; at += perPage) {
      final page = all.skip(at).take(perPage).toList();
      doc.addPage(pw.Page(
        pageFormat: paper.format,
        margin: pw.EdgeInsets.zero,
        build: (_) => pw.Column(
          children: [
            for (var row = 0; row < paper.down; row++)
              pw.Row(
                children: [
                  for (var col = 0; col < paper.across; col++)
                    pw.SizedBox(
                      width: w,
                      height: h,
                      child: switch (row * paper.across + col) {
                        final i when i < page.length && page[i] != null => _label(page[i]!, w, h, business, price(page[i]!)),
                        _ => null,
                      },
                    ),
                ],
              ),
          ],
        ),
      ));
    }
    return doc.save();
  }

  static pw.Widget _label(Item item, double w, double h, String business, String price) {
    final small = h < 70;
    return pw.Padding(
      padding: pw.EdgeInsets.symmetric(horizontal: small ? 7 : 10, vertical: small ? 5 : 7),
      child: pw.Column(
        mainAxisAlignment: pw.MainAxisAlignment.center,
        children: [
          if (!small) pw.Text(business, maxLines: 1, style: const pw.TextStyle(fontSize: 6)),
          pw.Text(
            item.name,
            maxLines: 1,
            overflow: pw.TextOverflow.clip,
            style: pw.TextStyle(fontSize: small ? 6.5 : 8, fontWeight: pw.FontWeight.bold),
          ),
          pw.Expanded(
            child: pw.Padding(
              padding: const pw.EdgeInsets.symmetric(vertical: 2),
              child: pw.BarcodeWidget(
                barcode: isEan13(item.barcode) ? pw.Barcode.ean13() : pw.Barcode.code128(),
                data: item.barcode,
                drawText: true,
                textStyle: pw.TextStyle(fontSize: small ? 5.5 : 7),
              ),
            ),
          ),
          if (price.isNotEmpty)
            pw.Text(price, style: pw.TextStyle(fontSize: small ? 7 : 9, fontWeight: pw.FontWeight.bold)),
        ],
      ),
    );
  }
}
