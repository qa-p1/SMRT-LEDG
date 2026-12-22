import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:cryptography/cryptography.dart';

import '../constants/accounting_constants.dart';
import 'recovery_key.dart';

/// Exceptions thrown by the `.smrtledg` binary vault codec.
class VaultCryptoException implements Exception {
  final String message;
  final bool isWrongPassword;
  final bool isInvalidFormat;
  final bool isNewerVersion;
  final bool isTruncated;

  const VaultCryptoException(
    this.message, {
    this.isWrongPassword = false,
    this.isInvalidFormat = false,
    this.isNewerVersion = false,
    this.isTruncated = false,
  });

  @override
  String toString() => message;
}

/// KDF parameters stored in the `.smrtledg` v2 plaintext header.
///
/// Default calibrated on x86_64 Dart AOT (~744 ms) and mid-range mobile (~0.9–1.2 s),
/// well above OWASP minimum of 19 MiB / t=2 / p=1.
class Argon2Params {
  final int memoryKiB;
  final int iterations;
  final int parallelism;

  const Argon2Params({
    this.memoryKiB = 32768, // 32 MiB
    this.iterations = 3,
    this.parallelism = 1,
  });

  /// Fast preset strictly for unit/integration tests.
  static const Argon2Params testFast = Argon2Params(
    memoryKiB: 1024,
    iterations: 1,
    parallelism: 1,
  );

  String get displayLabel =>
      'Argon2id (${memoryKiB ~/ 1024} MiB · t=$iterations · p=$parallelism)';
}

/// Encrypted envelope metadata stored INSIDE the AES-256-GCM payload of v2 files.
/// Never leaked in the plaintext file header!
class VaultEncryptedMetadata {
  final String businessName;
  final int schemaVersion;
  final String appVersion;
  final int revision;
  final String lastSavedDevice;
  final DateTime lastSavedAt;
  final DateTime createdAt;

  const VaultEncryptedMetadata({
    required this.businessName,
    required this.schemaVersion,
    required this.appVersion,
    required this.revision,
    required this.lastSavedDevice,
    required this.lastSavedAt,
    required this.createdAt,
  });

  VaultEncryptedMetadata copyWith({
    String? businessName,
    int? schemaVersion,
    String? appVersion,
    int? revision,
    String? lastSavedDevice,
    DateTime? lastSavedAt,
  }) {
    return VaultEncryptedMetadata(
      businessName: businessName ?? this.businessName,
      schemaVersion: schemaVersion ?? this.schemaVersion,
      appVersion: appVersion ?? this.appVersion,
      revision: revision ?? this.revision,
      lastSavedDevice: lastSavedDevice ?? this.lastSavedDevice,
      lastSavedAt: lastSavedAt ?? this.lastSavedAt,
      createdAt: createdAt,
    );
  }

  Map<String, dynamic> toJson() => {
        'businessName': businessName,
        'schemaVersion': schemaVersion,
        'appVersion': appVersion,
        'revision': revision,
        'lastSavedDevice': lastSavedDevice,
        'lastSavedAt': lastSavedAt.toUtc().toIso8601String(),
        'createdAt': createdAt.toUtc().toIso8601String(),
      };

  factory VaultEncryptedMetadata.fromJson(Map<String, dynamic> json) {
    final now = DateTime.now().toUtc();
    return VaultEncryptedMetadata(
      businessName: (json['businessName'] as String?) ?? 'Encrypted Vault',
      schemaVersion: (json['schemaVersion'] as num?)?.toInt() ?? 2,
      appVersion: (json['appVersion'] as String?) ?? '0.2.0',
      revision: (json['revision'] as num?)?.toInt() ?? 1,
      lastSavedDevice: (json['lastSavedDevice'] as String?) ?? 'Unknown Device',
      lastSavedAt: DateTime.tryParse((json['lastSavedAt'] as String?) ?? '') ?? now,
      createdAt: DateTime.tryParse((json['createdAt'] as String?) ?? '') ?? now,
    );
  }
}

/// One wrapped key slot inside a v2 `.smrtledg` header (96 bytes fixed).
class VaultKeySlot {
  static const int slotTypePassword = 1;
  static const int slotTypeRecovery = 2;
  static const int byteLength = 96;

  final int slotType;
  final Uint8List salt; // 32 bytes
  final Uint8List wrapNonce; // 12 bytes
  final Uint8List wrappedDek; // 32 bytes ciphertext
  final Uint8List wrapMac; // 16 bytes GCM tag

  const VaultKeySlot({
    required this.slotType,
    required this.salt,
    required this.wrapNonce,
    required this.wrappedDek,
    required this.wrapMac,
  });

  Uint8List toBytes() {
    final out = Uint8List(byteLength);
    out[0] = slotType;
    out.setRange(4, 36, salt);
    out.setRange(36, 48, wrapNonce);
    out.setRange(48, 80, wrappedDek);
    out.setRange(80, 96, wrapMac);
    return out;
  }

