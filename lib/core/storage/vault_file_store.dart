import 'dart:typed_data';

import 'vault_file_store_io.dart'
    if (dart.library.js_interop) 'vault_file_store_web.dart' as platform_store;

/// Thrown before saving if the `.smrtledg` file on disk changed externally (§3.4).
class VaultConflictException implements Exception {
  final String message;
  final int diskSizeBytes;
  final DateTime diskModifiedAt;

  const VaultConflictException({
    required this.message,
    required this.diskSizeBytes,
    required this.diskModifiedAt,
  });

  @override
  String toString() => message;
}

/// Non-sensitive `.smrtlock` single-writer advisory lock marker (§3.4).
class VaultLockMarker {
  final String deviceName;
  final DateTime openedAt;

  const VaultLockMarker({
    required this.deviceName,
    required this.openedAt,
  });

  bool get isStale =>
      DateTime.now().toUtc().difference(openedAt.toUtc()).inHours >= 12;

  Map<String, dynamic> toJson() => {
        'device': deviceName,
        'openedAt': openedAt.toUtc().toIso8601String(),
      };

  factory VaultLockMarker.fromJson(Map<String, dynamic> map) {
    return VaultLockMarker(
      deviceName: (map['device'] as String?) ?? 'Another Device',
      openedAt: DateTime.tryParse((map['openedAt'] as String?) ?? '') ??
          DateTime.now().toUtc(),
    );
  }
}

/// Represents a stored or recently opened `.smrtledg` vault reference.
/// Notice: [displayName] comes ONLY from device-local recents or post-unlock metadata —
/// NEVER leaked in v2 plaintext `.smrtledg` file headers (§3.3).
class VaultFileRef {
  final String id;
  final String fileName;
  final String displayName;
  final String locationHint;
  final int sizeBytes;
  final DateTime lastModified;
  final String? encryptionLabel;
  /// True if edits write directly back to the user's real file (Desktop in-place,
  /// Android SAF persistable URI, iOS security-scoped bookmark, or app-local vault).
  /// False when write-back is unavailable (triggers "Not saved to original" banner).
  final bool canWriteOriginal;
  final bool isExternalOriginal;
  /// Platform handle token (Android SAF URI or iOS base64 security-scoped bookmark).
  final String? platformHandle;
  final bool isSampleDemo;

  const VaultFileRef({
    required this.id,
    required this.fileName,
    required this.displayName,
    required this.locationHint,
    required this.sizeBytes,
    required this.lastModified,
    this.encryptionLabel,
    this.canWriteOriginal = true,
    this.isExternalOriginal = false,
    this.platformHandle,
    this.isSampleDemo = false,
  });

  VaultFileRef copyWith({
    String? displayName,
    int? sizeBytes,
    DateTime? lastModified,
    String? encryptionLabel,
    bool? canWriteOriginal,
    bool? isExternalOriginal,
    String? platformHandle,
    bool? isSampleDemo,
  }) {
    return VaultFileRef(
      id: id,
      fileName: fileName,
      displayName: displayName ?? this.displayName,
      locationHint: locationHint,
      sizeBytes: sizeBytes ?? this.sizeBytes,
      lastModified: lastModified ?? this.lastModified,
      encryptionLabel: encryptionLabel ?? this.encryptionLabel,
      canWriteOriginal: canWriteOriginal ?? this.canWriteOriginal,
      isExternalOriginal: isExternalOriginal ?? this.isExternalOriginal,
      platformHandle: platformHandle ?? this.platformHandle,
      isSampleDemo: isSampleDemo ?? this.isSampleDemo,
    );
  }

  Map<String, dynamic> toRecentJson() => {
        'id': id,
        'fileName': fileName,
        'displayName': displayName,
        'locationHint': locationHint,
        'sizeBytes': sizeBytes,
        'lastModified': lastModified.toIso8601String(),
        'encryptionLabel': encryptionLabel,
        'canWriteOriginal': canWriteOriginal,
        'isExternalOriginal': isExternalOriginal,
        'platformHandle': platformHandle,
        'isSampleDemo': isSampleDemo,
      };

