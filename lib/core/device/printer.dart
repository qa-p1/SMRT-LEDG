import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';

import 'receipt_printer.dart';

/// The print window of the phone or computer, and pictures of the pages for a preview.
///
/// Receipt printers work the same way: their driver (Windows, Mac, Linux) or print service (Android)
/// lists them in the print window.
class Printer {
  /// False when the user closed the print window. Replaceable in tests.
  static Future<bool> Function(Uint8List pdf, {required String name, required PdfPageFormat format})
      show = _show;

  static Future<bool> _show(Uint8List pdf, {required String name, required PdfPageFormat format}) async {
    // A slip has no end, so it is for a receipt printer.
    if (format.height.isInfinite) {
      if (await ReceiptPrinter.chosen() case final printer?) {
        await printer.printPdf(pdf, format);
        return true;
      }
    }
    return Printing.layoutPdf(
      name: name,
      format: format,
      // The page is made for one paper size, so the print window must not ask for another one.
      dynamicLayout: false,
      onLayout: (_) => pdf,
    );
  }

  /// In a browser this would load code from the internet, which this app never does.
  static bool get canPreview => !kIsWeb;

  /// The first pages as PNG pictures. Replaceable in tests.
  static Future<List<Uint8List>> Function(Uint8List pdf) pictures = _pictures;

  static Future<List<Uint8List>> _pictures(Uint8List pdf) async => [
        await for (final page in Printing.raster(pdf, pages: [0], dpi: 144)) await page.toPng(),
      ];
}
