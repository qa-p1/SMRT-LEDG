import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:cryptography/cryptography.dart';

import '../constants/accounting_constants.dart';

/// Exceptions thrown by the `.smrtledg` binary vault codec.
class VaultCryptoException implements Exception {
  final String message;
  final bool isWrongPassword;
  final bool isInvalidFormat;

  const VaultCryptoException(
    this.message, {
    this.isWrongPassword = false,
    this.isInvalidFormat = false,
  });

  @override
  String toString() => message;
}

/// Active unlocked cryptographic session (holds derived AES-256 key + salt in RAM,
/// NEVER stores the plaintext password). Call [wipe] on vault lock.
class VaultSessionKey {
  final Uint8List _keyBytes;
  final Uint8List salt;
  final int iterations;
  bool _wiped = false;

  VaultSessionKey({
    required Uint8List keyBytes,
    required this.salt,
    required this.iterations,
  }) : _keyBytes = Uint8List.fromList(keyBytes);

  bool get isWiped => _wiped;

  SecretKey get secretKey {
    if (_wiped) {
      throw const VaultCryptoException('Vault session has been locked.');
    }
    return SecretKeyData(_keyBytes);
  }

  /// Short non-sensitive fingerprint of the salt for display in Vault Security info.
  String get keyFingerprint {
    final hex = salt
        .take(6)
        .map((b) => b.toRadixString(16).padLeft(2, '0').toUpperCase())
        .join(':');
    return hex;
  }

  /// Zeroes out sensitive key material in memory.
  void wipe() {
    if (_wiped) return;
    _keyBytes.fillRange(0, _keyBytes.length, 0);
    _wiped = true;
  }
}

/// Parsed unencrypted header metadata of a `.smrtledg` file (authenticated via AES-GCM AAD).
class VaultHeaderInfo {
  final int formatVersion;
  final int kdfAlgorithm;
  final int cipherAlgorithm;
  final int iterations;
  final Uint8List salt;
  final Uint8List nonce;
  final Map<String, dynamic> metadata;

  const VaultHeaderInfo({
    required this.formatVersion,
    required this.kdfAlgorithm,
    required this.cipherAlgorithm,
    required this.iterations,
    required this.salt,
    required this.nonce,
    required this.metadata,
  });

  String get displayName =>
      (metadata['name'] as String?)?.trim().isNotEmpty == true
          ? metadata['name'] as String
          : 'Encrypted SMRT Vault';

  String get encryptionLabel => 'AES-256-GCM · PBKDF2-SHA256 (${iterations ~/ 1000}k)';
}

/// Result of unlocking a `.smrtledg` file.
class DecryptedVaultPayload {
  final Uint8List sqliteBytes;
  final VaultSessionKey sessionKey;
  final VaultHeaderInfo header;

  const DecryptedVaultPayload({
    required this.sqliteBytes,
    required this.sessionKey,
    required this.header,
  });
}

/// SMRT Ledger `.smrtledg` Single-File Encrypted SQLite Container Codec (v1).
///
/// Binary layout (Big-Endian):
/// ```
/// [0..7]     Magic: "SMRTLEDG" (8 bytes)
/// [8..9]     Format Version: uint16 (1)
/// [10]       KDF ID: uint8 (1 = PBKDF2-HMAC-SHA256)
/// [11]       Cipher ID: uint8 (1 = AES-256-GCM)
/// [12..15]   KDF Iterations: uint32 (default 100,000)
/// [16..47]   Salt: 32 random bytes
/// [48..59]   Nonce: 12 random bytes (regenerated fresh on EVERY save)
/// [60..63]   Metadata JSON byte length: uint32
/// [64..64+M] UTF-8 JSON header metadata (minimal display hint, authenticated via AAD)
/// [64+M..N-17] Ciphertext = AES-256-GCM(key, nonce, gzip(sqliteBytes), aad = bytes[0..64+M])
/// [N-16..N-1]  GCM 128-bit Authentication Tag (16 bytes)
/// ```
class SmrtVaultCodec {
  static const int _fixedHeaderLength = 64;
  static const int _saltLength = 32;
  static const int _nonceLength = 12;
  static const int _macLength = 16;
  static const int _kdfPbkdf2Sha256 = 1;
  static const int _cipherAes256Gcm = 1;

