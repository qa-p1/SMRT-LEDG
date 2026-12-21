import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../constants/accounting_constants.dart';
import '../crypto/smrt_vault_codec.dart';
import 'vault_file_store.dart';

Future<Directory> _vaultsDirectory() async {
  final docs = await getApplicationDocumentsDirectory();
  final dir = Directory(p.join(docs.path, 'SMRT_Vaults'));
  if (!await dir.exists()) {
    await dir.create(recursive: true);
  }
  return dir;
}

String _sanitizeFileName(String raw) {
  final cleaned = raw
      .trim()
      .replaceAll(RegExp(r'[^a-zA-Z0-9_\-\s]'), '')
      .replaceAll(RegExp(r'\s+'), '_');
  if (cleaned.isEmpty) return 'my_ledger';
  return cleaned.length > 48 ? cleaned.substring(0, 48) : cleaned;
}

Future<List<VaultFileRef>> listLocalVaults() async {
  final dir = await _vaultsDirectory();
  final result = <VaultFileRef>[];
  final entities = await dir.list().toList();

  for (final entity in entities) {
    if (entity is! File) continue;
    if (!entity.path.toLowerCase().endsWith('.$kVaultFileExtension')) continue;

    try {
      final stat = await entity.stat();
      final bytes = await entity.readAsBytes();
      String displayName = p.basenameWithoutExtension(entity.path);
      String? encLabel;
      try {
        final header = SmrtVaultCodec.inspectHeader(bytes);
        displayName = header.displayName;
        encLabel = header.encryptionLabel;
      } catch (_) {}

      result.add(
        VaultFileRef(
          id: entity.path,
          fileName: p.basename(entity.path),
          displayName: displayName,
          locationHint: Platform.isIOS
              ? 'On My iPhone · SMRT Ledger'
              : Platform.isAndroid
                  ? 'App Vaults · Local'
                  : entity.parent.path,
          sizeBytes: stat.size,
          lastModified: stat.modified,
          encryptionLabel: encLabel,
        ),
      );
    } catch (_) {
      // Skip unreadable entries cleanly.
    }
  }

  result.sort((a, b) => b.lastModified.compareTo(a.lastModified));
  return result;
}

Future<VaultFileRef> createVaultFile({
  required String baseName,
  required String displayName,
  required Uint8List encryptedBytes,
}) async {
  final dir = await _vaultsDirectory();
  final safeBase = _sanitizeFileName(baseName);
  var candidate = p.join(dir.path, '$safeBase.$kVaultFileExtension');
  var idx = 1;
  while (await File(candidate).exists()) {
    candidate = p.join(dir.path, '${safeBase}_$idx.$kVaultFileExtension');
    idx++;
  }

  await _atomicWrite(candidate, encryptedBytes);
  final stat = await File(candidate).stat();
  String? encLabel;
  try {
    encLabel = SmrtVaultCodec.inspectHeader(encryptedBytes).encryptionLabel;
  } catch (_) {}

  return VaultFileRef(
    id: candidate,
    fileName: p.basename(candidate),
    displayName: displayName,
    locationHint: Platform.isIOS
        ? 'On My iPhone · SMRT Ledger'
        : Platform.isAndroid
            ? 'App Vaults · Local'
            : dir.path,
    sizeBytes: stat.size,
    lastModified: stat.modified,
    encryptionLabel: encLabel,
  );
}

Future<Uint8List> readVaultBytes(VaultFileRef ref) async {
  final file = File(ref.id);
  if (!await file.exists()) {
    throw const FileSystemException('Vault file could not be found on disk.');
  }
  return await file.readAsBytes();
}

Future<VaultFileRef> writeVaultBytes(
  VaultFileRef ref,
  Uint8List encryptedBytes, {
  String? updatedDisplayName,
}) async {
  await _atomicWrite(ref.id, encryptedBytes);
  final stat = await File(ref.id).stat();
  return ref.copyWith(
    displayName: updatedDisplayName ?? ref.displayName,
    sizeBytes: stat.size,
    lastModified: stat.modified,
  );
}

Future<void> _atomicWrite(String targetPath, Uint8List data) async {
  final tmpPath = '$targetPath.tmp';
  final tmpFile = File(tmpPath);
  await tmpFile.writeAsBytes(data, flush: true);
  final target = File(targetPath);
  if (Platform.isWindows && await target.exists()) {
    await target.delete();
  }
  await tmpFile.rename(targetPath);
}

Future<void> deleteLocalVault(VaultFileRef ref) async {
  final file = File(ref.id);
  if (await file.exists()) {
    await file.delete();
  }
}

Future<PickedVaultFile?> pickExternalVaultFile() async {
  final picked = await FilePicker.pickFile(
    dialogTitle: 'Open SMRT Ledger Vault (.$kVaultFileExtension)',
    type: FileType.any,
  );
  if (picked == null) return null;
  final bytes = await picked.readAsBytes();
  return PickedVaultFile(
    fileName: picked.name,
    localPath: picked.path,
    bytes: bytes,
  );
}

Future<VaultFileRef> registerOrImportExternalVault({
  required PickedVaultFile picked,
  required String displayName,
}) async {
  // On desktop, if we have a direct writable path, use it in place as the single source of truth.
  if ((Platform.isMacOS || Platform.isWindows || Platform.isLinux) &&
      picked.localPath != null &&
      picked.localPath!.isNotEmpty) {
    final f = File(picked.localPath!);
    if (await f.exists()) {
      final stat = await f.stat();
      String? encLabel;
      try {
        encLabel = SmrtVaultCodec.inspectHeader(picked.bytes).encryptionLabel;
      } catch (_) {}
      return VaultFileRef(
        id: f.path,
        fileName: p.basename(f.path),
        displayName: displayName,
        locationHint: f.parent.path,
        sizeBytes: stat.size,
        lastModified: stat.modified,
        encryptionLabel: encLabel,
      );
    }
  }

  // On iOS/Android sandbox, copy into App Documents/SMRT_Vaults so edits auto-save cleanly
  // and remain visible in the Files app while preserving easy export/share.
  final baseName = p.basenameWithoutExtension(picked.fileName);
  return createVaultFile(
    baseName: baseName.isEmpty ? displayName : baseName,
    displayName: displayName,
    encryptedBytes: picked.bytes,
  );
}

Future<String> exportOrShareBytes({
  required String fileName,
  required Uint8List bytes,
  required String mimeType,
  String? subject,
  bool preferSaveDialog = false,
}) async {
  if (preferSaveDialog ||
      Platform.isMacOS ||
      Platform.isWindows ||
      Platform.isLinux) {
    try {
      final uri = await FilePicker.saveFile(
        fileName: fileName,
        bytes: bytes,
        mimeType: mimeType,
        dialogTitle: subject ?? 'Save $fileName',
      );
      if (uri != null) {
        return 'Saved $fileName';
      }
    } catch (_) {
      // Fallback to share sheet or temp export below.
    }
  }

  final tempDir = await getTemporaryDirectory();
  final tempFile = File(p.join(tempDir.path, fileName));
  await tempFile.writeAsBytes(bytes, flush: true);

  await SharePlus.instance.share(
    ShareParams(
      files: [XFile(tempFile.path, mimeType: mimeType, name: fileName)],
      subject: subject ?? fileName,
      text: subject,
    ),
  );
  return 'Ready to share $fileName';
}
