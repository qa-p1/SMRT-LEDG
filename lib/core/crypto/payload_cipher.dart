import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'background_io.dart' if (dart.library.js_interop) 'background_web.dart';

/// Packs and encrypts the contents of a file, and the other way round, without holding up the screen.
///
/// Phones and Macs have AES in the processor, which a large file needs: the same work in Dart takes
/// seconds. The app uses the system's AES only after it gave the right answer to a small question, and
/// does the work itself, beside the screen, everywhere else.
class PayloadCipher {
  static const _channel = MethodChannel('com.smrtledger/phone_tools');
  static const macLength = 16;
  static final AesGcm _aes = AesGcm.with256bits();

  static Future<bool>? _systemWorks;

  @visibleForTesting
  static void askSystemAgain() => _systemWorks = null;

  /// The result is the encrypted bytes followed by the 16 bytes that prove nobody changed them.
  static Future<Uint8List> seal(Uint8List plain, {required Uint8List key, required Uint8List nonce, required Uint8List aad}) async {
    if (await _hasSystemAes()) {
      final packed = await inBackground(() async => gzipBytes(plain));
      try {
        return await _ask('aesSeal', packed, key, nonce, aad);
      } on PlatformException {
        // Too little memory for the copy, for example. The app's own way needs less.
      }
    }
    return inBackground(() async => _seal(gzipBytes(plain), key, nonce, aad));
  }

  /// Throws [SecretBoxAuthenticationError] if the key is wrong or the bytes were changed.
  static Future<Uint8List> open(Uint8List sealed, {required Uint8List key, required Uint8List nonce, required Uint8List aad}) async {
    if (await _hasSystemAes()) {
      try {
        final packed = await _ask('aesOpen', sealed, key, nonce, aad);
        return await inBackground(() async => gunzipBytes(packed));
      } on PlatformException {
        // The app's own way says whether the file is damaged.
      }
    }
    return inBackground(() async => gunzipBytes(await _open(sealed, key, nonce, aad)));
  }

  static Future<Uint8List> _seal(Uint8List bytes, Uint8List key, Uint8List nonce, Uint8List aad) async {
    final box = await _aes.encrypt(bytes, secretKey: SecretKeyData(key), nonce: nonce, aad: aad);
    return Uint8List(box.cipherText.length + macLength)
      ..setAll(0, box.cipherText)
      ..setAll(box.cipherText.length, box.mac.bytes);
  }

  static Future<List<int>> _open(Uint8List sealed, Uint8List key, Uint8List nonce, Uint8List aad) {
    final end = sealed.length - macLength;
    return _aes.decrypt(
      SecretBox(Uint8List.sublistView(sealed, 0, end), nonce: nonce, mac: Mac(sealed.sublist(end))),
      secretKey: SecretKeyData(key),
      aad: aad,
    );
  }

  static Future<Uint8List> _ask(String method, Uint8List bytes, Uint8List key, Uint8List nonce, Uint8List aad) async {
    final answer = await _channel.invokeMethod<Uint8List>(method, {'bytes': bytes, 'key': key, 'nonce': nonce, 'aad': aad});
    if (answer == null) throw PlatformException(code: 'AES', message: 'No answer');
    return answer;
  }

  static Future<bool> _hasSystemAes() {
    final possible = !kIsWeb &&
        const {TargetPlatform.iOS, TargetPlatform.android, TargetPlatform.macOS}.contains(defaultTargetPlatform);
    return possible ? _systemWorks ??= _trySystem() : Future.value(false);
  }

  static Future<bool> _trySystem() async {
    Uint8List bytes(int n, int from) => Uint8List.fromList([for (var i = 0; i < n; i++) (from + i * 7) & 255]);
    final key = bytes(32, 3), nonce = bytes(12, 5), aad = bytes(20, 9), plain = bytes(1000, 1);
    try {
      final right = await _seal(plain, key, nonce, aad);
      if (!listEquals(await _ask('aesSeal', plain, key, nonce, aad), right)) return false;
      if (!listEquals(await _ask('aesOpen', right, key, nonce, aad), plain)) return false;
      right[10] ^= 1;
      try {
        await _ask('aesOpen', right, key, nonce, aad);
        return false; // It must refuse bytes that were changed.
      } on PlatformException {
        return true;
      }
    } on Exception {
      return false;
    }
  }
}
