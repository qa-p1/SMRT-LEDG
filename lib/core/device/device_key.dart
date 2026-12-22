import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// The key of a file, kept in the Keychain (iPhone) or Keystore (Android) of this device. Reading it
/// takes a fingerprint, a face or the code of the device, asked for by the system itself.
abstract final class DeviceKey {
  static const _channel = MethodChannel('com.smrtledger/phone_tools');

  static bool get _supported =>
      !kIsWeb && (defaultTargetPlatform == TargetPlatform.iOS || defaultTargetPlatform == TargetPlatform.android);

  /// What the person will use, such as "Face ID". Null when this device has no lock, or cannot do it.
  static Future<String?> kind() async {
    if (!_supported) return null;
    try {
      return await _channel.invokeMethod<String>('deviceLock');
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  /// False when the person closed the window.
  static Future<bool> save(String id, Uint8List key) async {
    try {
      return await _channel.invokeMethod<bool>('saveKey', {'id': id, 'key': key}) ?? false;
    } on PlatformException catch (e) {
      throw DeviceKeyException(e.message ?? 'This device cannot keep the key.');
    }
  }

  /// Null when the person closed the window.
  static Future<Uint8List?> read(String id, {required String reason}) async {
    try {
      return await _channel.invokeMethod<Uint8List>('readKey', {'id': id, 'reason': reason});
    } on PlatformException catch (e) {
      throw DeviceKeyException(e.message ?? 'The key is not on this device any more.');
    }
  }

  static Future<void> delete(String id) async {
    if (!_supported) return;
    try {
      await _channel.invokeMethod<void>('deleteKey', {'id': id});
    } on MissingPluginException {
      return;
    }
  }
}

class DeviceKeyException implements Exception {
  final String message;
  const DeviceKeyException(this.message);
  @override
  String toString() => message;
}