  factory VaultKeySlot.fromBytes(Uint8List bytes, int offset) {
    return VaultKeySlot(
      slotType: bytes[offset],
      salt: Uint8List.fromList(bytes.sublist(offset + 4, offset + 36)),
      wrapNonce: Uint8List.fromList(bytes.sublist(offset + 36, offset + 48)),
      wrappedDek: Uint8List.fromList(bytes.sublist(offset + 48, offset + 80)),
      wrapMac: Uint8List.fromList(bytes.sublist(offset + 80, offset + 96)),
    );
  }
}

/// Active unlocked cryptographic session holding the 256-bit random Data Encryption Key (DEK)
/// and current key-wrapping slots in RAM. NEVER stores plaintext passwords.
class VaultSessionKey {
  final Uint8List _dekBytes; // 32 bytes random DEK
  final Uint8List fileId; // 16 bytes random File ID
  final Argon2Params kdfParams;
  final List<VaultKeySlot> keySlots;
  final int formatVersion;
  bool _wiped = false;

  VaultSessionKey({
    required Uint8List dekBytes,
    required this.fileId,
    required this.kdfParams,
    required this.keySlots,
    this.formatVersion = 2,
  }) : _dekBytes = Uint8List.fromList(dekBytes);

  bool get isWiped => _wiped;
  bool get hasRecoverySlot =>
      keySlots.any((s) => s.slotType == VaultKeySlot.slotTypeRecovery);

  SecretKey get dekSecretKey {
    if (_wiped) {
      throw const VaultCryptoException('File session has been locked.');
    }
    return SecretKeyData(_dekBytes);
  }

  Uint8List extractRawDekCopy() {
    if (_wiped) {
      throw const VaultCryptoException('File session has been locked.');
    }
    return Uint8List.fromList(_dekBytes);
  }

  String get fileIdHex => fileId
      .map((b) => b.toRadixString(16).padLeft(2, '0').toUpperCase())
      .join();

  String get keyFingerprint => fileId
      .take(6)
      .map((b) => b.toRadixString(16).padLeft(2, '0').toUpperCase())
      .join(':');

  String get encryptionLabel => 'AES-256-GCM · ${kdfParams.displayLabel}';

  /// Zeroes out sensitive DEK material in RAM on lock.
  void wipe() {
    if (_wiped) return;
    _dekBytes.fillRange(0, _dekBytes.length, 0);
    _wiped = true;
  }
}

/// Public header inspection result. For v2 files, contains ZERO business metadata!
class VaultHeaderInfo {
  final int formatVersion;
  final int kdfAlgorithm;
  final int cipherAlgorithm;
  final Argon2Params? argon2Params;
  final int? legacyPbkdf2Iterations;
  final Uint8List? fileId;
  final int slotCount;
  final bool hasRecoverySlot;
  /// Only populated for legacy v1 files (null for zero-leak v2 files).
  final String? legacyDisplayName;

  const VaultHeaderInfo({
    required this.formatVersion,
    required this.kdfAlgorithm,
    required this.cipherAlgorithm,
    this.argon2Params,
    this.legacyPbkdf2Iterations,
    this.fileId,
    this.slotCount = 1,
    this.hasRecoverySlot = false,
    this.legacyDisplayName,
  });

  bool get isLegacyV1 => formatVersion == 1;

  String get encryptionLabel {
    if (formatVersion == 2 && argon2Params != null) {
      return 'v2 · AES-256-GCM · ${argon2Params!.displayLabel}';
    }
    final iters = (legacyPbkdf2Iterations ?? 100000) ~/ 1000;
    return 'v1 (Legacy) · AES-256-GCM · PBKDF2-SHA256 (${iters}k)';
  }
}

/// Result of decrypting either a v2 or legacy v1 `.smrtledg` vault.
class DecryptedVaultPayload {
  final Uint8List sqliteBytes;
  final VaultSessionKey sessionKey;
  final VaultHeaderInfo header;
  final VaultEncryptedMetadata metadata;
  final bool unlockedWithRecoveryKey;

  const DecryptedVaultPayload({
    required this.sqliteBytes,
    required this.sessionKey,
    required this.header,
    required this.metadata,
    this.unlockedWithRecoveryKey = false,
  });

  bool get needsFormatUpgrade => header.isLegacyV1;
}

/// SMRT Ledger `.smrtledg` Single-File Encrypted SQLite Container Codec (v2 + legacy v1).
///
/// ## Format v2 Binary Specification (Big-Endian)
/// - `[0..7]`   Magic: `"SMRTLEDG"` (8 bytes)
/// - `[8..9]`   Format Version: `uint16` = `2`
/// - `[10]`     KDF ID: `uint8` = `2` (Argon2id)
/// - `[11]`     Cipher ID: `uint8` = `1` (AES-256-GCM)
/// - `[12..15]` Argon2id memory KiB (`uint32`)
/// - `[16..17]` Argon2id iterations `t` (`uint16`)
/// - `[18..19]` Argon2id parallelism `p` (`uint16`)
/// - `[20..35]` Random opaque 16-byte File ID (zero business metadata leaked)
/// - `[36..47]` Payload Nonce (12 random bytes, fresh on every payload save)
/// - `[48]`     Key Slot Count (`1` = Password, `2` = Password + Recovery Key)
/// - `[49..51]` Reserved (`0x00`)
/// - `[52 .. 52 + slotCount*96)` Key Slots (96 bytes each: type, salt[32], nonce[12], wrappedDEK[32], tag[16])
/// - `[P .. N-16)` AES-256-GCM encrypted GZip(Envelope `"SMV2"` + encrypted JSON metadata + raw SQLite 3 bytes)
/// - `[N-16 .. N)` Payload 128-bit GCM auth tag (AAD = `[0..48)` fixed header!)
///
/// Because key slots are authenticated individually against `[0..36)` and the payload is
/// authenticated against `[0..48)`, rotating the master password or recovery key ONLY re-wraps
/// the 32-byte DEK slot without re-encrypting the SQLite payload bytes!
class SmrtVaultCodec {
  static const int currentFormatVersion = 2;
  static const int _v1FixedHeaderLen = 64;
  static const int _v2FixedHeaderLen = 52;
  static const int _v2PayloadAadLen = 48;
  static const int _v2SlotAadPrefixLen = 36;
  static const int _saltLen = 32;
  static const int _nonceLen = 12;
  static const int _macLen = 16;

