import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

import '../crypto/background_io.dart' if (dart.library.js_interop) '../crypto/background_web.dart';
import 'vault_file_store_io.dart'
    if (dart.library.js_interop) 'vault_file_store_web.dart' as platform_store;

enum VaultConflictKind {
  /// Someone else saved the file since it was opened here.
  changed,

  /// The file is no longer where it was opened from.
  missing,

  /// The file could not be read back, so nobody knows whether it changed.
  cannotCheck,
}

/// Thrown instead of saving when saving could destroy someone else's changes (§3.4). The user
/// decides what happens next.
class VaultConflictException implements Exception {
  final VaultConflictKind kind;
  final String message;

  const VaultConflictException(this.kind, this.message);

  @override
  String toString() => message;
}

/// The file could not be found where it used to be.
class VaultMissingException implements Exception {
  final String fileName;
  const VaultMissingException(this.fileName);

  @override
  String toString() =>
      '"$fileName" is not where it used to be. It may have been moved, renamed or deleted, or its drive may not be connected.';
}

/// Changes that could not be written to their file, kept encrypted in the app's private storage.
class UnsavedCopy {
  final Uint8List bytes;

  /// [vaultDigest] of the file these changes were made to.
  final String baseDigest;

  const UnsavedCopy({required this.bytes, required this.baseDigest});

  /// Whether [file] is what is left when writing these [bytes] stopped half way.
  bool wasCutShortAs(Uint8List file) {
    if (file.length >= bytes.length) return false;
    for (var i = 0; i < file.length; i++) {
      if (file[i] != bytes[i]) return false;
    }
    return true;
  }
}

/// Identifies the exact content of a vault file.
String vaultDigest(Uint8List bytes) => sha256.convert(bytes).toString();

/// The same for a whole file, which can be large: beside the screen.
Future<String> fileDigest(Uint8List bytes) => inBackground(() async => vaultDigest(bytes));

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

  /// Changes exist here that have not been exported to the user's own file. Only used where that
  /// file cannot be written directly ([canWriteOriginal] is false).
  final bool hasUnexportedChanges;

  /// This device holds changes that could not be written to the file yet.
  final bool hasUnsavedCopy;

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
    this.hasUnexportedChanges = false,
    this.hasUnsavedCopy = false,
  });

  bool get isInFileProvider => platformHandle?.isNotEmpty ?? false;

  VaultFileRef copyWith({
    String? displayName,
    int? sizeBytes,
    DateTime? lastModified,
    String? encryptionLabel,
    bool? canWriteOriginal,
    bool? isExternalOriginal,
    String? platformHandle,
    bool? isSampleDemo,
    bool? hasUnexportedChanges,
    bool? hasUnsavedCopy,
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
      hasUnexportedChanges: hasUnexportedChanges ?? this.hasUnexportedChanges,
      hasUnsavedCopy: hasUnsavedCopy ?? this.hasUnsavedCopy,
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
        'hasUnexportedChanges': hasUnexportedChanges,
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
      hasUnexportedChanges: (m['hasUnexportedChanges'] as bool?) ?? false,
    );
  }
}

class PickedVaultFile {
  final String fileName;
  final String? localPath;
  final String? platformHandle; // SAF URI or iOS security-scoped bookmark

  /// Where [platformHandle] points, if the system says. Handles change; this does not.
  final String? stableId;
  final bool canWriteOriginal;
  final Uint8List bytes;

  const PickedVaultFile({
    required this.fileName,
    required this.bytes,
    this.localPath,
    this.platformHandle,
    this.stableId,
    this.canWriteOriginal = false,
  });
}

typedef ExportHandler = Future<String?> Function({
  required String fileName,
  required Uint8List bytes,
  required String mimeType,
  String? subject,
  String? text,
  bool preferSaveDialog,
});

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

  /// Replaces the file with [encryptedBytes].
  ///
  /// Reads the file first and throws [VaultConflictException] unless it still has
  /// [expectedDigest], or [forceOverwrite] says the user has accepted losing what is there.
  static Future<VaultFileRef> writeVaultBytes(
    VaultFileRef ref,
    Uint8List encryptedBytes, {
    String? updatedDisplayName,
    required String expectedDigest,
    bool forceOverwrite = false,
  }) =>
      platform_store.writeVaultBytes(
        ref,
        encryptedBytes,
        updatedDisplayName: updatedDisplayName,
        expectedDigest: expectedDigest,
        forceOverwrite: forceOverwrite,
      );

  /// Keeps changes that could not be written to their file. Returns false if there is nowhere to.
  static Future<bool> keepUnsavedCopy(VaultFileRef ref, UnsavedCopy copy) =>
      platform_store.keepUnsavedCopy(ref, copy);

  static Future<UnsavedCopy?> readUnsavedCopy(VaultFileRef ref) =>
      platform_store.readUnsavedCopy(ref);

  static Future<void> dropUnsavedCopy(VaultFileRef ref) =>
      platform_store.dropUnsavedCopy(ref);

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

  /// The file the user tapped in Files or a file manager, once.
  static Future<PickedVaultFile?> takeOpenedFile() => platform_store.takeOpenedFile();

  /// Calls [handler] when a file is tapped while the app is running.
  static void onFileOpened(void Function() handler) => platform_store.onFileOpened(handler);

  static Future<VaultFileRef> registerOrImportExternalVault({
    required PickedVaultFile picked,
    required String displayName,
  }) =>
      platform_store.registerOrImportExternalVault(
        picked: picked,
        displayName: displayName,
      );

  /// Hands a file to the system's save or share dialog. Replaced in tests, which have no dialogs.
  @visibleForTesting
  static ExportHandler exportHandler = platform_store.exportOrShareBytes;

  /// Returns what happened, or null if the user backed out. A phone's share sheet sends [text]
  /// along with the file.
  static Future<String?> exportOrShareBytes({
    required String fileName,
    required Uint8List bytes,
    required String mimeType,
    String? subject,
    String? text,
    bool preferSaveDialog = false,
  }) =>
      exportHandler(
        fileName: fileName,
        bytes: bytes,
        mimeType: mimeType,
        subject: subject,
        text: text,
        preferSaveDialog: preferSaveDialog,
      );

  /// Deletes reports left behind by the share sheet.
  static Future<void> clearSharedFiles() => platform_store.clearSharedFiles();

  /// Whether [showInFolder] can show this file. Phones and browsers have no such thing.
  static bool canShowInFolder(VaultFileRef ref) => platform_store.canShowInFolder(ref);

  /// Opens Finder, Explorer or the Linux file manager at the file.
  static Future<void> showInFolder(VaultFileRef ref) => platform_store.showInFolder(ref);

  /// Deletes the temporary copy a phone's picker made. A file outside the app's own temporary
  /// folders is the user's and is never touched.
  static Future<void> discardPickedCopy(String? path) => platform_store.discardPickedCopy(path);

  static String describeFileError(Object e) => platform_store.describeFileError(e);
}