  static final List<int> _magicBytes = utf8.encode(kVaultMagic);
  static final List<int> _sqliteMagic = utf8.encode('SQLite format 3\x00');

  static final AesGcm _aesGcm = AesGcm.with256bits();
  static final Random _secureRandom = Random.secure();

  static Uint8List _randomBytes(int length) {
    final out = Uint8List(length);
    for (var i = 0; i < length; i++) {
      out[i] = _secureRandom.nextInt(256);
    }
    return out;
  }

  /// Checks quickly if [bytes] begins with the `SMRTLEDG` container magic header.
  static bool isSmrtVaultBytes(Uint8List bytes) {
    if (bytes.length < _fixedHeaderLength + _macLength) return false;
    for (var i = 0; i < _magicBytes.length; i++) {
      if (bytes[i] != _magicBytes[i]) return false;
    }
    return true;
  }

  /// Parses public authenticated header metadata without decrypting the payload.
  static VaultHeaderInfo inspectHeader(Uint8List fileBytes) {
    if (!isSmrtVaultBytes(fileBytes)) {
      throw const VaultCryptoException(
        'This file is not a valid SMRT Ledger (.smrtledg) vault.',
        isInvalidFormat: true,
      );
    }
    final bd = ByteData.sublistView(fileBytes);
    final version = bd.getUint16(8, Endian.big);
    if (version != kVaultFormatVersion) {
      throw VaultCryptoException(
        'Unsupported vault format version ($version). Please update SMRT Ledger.',
        isInvalidFormat: true,
      );
    }
    final kdfId = bd.getUint8(10);
    final cipherId = bd.getUint8(11);
    final iterations = bd.getUint32(12, Endian.big);
    if (kdfId != _kdfPbkdf2Sha256 || cipherId != _cipherAes256Gcm) {
      throw const VaultCryptoException(
        'Unsupported vault encryption cipher.',
        isInvalidFormat: true,
      );
    }
    final salt = Uint8List.fromList(fileBytes.sublist(16, 16 + _saltLength));
    final nonce = Uint8List.fromList(fileBytes.sublist(48, 48 + _nonceLength));
    final metaLen = bd.getUint32(60, Endian.big);
    final headerEnd = _fixedHeaderLength + metaLen;
    if (metaLen > 16384 || fileBytes.length < headerEnd + _macLength) {
      throw const VaultCryptoException(
        'Vault file header is corrupted or truncated.',
        isInvalidFormat: true,
      );
    }

    Map<String, dynamic> metadata = {};
    if (metaLen > 0) {
      try {
        final decoded = jsonDecode(
          utf8.decode(fileBytes.sublist(_fixedHeaderLength, headerEnd)),
        );
        if (decoded is Map<String, dynamic>) {
          metadata = decoded;
        }
      } catch (_) {
        throw const VaultCryptoException(
          'Vault header metadata is corrupted.',
          isInvalidFormat: true,
        );
      }
    }

    return VaultHeaderInfo(
      formatVersion: version,
      kdfAlgorithm: kdfId,
      cipherAlgorithm: cipherId,
      iterations: iterations,
      salt: salt,
      nonce: nonce,
      metadata: metadata,
    );
  }

  /// Derives a new [VaultSessionKey] from [password] (with fresh 32-byte salt if omitted).
  static Future<VaultSessionKey> deriveKey({
    required String password,
    Uint8List? salt,
    int iterations = kDefaultPbkdf2Iterations,
  }) async {
    if (password.isEmpty) {
      throw const VaultCryptoException(
        'Vault password cannot be empty.',
        isWrongPassword: true,
      );
    }
    final activeSalt = salt ?? _randomBytes(_saltLength);
    final pbkdf2 = Pbkdf2(
      macAlgorithm: Hmac.sha256(),
      iterations: iterations,
      bits: 256,
    );
    final derived = await pbkdf2.deriveKeyFromPassword(
      password: password,
      nonce: activeSalt,
    );
    final keyBytes = Uint8List.fromList(await derived.extractBytes());
    return VaultSessionKey(
      keyBytes: keyBytes,
      salt: Uint8List.fromList(activeSalt),
      iterations: iterations,
    );
  }