  static const int _kdfPbkdf2Sha256 = 1;
  static const int _kdfArgon2id = 2;
  static const int _cipherAes256Gcm = 1;

  static final List<int> _magicBytes = utf8.encode(kVaultMagic);
  static final List<int> _envelopeMagic = utf8.encode('SMV2');
  static final List<int> _sqliteMagic = utf8.encode('SQLite format 3\x00');

  static final AesGcm _aesGcm = AesGcm.with256bits();
  static final Random _rng = Random.secure();

  static Uint8List _randomBytes(int length) {
    final out = Uint8List(length);
    for (var i = 0; i < length; i++) {
      out[i] = _rng.nextInt(256);
    }
    return out;
  }

  static bool isSmrtVaultBytes(Uint8List bytes) {
    if (bytes.length < 16) return false;
    for (var i = 0; i < _magicBytes.length; i++) {
      if (bytes[i] != _magicBytes[i]) return false;
    }
    return true;
  }

  /// Inspects header without decrypting. Throws clear, non-crashing exceptions for
  /// invalid files, truncated files, or files from newer app versions (§5 #16).
  static VaultHeaderInfo inspectHeader(Uint8List fileBytes) {
    if (fileBytes.length < 16) {
      throw const VaultCryptoException(
        'This file is truncated or too small to be a SMRT Ledger file.',
        isTruncated: true,
        isInvalidFormat: true,
      );
    }
    if (!isSmrtVaultBytes(fileBytes)) {
      throw const VaultCryptoException(
        'This file is not a valid SMRT Ledger (.smrtledg) file.',
        isInvalidFormat: true,
      );
    }

    final bd = ByteData.sublistView(fileBytes);
    final version = bd.getUint16(8, Endian.big);

    if (version > currentFormatVersion) {
      throw VaultCryptoException(
        'This file uses format v$version, which requires a newer version of SMRT Ledger. Please update the app.',
        isNewerVersion: true,
        isInvalidFormat: true,
      );
    }

    if (version == 1) {
      return _inspectV1Header(fileBytes);
    }
    if (version == 2) {
      return _inspectV2Header(fileBytes);
    }

    throw VaultCryptoException(
      'Unsupported file format version ($version).',
      isInvalidFormat: true,
    );
  }

  static VaultHeaderInfo _inspectV1Header(Uint8List fileBytes) {
    if (fileBytes.length < _v1FixedHeaderLen + _macLen) {
      throw const VaultCryptoException(
        'Legacy v1 file is truncated or incomplete.',
        isTruncated: true,
        isInvalidFormat: true,
      );
    }
    final bd = ByteData.sublistView(fileBytes);
    final kdfId = bd.getUint8(10);
    final cipherId = bd.getUint8(11);
    final iterations = bd.getUint32(12, Endian.big);
    if (kdfId != _kdfPbkdf2Sha256 || cipherId != _cipherAes256Gcm) {
      throw const VaultCryptoException(
        'Unsupported legacy encryption parameters.',
        isInvalidFormat: true,
      );
    }
    final metaLen = bd.getUint32(60, Endian.big);
    final headerEnd = _v1FixedHeaderLen + metaLen;
    if (metaLen > 16384 || fileBytes.length < headerEnd + _macLen + 1) {
      throw const VaultCryptoException(
        'Legacy v1 file is truncated or corrupted.',
        isTruncated: true,
        isInvalidFormat: true,
      );
    }
    String? legacyName;
    if (metaLen > 0) {
      try {
        final decoded = jsonDecode(
          utf8.decode(fileBytes.sublist(_v1FixedHeaderLen, headerEnd)),
        );
        if (decoded is Map<String, dynamic>) {
          legacyName = decoded['name'] as String?;
        }
      } catch (_) {
        throw const VaultCryptoException(
          'Legacy file header metadata is corrupted.',
          isInvalidFormat: true,
        );
      }
    }
    return VaultHeaderInfo(
      formatVersion: 1,
      kdfAlgorithm: kdfId,
      cipherAlgorithm: cipherId,
      legacyPbkdf2Iterations: iterations,
      legacyDisplayName: legacyName,
    );
  }

