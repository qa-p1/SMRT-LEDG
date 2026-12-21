import 'dart:typed_data';

import 'vault_file_store_io.dart'
    if (dart.library.js_interop) 'vault_file_store_web.dart' as platform_store;

/// Represents a stored or recently opened `.smrtledg` vault reference.
class VaultFileRef {
  final String id;
  final String fileName;
  final String displayName;
  final String locationHint;
  final int sizeBytes;
  final DateTime lastModified;
  final String? encryptionLabel;

  const VaultFileRef({
    required this.id,
    required this.fileName,
    required this.displayName,
    required this.locationHint,
    required this.sizeBytes,
    required this.lastModified,
    this.encryptionLabel,
  });

  VaultFileRef copyWith({
    String? displayName,
    int? sizeBytes,
    DateTime? lastModified,
    String? encryptionLabel,
  }) {
    return VaultFileRef(
      id: id,
      fileName: fileName,
      displayName: displayName ?? this.displayName,
      locationHint: locationHint,
      sizeBytes: sizeBytes ?? this.sizeBytes,
      lastModified: lastModified ?? this.lastModified,
      encryptionLabel: encryptionLabel ?? this.encryptionLabel,
    );
  }
}

/// Result of picking a `.smrtledg` file from the OS file picker.
class PickedVaultFile {
  final String fileName;
  final String? localPath;
  final Uint8List bytes;

  const PickedVaultFile({
    required this.fileName,
    required this.bytes,
    this.localPath,
  });
}

class VaultFileStore {
  static Future<List<VaultFileRef>> listLocalVaults() =>
      platform_store.listLocalVaults();

  static Future<VaultFileRef> createVaultFile({
    required String baseName,
    required String displayName,
    required Uint8List encryptedBytes,
  }) =>
      platform_store.createVaultFile(
        baseName: baseName,
        displayName: displayName,
        encryptedBytes: encryptedBytes,
      );

  static Future<Uint8List> readVaultBytes(VaultFileRef ref) =>
      platform_store.readVaultBytes(ref);

  static Future<VaultFileRef> writeVaultBytes(
    VaultFileRef ref,
    Uint8List encryptedBytes, {
    String? updatedDisplayName,
  }) =>
      platform_store.writeVaultBytes(
        ref,
        encryptedBytes,
        updatedDisplayName: updatedDisplayName,
      );

  static Future<void> deleteLocalVault(VaultFileRef ref) =>
      platform_store.deleteLocalVault(ref);

  static Future<PickedVaultFile?> pickExternalVaultFile() =>
      platform_store.pickExternalVaultFile();

  /// Imports a picked external `.smrtledg` file into app-managed storage (or keeps direct path)
  /// so subsequent edits auto-save seamlessly.
  static Future<VaultFileRef> registerOrImportExternalVault({
    required PickedVaultFile picked,
    required String displayName,
  }) =>
      platform_store.registerOrImportExternalVault(
        picked: picked,
        displayName: displayName,
      );

  /// Exports/Shares any generated file (`.smrtledg`, `.pdf`, `.csv`).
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
