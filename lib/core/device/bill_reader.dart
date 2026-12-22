import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../services/bill_text.dart';

/// Reads the text on a photo of a bill with what the device itself offers: Vision on Apple devices and
/// ML Kit on Android. The photo stays on the device.
class BillReader {
  static const _channel = MethodChannel('com.smrtledger/phone_tools');

  static bool get supported =>
      !kIsWeb &&
      const {TargetPlatform.iOS, TargetPlatform.macOS, TargetPlatform.android}.contains(defaultTargetPlatform);

  /// Replaceable in tests.
  static Future<List<TextPiece>> Function(Uint8List photo) pieces = _pieces;

  static Future<List<TextPiece>> _pieces(Uint8List photo) async {
    final found = await _channel.invokeListMethod<Map<Object?, Object?>>('readText', {'bytes': photo});
    double n(Object? v) => (v! as num).toDouble();
    return [
      for (final p in found ?? const <Map<Object?, Object?>>[])
        TextPiece('${p['text']}', left: n(p['left']), top: n(p['top']), right: n(p['right']), bottom: n(p['bottom'])),
    ];
  }

  /// Null when this device cannot read photos, or could not read this one. The bill is then typed in.
  static Future<BillText?> read(Uint8List photo, {String ownGstin = ''}) async {
    if (!supported) return null;
    try {
      return BillText.read(await pieces(photo), today: DateTime.now(), ownGstin: ownGstin);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }
}