  static VaultHeaderInfo _inspectV2Header(Uint8List fileBytes) {
    if (fileBytes.length < _v2FixedHeaderLen + VaultKeySlot.byteLength + _macLen) {
      throw const VaultCryptoException(
        'File is truncated or incomplete.',
        isTruncated: true,
        isInvalidFormat: true,
      );
    }
    final bd = ByteData.sublistView(fileBytes);
    final kdfId = bd.getUint8(10);
    final cipherId = bd.getUint8(11);
    if (kdfId != _kdfArgon2id || cipherId != _cipherAes256Gcm) {
      throw const VaultCryptoException(
        'Unsupported v2 encryption parameters.',
        isInvalidFormat: true,
      );
    }
    final memKiB = bd.getUint32(12, Endian.big);
    final iters = bd.getUint16(16, Endian.big);
    final parallel = bd.getUint16(18, Endian.big);
    final fileId = Uint8List.fromList(fileBytes.sublist(20, 36));
    final slotCount = bd.getUint8(48);
    if (slotCount < 1 || slotCount > 4) {
      throw const VaultCryptoException(
        'File key slot table is invalid.',
        isInvalidFormat: true,
      );
    }
    final payloadOffset = _v2FixedHeaderLen + slotCount * VaultKeySlot.byteLength;
    if (fileBytes.length < payloadOffset + _macLen + 1) {
      throw const VaultCryptoException(
        'File payload is truncated or incomplete.',
        isTruncated: true,
        isInvalidFormat: true,
      );
    }

    var hasRecovery = false;
    for (var i = 0; i < slotCount; i++) {
      final slot = VaultKeySlot.fromBytes(
        fileBytes,
        _v2FixedHeaderLen + i * VaultKeySlot.byteLength,
      );
      if (slot.slotType == VaultKeySlot.slotTypeRecovery) {
        hasRecovery = true;
      }
    }

    return VaultHeaderInfo(
      formatVersion: 2,
      kdfAlgorithm: kdfId,
      cipherAlgorithm: cipherId,
      argon2Params: Argon2Params(
        memoryKiB: memKiB,
        iterations: iters,
        parallelism: parallel,
      ),
      fileId: fileId,
      slotCount: slotCount,
      hasRecoverySlot: hasRecovery,
    );
  }

  /// Derives a 256-bit wrapping key (KEK) from a secret string using Argon2id.
  static Future<SecretKey> _deriveArgon2Kek({
    required String secret,
    required Uint8List salt,
    required Argon2Params params,
  }) async {
    final kdf = Argon2id(
      memory: params.memoryKiB,
      iterations: params.iterations,
      parallelism: params.parallelism,
      hashLength: 32,
    );
    return kdf.deriveKeyFromPassword(password: secret, nonce: salt);
  }

  static Uint8List _buildV2FixedHeaderPrefix({
    required Argon2Params params,
    required Uint8List fileId,
    required Uint8List payloadNonce,
    required int slotCount,
  }) {
    final header = Uint8List(_v2FixedHeaderLen);
    final bd = ByteData.sublistView(header);
    header.setRange(0, 8, _magicBytes);
    bd.setUint16(8, currentFormatVersion, Endian.big);
    bd.setUint8(10, _kdfArgon2id);
    bd.setUint8(11, _cipherAes256Gcm);
    bd.setUint32(12, params.memoryKiB, Endian.big);
    bd.setUint16(16, params.iterations, Endian.big);
    bd.setUint16(18, params.parallelism, Endian.big);
    header.setRange(20, 36, fileId);
    header.setRange(36, 48, payloadNonce);
    bd.setUint8(48, slotCount);
    return header;
  }

  static Uint8List _buildSlotAad(
    Uint8List fixedHeaderPrefix36,
    int slotType,
    Uint8List salt,
    Uint8List wrapNonce,
  ) {
    final aad = Uint8List(_v2SlotAadPrefixLen + 1 + _saltLen + _nonceLen);
    aad.setRange(0, _v2SlotAadPrefixLen, fixedHeaderPrefix36);
    aad[_v2SlotAadPrefixLen] = slotType;
    aad.setRange(_v2SlotAadPrefixLen + 1, _v2SlotAadPrefixLen + 1 + _saltLen, salt);
    aad.setRange(
      _v2SlotAadPrefixLen + 1 + _saltLen,
      aad.length,
      wrapNonce,
    );
    return aad;
  }

  static Future<VaultKeySlot> _wrapDekSlot({
    required Uint8List dekBytes,
    required String secret,
    required int slotType,
    required Uint8List fixedHeaderPrefix36,
    required Argon2Params params,
  }) async {
    final salt = _randomBytes(_saltLen);
    final wrapNonce = _randomBytes(_nonceLen);
    final kek = await _deriveArgon2Kek(
      secret: secret,
      salt: salt,
      params: params,
    );
    final aad = _buildSlotAad(fixedHeaderPrefix36, slotType, salt, wrapNonce);
    final box = await _aesGcm.encrypt(
      dekBytes,
      secretKey: kek,
      nonce: wrapNonce,
      aad: aad,
    );
    return VaultKeySlot(
      slotType: slotType,
      salt: salt,
      wrapNonce: wrapNonce,
      wrappedDek: Uint8List.fromList(box.cipherText),
      wrapMac: Uint8List.fromList(box.mac.bytes),
    );
  }

