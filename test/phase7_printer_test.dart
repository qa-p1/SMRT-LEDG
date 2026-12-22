import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:smrt_ledger/core/device/receipt_printer.dart';

void main() {
  test('a picture becomes lines of dots, in short bands, without the empty end', () {
    const w = 20, h = 300;
    final rgba = Uint8List(w * h * 4)..fillRange(0, w * h * 4, 255);
    void black(int x, int y) => rgba.setRange((y * w + x) * 4, (y * w + x) * 4 + 3, const [0, 0, 0]);
    black(2, 0);
    black(11, 0);
    black(3, 129);
    final out = ReceiptPrinter.ticket(rgba, w, h, dots: 16, left: 2);
    expect(out.sublist(0, 2), [0x1b, 0x40]);
    expect(out.sublist(2, 10), [0x1d, 0x76, 0x30, 0, 2, 0, 128, 0]);
    expect(out.sublist(10, 14), [0x80, 0x40, 0, 0]);
    final second = 10 + 128 * 2;
    expect(out.sublist(second, second + 8), [0x1d, 0x76, 0x30, 0, 2, 0, 2, 0]);
    expect(out.sublist(second + 8), [0, 0, 0x40, 0], reason: 'the 170 empty lines below are left out');
  });

  test('light grey and what is see-through stay white', () {
    final rgba = Uint8List.fromList([200, 200, 200, 255, 0, 0, 0, 0, 90, 90, 90, 255, 0, 0, 0, 255, ...List.filled(16, 255)]);
    expect(ReceiptPrinter.ticket(rgba, 8, 1, dots: 8).last, 0x30);
  });

  test('cutting and the drawer are only for printers that have them', () {
    expect(ReceiptPrinter.ending(cuts: false, opensDrawer: false), [0x1b, 0x64, 4]);
    expect(ReceiptPrinter.ending(cuts: true, opensDrawer: true), containsAllInOrder([0x1d, 0x56, 0x1b, 0x70]));
  });

  test('the phone remembers its printer, and an error says what is wrong', () async {
    final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
    SharedPreferences.setMockInitialValues({});
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    const channel = MethodChannel('com.smrtledger/phone_tools');
    messenger.setMockMethodCallHandler(channel, (call) async => [{'id': 'AA:BB', 'name': 'POS-58', 'link': 'bluetooth'}]);
    final found = (await ReceiptPrinter.find()).single;
    await ReceiptPrinter.choose(found.copyWith(cuts: true));
    final kept = (await ReceiptPrinter.chosen())!;
    expect((kept.id, kept.name, kept.link, kept.cuts, kept.opensDrawer), ('AA:BB', 'POS-58', 'bluetooth', true, false));
    await ReceiptPrinter.choose(null);
    expect(await ReceiptPrinter.chosen(), isNull);

    messenger.setMockMethodCallHandler(channel, (_) => throw PlatformException(code: 'PRINTER', message: 'Bluetooth is off.'));
    await expectLater(ReceiptPrinter.find(), throwsA(isA<PrinterException>().having((e) => '$e', 'text', 'Bluetooth is off.')));
  });
}