  /// Encrypts raw SQLite 3 bytes into a tamper-proof `.smrtledg` binary container.
  static Future<Uint8List> encrypt({
    required Uint8List sqliteBytes,
    required VaultSessionKey sessionKey,
    required String vaultDisplayName,
    int schemaVersion = 1,
  }) async {
    final nonce = _randomBytes(_nonceLength);
    final metaJson = utf8.encode(
      jsonEncode({
        'name': vaultDisplayName,
        'schema': schemaVersion,
        'app': 'SMRT Ledger 0.1.0',
        'updatedAt': DateTime.now().toUtc().toIso8601String(),
      }),
    );

    final header = Uint8List(_fixedHeaderLength + metaJson.length);
    final bd = ByteData.sublistView(header);
    header.setRange(0, 8, _magicBytes);
    bd.setUint16(8, kVaultFormatVersion, Endian.big);
    bd.setUint8(10, _kdfPbkdf2Sha256);
    bd.setUint8(11, _cipherAes256Gcm);
    bd.setUint32(12, sessionKey.iterations, Endian.big);
    header.setRange(16, 48, sessionKey.salt);
    header.setRange(48, 60, nonce);
    bd.setUint32(60, metaJson.length, Endian.big);
    header.setRange(64, 64 + metaJson.length, metaJson);

    // Compress the SQLite database before encrypting so carried files are super compact.
    final compressed = Uint8List.fromList(GZipEncoder().encode(sqliteBytes));

    final secretBox = await _aesGcm.encrypt(
      compressed,
      secretKey: sessionKey.secretKey,
      nonce: nonce,
      aad: header,
    );

    final out = Uint8List(
      header.length + secretBox.cipherText.length + secretBox.mac.bytes.length,
    );
    var offset = 0;
    out.setRange(offset, offset + header.length, header);
    offset += header.length;
    out.setRange(offset, offset + secretBox.cipherText.length, secretBox.cipherText);
    offset += secretBox.cipherText.length;
    out.setRange(offset, offset + secretBox.mac.bytes.length, secretBox.mac.bytes);
    return out;
  }

  /// Decrypts and authenticates a `.smrtledg` container with [password].
  static Future<DecryptedVaultPayload> decrypt({
    required Uint8List fileBytes,
    required String password,
  }) async {
    final headerInfo = inspectHeader(fileBytes);
    final bd = ByteData.sublistView(fileBytes);
    final metaLen = bd.getUint32(60, Endian.big);
    final headerEnd = _fixedHeaderLength + metaLen;
    final macStart = fileBytes.length - _macLength;

    final aadHeader = fileBytes.sublist(0, headerEnd);
    final cipherText = fileBytes.sublist(headerEnd, macStart);
    final macBytes = fileBytes.sublist(macStart);

    final sessionKey = await deriveKey(
      password: password,
      salt: headerInfo.salt,
      iterations: headerInfo.iterations,
    );

    try {
      final secretBox = SecretBox(
        cipherText,
        nonce: headerInfo.nonce,
        mac: Mac(macBytes),
      );
      final compressedPlain = await _aesGcm.decrypt(
        secretBox,
        secretKey: sessionKey.secretKey,
        aad: aadHeader,
      );

      final sqliteBytes = Uint8List.fromList(
        GZipDecoder().decodeBytes(compressedPlain),
      );

      if (sqliteBytes.length >= 16) {
        for (var i = 0; i < _sqliteMagic.length; i++) {
          if (sqliteBytes[i] != _sqliteMagic[i]) {
            sessionKey.wipe();
            throw const VaultCryptoException(
              'Decrypted payload is not a valid SQLite database.',
              isInvalidFormat: true,
            );
          }
        }
      }

      return DecryptedVaultPayload(
        sqliteBytes: sqliteBytes,
        sessionKey: sessionKey,
        header: headerInfo,
      );
    } on SecretBoxAuthenticationError {
      sessionKey.wipe();
      throw const VaultCryptoException(
        'Incorrect vault password or file has been tampered with.',
        isWrongPassword: true,
      );
    } catch (e) {
      if (e is VaultCryptoException) rethrow;
      sessionKey.wipe();
      throw VaultCryptoException(
        'Failed to unlock vault: $e',
        isWrongPassword: true,
      );
    }
  }
}