  /// Creates a brand-new v2 [VaultSessionKey] with a fresh random 256-bit DEK,
  /// master password slot, and optional 24-word recovery key slot.
  static Future<VaultSessionKey> createNewSessionKey({
    required String password,
    String? recoveryKeyPhrase,
    Argon2Params params = const Argon2Params(),
  }) async {
    if (password.isEmpty) {
      throw const VaultCryptoException(
        'Password cannot be empty.',
        isWrongPassword: true,
      );
    }
    final dekBytes = _randomBytes(32);
    final fileId = _randomBytes(16);
    final dummyNonce = Uint8List(_nonceLen);
    final fixed = _buildV2FixedHeaderPrefix(
      params: params,
      fileId: fileId,
      payloadNonce: dummyNonce,
      slotCount: recoveryKeyPhrase != null ? 2 : 1,
    );
    final prefix36 = Uint8List.sublistView(fixed, 0, _v2SlotAadPrefixLen);

    final slots = <VaultKeySlot>[
      await _wrapDekSlot(
        dekBytes: dekBytes,
        secret: password,
        slotType: VaultKeySlot.slotTypePassword,
        fixedHeaderPrefix36: prefix36,
        params: params,
      ),
    ];

    if (recoveryKeyPhrase != null && recoveryKeyPhrase.trim().isNotEmpty) {
      slots.add(
        await _wrapDekSlot(
          dekBytes: dekBytes,
          secret: VaultRecoveryKey.normalize(recoveryKeyPhrase),
          slotType: VaultKeySlot.slotTypeRecovery,
          fixedHeaderPrefix36: prefix36,
          params: params,
        ),
      );
    }

    final session = VaultSessionKey(
      dekBytes: dekBytes,
      fileId: fileId,
      kdfParams: params,
      keySlots: slots,
      formatVersion: currentFormatVersion,
    );
    dekBytes.fillRange(0, dekBytes.length, 0);
    return session;
  }

  /// Encrypts SQLite bytes + [VaultEncryptedMetadata] into a zero-leak v2 `.smrtledg` container.
  static Future<Uint8List> encryptV2({
    required Uint8List sqliteBytes,
    required VaultSessionKey sessionKey,
    required VaultEncryptedMetadata metadata,
  }) async {
    final payloadNonce = _randomBytes(_nonceLen);
    final fixedHeader = _buildV2FixedHeaderPrefix(
      params: sessionKey.kdfParams,
      fileId: sessionKey.fileId,
      payloadNonce: payloadNonce,
      slotCount: sessionKey.keySlots.length,
    );
    final payloadAad = Uint8List.sublistView(fixedHeader, 0, _v2PayloadAadLen);

    // Frame encrypted metadata + SQLite binary inside envelope ("SMV2" + len + json + sqlite)
    final metaBytes = utf8.encode(jsonEncode(metadata.toJson()));
    final envelope = Uint8List(8 + metaBytes.length + sqliteBytes.length);
    final ebd = ByteData.sublistView(envelope);
    envelope.setRange(0, 4, _envelopeMagic);
    ebd.setUint32(4, metaBytes.length, Endian.big);
    envelope.setRange(8, 8 + metaBytes.length, metaBytes);
    envelope.setRange(8 + metaBytes.length, envelope.length, sqliteBytes);

    final compressed = Uint8List.fromList(GZipEncoder().encode(envelope));
    final box = await _aesGcm.encrypt(
      compressed,
      secretKey: sessionKey.dekSecretKey,
      nonce: payloadNonce,
      aad: payloadAad,
    );

    final slotsBytesLen = sessionKey.keySlots.length * VaultKeySlot.byteLength;
    final out = Uint8List(
      _v2FixedHeaderLen + slotsBytesLen + box.cipherText.length + box.mac.bytes.length,
    );
    var offset = 0;
    out.setRange(offset, offset + _v2FixedHeaderLen, fixedHeader);
    offset += _v2FixedHeaderLen;
    for (final slot in sessionKey.keySlots) {
      final sb = slot.toBytes();
      out.setRange(offset, offset + sb.length, sb);
      offset += sb.length;
    }
    out.setRange(offset, offset + box.cipherText.length, box.cipherText);
    offset += box.cipherText.length;
    out.setRange(offset, offset + box.mac.bytes.length, box.mac.bytes);
    return out;
  }

