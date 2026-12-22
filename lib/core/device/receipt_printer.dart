import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A receipt printer that this phone prints on directly, over Bluetooth or a USB cable. A computer
/// does not need it: there the printer is set up in the system and is in the print window.
class ReceiptPrinter {
  final String id;
  final String name;

  /// "bluetooth" or "usb".
  final String link;
  final bool cuts;
  final bool opensDrawer;
  const ReceiptPrinter({required this.id, required this.name, required this.link, this.cuts = false, this.opensDrawer = false});

  static const _channel = MethodChannel('com.smrtledger/phone_tools');
  static const _key = 'receipt_printer';

  static bool get isSupported =>
      !kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS);

  /// The one that was chosen on this phone. It belongs to the phone, not to the file.
  static Future<ReceiptPrinter?> chosen() async {
    if (!isSupported) return null;
    final text = (await SharedPreferences.getInstance()).getString(_key);
    if (text == null) return null;
    final m = jsonDecode(text) as Map<String, Object?>;
    return ReceiptPrinter(
      id: '${m['id']}', name: '${m['name']}', link: '${m['link']}', cuts: m['cuts'] == true, opensDrawer: m['opensDrawer'] == true, //
    );
  }

  static Future<void> choose(ReceiptPrinter? p) async {
    final prefs = await SharedPreferences.getInstance();
    p == null
        ? await prefs.remove(_key)
        : await prefs.setString(_key, jsonEncode({'id': p.id, 'name': p.name, 'link': p.link, 'cuts': p.cuts, 'opensDrawer': p.opensDrawer}));
  }

  ReceiptPrinter copyWith({bool? cuts, bool? opensDrawer}) =>
      ReceiptPrinter(id: id, name: name, link: link, cuts: cuts ?? this.cuts, opensDrawer: opensDrawer ?? this.opensDrawer);

  /// Printers paired with this phone, near it, or on its cable.
  static Future<List<ReceiptPrinter>> find() => _call(() async => [
        for (final m in await _channel.invokeListMethod<Map<Object?, Object?>>('findPrinters') ?? const <Map<Object?, Object?>>[])
          ReceiptPrinter(id: '${m['id']}', name: '${m['name']}', link: '${m['link']}'),
      ]);

  /// Prints a slip. [format] is the paper the PDF was made for.
  Future<void> printPdf(Uint8List pdf, PdfPageFormat format) async {
    final dots = format.width > 60 * PdfPageFormat.mm ? 576 : 384;
    final dpi = dots / (format.availableWidth / PdfPageFormat.inch);
    final margin = (format.marginLeft / PdfPageFormat.inch * dpi).round();
    final out = BytesBuilder(copy: false);
    await for (final page in Printing.raster(pdf, dpi: dpi)) {
      out.add(ticket(page.pixels, page.width, page.height, dots: dots, left: margin));
    }
    out.add(ending(cuts: cuts, opensDrawer: opensDrawer));
    await _send(out.takeBytes());
  }

  Future<void> _send(Uint8List bytes) =>
      _call(() => _channel.invokeMethod<void>('printBytes', {'id': id, 'link': link, 'bytes': bytes}));

  static Future<T> _call<T>(Future<T> Function() body) async {
    try {
      return await body();
    } on PlatformException catch (e) {
      throw PrinterException(e.message ?? 'The printer did not answer.');
    } on MissingPluginException {
      throw const PrinterException('This device cannot print directly.');
    }
  }

  /// A picture (RGBA) as the lines of dots that receipt printers understand (ESC/POS, GS v 0). As a
  /// picture, because these printers have no letters for Hindi and most have no rupee sign.
  @visibleForTesting
  static Uint8List ticket(Uint8List rgba, int width, int height, {required int dots, int left = 0}) {
    final row = dots ~/ 8;
    bool isDark(int x, int y) {
      final i = (y * width + x) * 4;
      final a = rgba[i + 3];
      // What is see-through is paper.
      final light = (rgba[i] * 299 + rgba[i + 1] * 587 + rgba[i + 2] * 114) ~/ 1000;
      return light * a + 255 * (255 - a) < 160 * 255;
    }

    final bits = Uint8List(row * height);
    var last = -1;
    for (var y = 0; y < height; y++) {
      for (var x = 0; x < math.min(dots, width - left); x++) {
        if (!isDark(x + left, y)) continue;
        bits[y * row + (x >> 3)] |= 0x80 >> (x & 7);
        last = y;
      }
    }
    final out = BytesBuilder(copy: false)..add(const [0x1b, 0x40]);
    // In short bands, since a cheap printer cannot hold a long bill.
    for (var from = 0; from <= last; from += 128) {
      final lines = math.min(128, last + 1 - from);
      out
        ..add([0x1d, 0x76, 0x30, 0, row & 0xff, row >> 8, lines & 0xff, lines >> 8])
        ..add(Uint8List.sublistView(bits, from * row, (from + lines) * row));
    }
    return out.takeBytes();
  }

  @visibleForTesting
  static List<int> ending({required bool cuts, required bool opensDrawer}) => [
        0x1b, 0x64, 4, // four empty lines, to tear it off
        if (cuts) ...const [0x1d, 0x56, 0x42, 0],
        if (opensDrawer) ...const [0x1b, 0x70, 0, 25, 250],
      ];
}

class PrinterException implements Exception {
  final String message;
  const PrinterException(this.message);
  @override
  String toString() => message;
}