  factory VaultFileRef.fromRecentJson(Map<String, dynamic> m) {
    return VaultFileRef(
      id: m['id'] as String,
      fileName: (m['fileName'] as String?) ?? 'vault.smrtledg',
      displayName: (m['displayName'] as String?) ?? 'Encrypted Vault',
      locationHint: (m['locationHint'] as String?) ?? 'Local File',
      sizeBytes: (m['sizeBytes'] as num?)?.toInt() ?? 0,
      lastModified: DateTime.tryParse((m['lastModified'] as String?) ?? '') ??
          DateTime.now(),
      encryptionLabel: m['encryptionLabel'] as String?,
      canWriteOriginal: (m['canWriteOriginal'] as bool?) ?? true,
      isExternalOriginal: (m['isExternalOriginal'] as bool?) ?? false,
      platformHandle: m['platformHandle'] as String?,
      isSampleDemo: (m['isSampleDemo'] as bool?) ?? false,
    );
  }
}

class PickedVaultFile {
  final String fileName;
  final String? localPath;
  final String? platformHandle; // SAF URI or iOS security-scoped bookmark
  final bool canWriteOriginal;
  final DateTime lastModified;
  final Uint8List bytes;

  const PickedVaultFile({
    required this.fileName,
    required this.bytes,
    this.localPath,
    this.platformHandle,
    this.canWriteOriginal = false,
    required this.lastModified,
  });
}

class VaultFileStore {
  static String get currentDeviceName => platform_store.currentDeviceName();

  static Future<List<VaultFileRef>> listLocalVaults() =>
      platform_store.listLocalVaults();

  static Future<void> rememberRecentVault(VaultFileRef ref) =>
      platform_store.rememberRecentVault(ref);

  static Future<void> forgetRecentVault(String vaultId) =>
      platform_store.forgetRecentVault(vaultId);

  static Future<VaultFileRef> createVaultFile({
    required String baseName,
    required String displayName,
    required Uint8List encryptedBytes,
    bool isSampleDemo = false,
  }) =>
      platform_store.createVaultFile(
        baseName: baseName,
        displayName: displayName,
        encryptedBytes: encryptedBytes,
        isSampleDemo: isSampleDemo,
      );

  static Future<Uint8List> readVaultBytes(VaultFileRef ref) =>
      platform_store.readVaultBytes(ref);

  /// Atomically writes encrypted bytes with optional external-modification conflict check (§3.4).
  static Future<VaultFileRef> writeVaultBytes(
    VaultFileRef ref,
    Uint8List encryptedBytes, {
    String? updatedDisplayName,
    int? expectedSizeBytes,
    DateTime? expectedLastModified,
    bool forceOverwrite = false,
  }) =>
      platform_store.writeVaultBytes(
        ref,
        encryptedBytes,
        updatedDisplayName: updatedDisplayName,
        expectedSizeBytes: expectedSizeBytes,
        expectedLastModified: expectedLastModified,
        forceOverwrite: forceOverwrite,
      );

  /// Saves a `<file>.v1.bak` copy of legacy v1 bytes before upgrading to v2 (§3.3).
  static Future<String> saveV1Backup(VaultFileRef ref, Uint8List originalV1Bytes) =>
      platform_store.saveV1Backup(ref, originalV1Bytes);

  /// Advisory `.smrtlock` lock markers for single-writer warnings (§3.4).
  static Future<VaultLockMarker?> readLockMarker(VaultFileRef ref) =>
      platform_store.readLockMarker(ref);

  static Future<void> writeLockMarker(VaultFileRef ref, VaultLockMarker marker) =>
      platform_store.writeLockMarker(ref, marker);

  static Future<void> removeLockMarker(VaultFileRef ref) =>
      platform_store.removeLockMarker(ref);

  static Future<void> deleteLocalVault(VaultFileRef ref) =>
      platform_store.deleteLocalVault(ref);

  static Future<PickedVaultFile?> pickExternalVaultFile() =>
      platform_store.pickExternalVaultFile();

  static Future<VaultFileRef> registerOrImportExternalVault({
    required PickedVaultFile picked,
    required String displayName,
  }) =>
      platform_store.registerOrImportExternalVault(
        picked: picked,
        displayName: displayName,
      );

  static Future<String> exportOrShareBytes({
    required String fileName,
    required Uint8List bytes,
    required String mimeType,
    String? subject,
    bool preferSaveDialog = false,
  }) =>
      platform_store.exportOrShareBytes(
        fileName: fileName,
        bytes: bytes,
        mimeType: mimeType,
        subject: subject,
        preferSaveDialog: preferSaveDialog,
      );
}