  /// Re-wraps ONLY the 32-byte DEK password slot (and optionally adds/replaces the
  /// recovery key slot) WITHOUT re-encrypting the SQLite payload bytes (§3.3 & §3.9)!
  ///
  /// Returns `(updatedFileBytes, updatedSessionKey)`.
  static Future<(Uint8List, VaultSessionKey)> rewrapKeySlotsInPlace({
    required Uint8List existingV2Bytes,
    required VaultSessionKey currentSessionKey,
    required String newPassword,
    String? newRecoveryKeyPhrase,
    bool preserveExistingRecoverySlot = true,
  }) async {
    final headerInfo = inspectHeader(existingV2Bytes);
    if (headerInfo.formatVersion != 2) {
      throw const VaultCryptoException(
        'Key re-wrapping requires a v2 file.',
        isInvalidFormat: true,
      );
    }
    if (newPassword.isEmpty) {
      throw const VaultCryptoException(
        'New password cannot be empty.',
        isWrongPassword: true,
      );
    }

    final oldPayloadOffset =
        _v2FixedHeaderLen + headerInfo.slotCount * VaultKeySlot.byteLength;
    final existingPayloadAndTag = existingV2Bytes.sublist(oldPayloadOffset);
    final existingPayloadNonce = Uint8List.fromList(existingV2Bytes.sublist(36, 48));
    final prefix36 = Uint8List.fromList(existingV2Bytes.sublist(0, _v2SlotAadPrefixLen));
    final dekCopy = currentSessionKey.extractRawDekCopy();

    try {
      final newSlots = <VaultKeySlot>[
        await _wrapDekSlot(
          dekBytes: dekCopy,
          secret: newPassword,
          slotType: VaultKeySlot.slotTypePassword,
          fixedHeaderPrefix36: prefix36,
          params: currentSessionKey.kdfParams,
        ),
      ];

      if (newRecoveryKeyPhrase != null && newRecoveryKeyPhrase.trim().isNotEmpty) {
        newSlots.add(
          await _wrapDekSlot(
            dekBytes: dekCopy,
            secret: VaultRecoveryKey.normalize(newRecoveryKeyPhrase),
            slotType: VaultKeySlot.slotTypeRecovery,
            fixedHeaderPrefix36: prefix36,
            params: currentSessionKey.kdfParams,
          ),
        );
      } else if (preserveExistingRecoverySlot) {
        for (final s in currentSessionKey.keySlots) {
          if (s.slotType == VaultKeySlot.slotTypeRecovery) {
            newSlots.add(s);
            break;
          }
        }
      }

      final newFixedHeader = _buildV2FixedHeaderPrefix(
        params: currentSessionKey.kdfParams,
        fileId: currentSessionKey.fileId,
        payloadNonce: existingPayloadNonce,
        slotCount: newSlots.length,
      );

      final out = Uint8List(
        _v2FixedHeaderLen +
            newSlots.length * VaultKeySlot.byteLength +
            existingPayloadAndTag.length,
      );
      var offset = 0;
      out.setRange(offset, offset + _v2FixedHeaderLen, newFixedHeader);
      offset += _v2FixedHeaderLen;
      for (final s in newSlots) {
        final sb = s.toBytes();
        out.setRange(offset, offset + sb.length, sb);
        offset += sb.length;
      }
      // Payload bytes & GCM tag copied verbatim without re-encryption!
      out.setRange(offset, offset + existingPayloadAndTag.length, existingPayloadAndTag);

      final updatedSession = VaultSessionKey(
        dekBytes: dekCopy,
        fileId: currentSessionKey.fileId,
        kdfParams: currentSessionKey.kdfParams,
        keySlots: newSlots,
        formatVersion: currentFormatVersion,
      );
      return (out, updatedSession);
    } finally {
      dekCopy.fillRange(0, dekCopy.length, 0);
    }
  }

  /// Decrypts a `.smrtledg` vault (supports both v2 Argon2id+DEK and legacy v1 PBKDF2!).
  /// Automatically accepts either the Master Password OR the 24-word Recovery Key.
  static Future<DecryptedVaultPayload> decrypt({
    required Uint8List fileBytes,
    required String passwordOrRecoveryKey,
  }) async {
    final headerInfo = inspectHeader(fileBytes);
    if (headerInfo.isLegacyV1) {
      return _decryptV1(
        fileBytes: fileBytes,
        password: passwordOrRecoveryKey,
        headerInfo: headerInfo,
      );
    }
    return _decryptV2(
      fileBytes: fileBytes,
      secret: passwordOrRecoveryKey,
      headerInfo: headerInfo,
    );
  }

  static Future<DecryptedVaultPayload> _decryptV2({
    required Uint8List fileBytes,
    required String secret,
    required VaultHeaderInfo headerInfo,
  }) async {
    if (secret.trim().isEmpty) {
      throw const VaultCryptoException(
        'Please enter your password or recovery key.',
        isWrongPassword: true,
      );
    }

    final params = headerInfo.argon2Params!;
    final prefix36 = Uint8List.sublistView(fileBytes, 0, _v2SlotAadPrefixLen);
    final slots = _readSlots(fileBytes, headerInfo);

    Uint8List? unwrappedDek;
    var usedRecovery = false;

    for (final slot in slots) {
      final candidateSecret = slot.slotType == VaultKeySlot.slotTypeRecovery
          ? VaultRecoveryKey.normalize(secret)
          : secret;
      final kek = await _deriveArgon2Kek(
        secret: candidateSecret,
        salt: slot.salt,
        params: params,
      );
      final aad = _buildSlotAad(prefix36, slot.slotType, slot.salt, slot.wrapNonce);
      try {
        final plainDek = await _aesGcm.decrypt(
          SecretBox(
            slot.wrappedDek,
            nonce: slot.wrapNonce,
            mac: Mac(slot.wrapMac),
          ),
          secretKey: kek,
          aad: aad,
        );
        unwrappedDek = Uint8List.fromList(plainDek);
        usedRecovery = slot.slotType == VaultKeySlot.slotTypeRecovery;
        break;
      } on SecretBoxAuthenticationError {
        // Try next slot (e.g., recovery key slot)
      }
    }

    if (unwrappedDek == null) {
      throw const VaultCryptoException(
        'Wrong password or recovery key.',
        isWrongPassword: true,
      );
    }

    final sessionKey = VaultSessionKey(
      dekBytes: unwrappedDek,
      fileId: headerInfo.fileId!,
      kdfParams: params,
      keySlots: slots,
      formatVersion: 2,
    );
    unwrappedDek.fillRange(0, unwrappedDek.length, 0);
    return _openPayload(fileBytes, headerInfo, sessionKey, usedRecovery);
  }

  static List<VaultKeySlot> _readSlots(Uint8List fileBytes, VaultHeaderInfo header) => [
        for (var i = 0; i < header.slotCount; i++)
          VaultKeySlot.fromBytes(
            fileBytes,
            _v2FixedHeaderLen + i * VaultKeySlot.byteLength,
          ),
      ];

  /// Opens another version of the file [current] belongs to, without asking for the password again.
  /// The password may have been changed in that version, so its key slots are used from then on.
  static Future<DecryptedVaultPayload> decryptOtherVersion({
    required Uint8List fileBytes,
    required VaultSessionKey current,
  }) async {
    final dek = current.extractRawDekCopy();
    try {
      return await decryptWithKey(fileBytes, dek);
    } finally {
      dek.fillRange(0, dek.length, 0);
    }
  }

  /// Opens a file with the key its contents are encrypted with, which a password only guards.
  static Future<DecryptedVaultPayload> decryptWithKey(Uint8List fileBytes, Uint8List dek) {
    final header = inspectHeader(fileBytes);
    if (header.isLegacyV1 || header.fileId == null || header.argon2Params == null) {
      throw const VaultCryptoException('This file is from an older version. Open it with its password.');
    }
    return _openPayload(
      fileBytes,
      header,
      VaultSessionKey(
        dekBytes: dek,
        fileId: header.fileId!,
        kdfParams: header.argon2Params!,
        keySlots: _readSlots(fileBytes, header),
      ),
      false,
    );
  }

  static Future<DecryptedVaultPayload> _openPayload(
    Uint8List fileBytes,
    VaultHeaderInfo headerInfo,
    VaultSessionKey sessionKey,
    bool usedRecovery,
  ) async {
    final payloadNonce = Uint8List.fromList(fileBytes.sublist(36, 48));
    final payloadAad = Uint8List.sublistView(fileBytes, 0, _v2PayloadAadLen);
    final payloadOffset =
        _v2FixedHeaderLen + headerInfo.slotCount * VaultKeySlot.byteLength;
    try {
      final macStart = fileBytes.length - _macLen;
      final cipherText = fileBytes.sublist(payloadOffset, macStart);
      final macBytes = fileBytes.sublist(macStart);

      final compressed = await _aesGcm.decrypt(
        SecretBox(cipherText, nonce: payloadNonce, mac: Mac(macBytes)),
        secretKey: sessionKey.dekSecretKey,
        aad: payloadAad,
      );

      final envelope = Uint8List.fromList(GZipDecoder().decodeBytes(compressed));
      if (envelope.length < 8 ||
          envelope[0] != _envelopeMagic[0] ||
          envelope[1] != _envelopeMagic[1] ||
          envelope[2] != _envelopeMagic[2] ||
          envelope[3] != _envelopeMagic[3]) {
        sessionKey.wipe();
        throw const VaultCryptoException(
          'File inner payload envelope is corrupted.',
          isInvalidFormat: true,
        );
      }
      final ebd = ByteData.sublistView(envelope);
      final metaLen = ebd.getUint32(4, Endian.big);
      if (envelope.length < 8 + metaLen) {
        sessionKey.wipe();
        throw const VaultCryptoException(
          'File encrypted metadata is truncated.',
          isTruncated: true,
          isInvalidFormat: true,
        );
      }
      final metaMap = jsonDecode(
        utf8.decode(envelope.sublist(8, 8 + metaLen)),
      ) as Map<String, dynamic>;
      final metadata = VaultEncryptedMetadata.fromJson(metaMap);
      final sqliteBytes = Uint8List.fromList(envelope.sublist(8 + metaLen));

      _verifySqliteHeader(sqliteBytes, sessionKey);

      return DecryptedVaultPayload(
        sqliteBytes: sqliteBytes,
        sessionKey: sessionKey,
        header: headerInfo,
        metadata: metadata,
        unlockedWithRecoveryKey: usedRecovery,
      );
    } on SecretBoxAuthenticationError {
      sessionKey.wipe();
      throw const VaultCryptoException(
        'File integrity check failed (file may be corrupted or tampered with).',
        isInvalidFormat: true,
      );
    } catch (e) {
      if (e is VaultCryptoException) rethrow;
      sessionKey.wipe();
      throw VaultCryptoException(
        'Failed to open the file: $e',
        isInvalidFormat: true,
      );
    }
  }

  /// Backward-compatible decryptor for v0.1 (`SMRTLEDG` v1 PBKDF2) vaults.
  static Future<DecryptedVaultPayload> _decryptV1({
    required Uint8List fileBytes,
    required String password,
    required VaultHeaderInfo headerInfo,
  }) async {
    final bd = ByteData.sublistView(fileBytes);
    final iterations = bd.getUint32(12, Endian.big);
    final salt = Uint8List.fromList(fileBytes.sublist(16, 48));
    final nonce = Uint8List.fromList(fileBytes.sublist(48, 60));
    final metaLen = bd.getUint32(60, Endian.big);
    final headerEnd = _v1FixedHeaderLen + metaLen;
    final macStart = fileBytes.length - _macLen;

    final aadHeader = fileBytes.sublist(0, headerEnd);
    final cipherText = fileBytes.sublist(headerEnd, macStart);
    final macBytes = fileBytes.sublist(macStart);

    final pbkdf2 = Pbkdf2(
      macAlgorithm: Hmac.sha256(),
      iterations: iterations,
      bits: 256,
    );
    final derived = await pbkdf2.deriveKeyFromPassword(
      password: password,
      nonce: salt,
    );
    final keyBytes = Uint8List.fromList(await derived.extractBytes());
    final sessionKey = VaultSessionKey(
      dekBytes: keyBytes,
      fileId: _randomBytes(16),
      kdfParams: const Argon2Params(),
      keySlots: const [],
      formatVersion: 1,
    );
    keyBytes.fillRange(0, keyBytes.length, 0);

    try {
      final compressed = await _aesGcm.decrypt(
        SecretBox(cipherText, nonce: nonce, mac: Mac(macBytes)),
        secretKey: sessionKey.dekSecretKey,
        aad: aadHeader,
      );
      final sqliteBytes = Uint8List.fromList(GZipDecoder().decodeBytes(compressed));
      _verifySqliteHeader(sqliteBytes, sessionKey);

      final now = DateTime.now().toUtc();
      return DecryptedVaultPayload(
        sqliteBytes: sqliteBytes,
        sessionKey: sessionKey,
        header: headerInfo,
        metadata: VaultEncryptedMetadata(
          businessName: headerInfo.legacyDisplayName ?? 'Legacy v1 Vault',
          schemaVersion: 1,
          appVersion: '0.1.0',
          revision: 1,
          lastSavedDevice: 'Legacy v1 Device',
          lastSavedAt: now,
          createdAt: now,
        ),
      );
    } on SecretBoxAuthenticationError {
      sessionKey.wipe();
      throw const VaultCryptoException(
        'Wrong password or file has been tampered with.',
        isWrongPassword: true,
      );
    } catch (e) {
      if (e is VaultCryptoException) rethrow;
      sessionKey.wipe();
      throw VaultCryptoException('Failed to open the file: $e');
    }
  }

  /// Helper ONLY for testing legacy v1→v2 upgrade paths.
  static Future<Uint8List> encryptLegacyV1ForTest({
    required Uint8List sqliteBytes,
    required String password,
    required String displayName,
    int iterations = 1000,
  }) async {
    final salt = _randomBytes(_saltLen);
    final nonce = _randomBytes(_nonceLen);
    final metaJson = utf8.encode(jsonEncode({'name': displayName, 'schema': 1}));
    final header = Uint8List(_v1FixedHeaderLen + metaJson.length);
    final bd = ByteData.sublistView(header);
    header.setRange(0, 8, _magicBytes);
    bd.setUint16(8, 1, Endian.big);
    bd.setUint8(10, _kdfPbkdf2Sha256);
    bd.setUint8(11, _cipherAes256Gcm);
    bd.setUint32(12, iterations, Endian.big);
    header.setRange(16, 48, salt);
    header.setRange(48, 60, nonce);
    bd.setUint32(60, metaJson.length, Endian.big);
    header.setRange(64, 64 + metaJson.length, metaJson);

    final pbkdf2 = Pbkdf2(
      macAlgorithm: Hmac.sha256(),
      iterations: iterations,
      bits: 256,
    );
    final key = await pbkdf2.deriveKeyFromPassword(password: password, nonce: salt);
    final compressed = Uint8List.fromList(GZipEncoder().encode(sqliteBytes));
    final box = await _aesGcm.encrypt(
      compressed,
      secretKey: key,
      nonce: nonce,
      aad: header,
    );
    final out = Uint8List(header.length + box.cipherText.length + box.mac.bytes.length);
    out.setRange(0, header.length, header);
    out.setRange(header.length, header.length + box.cipherText.length, box.cipherText);
    out.setRange(header.length + box.cipherText.length, out.length, box.mac.bytes);
    return out;
  }

  static void _verifySqliteHeader(Uint8List sqliteBytes, VaultSessionKey key) {
    if (sqliteBytes.length >= 16) {
      for (var i = 0; i < _sqliteMagic.length; i++) {
        if (sqliteBytes[i] != _sqliteMagic[i]) {
          key.wipe();
          throw const VaultCryptoException(
            'Decrypted payload is not a valid SQLite database.',
            isInvalidFormat: true,
          );
        }
      }
    }
  }
}
