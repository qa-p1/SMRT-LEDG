import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../constants/accounting_constants.dart';
import '../crypto/smrt_vault_codec.dart';
import 'vault_file_store.dart';

const MethodChannel _portableChannel = MethodChannel('com.smrtledger/portable_file');
const String _kRecentVaultsPrefKey = 'smrt_recent_vaults_v2';

String currentDeviceName() {
  try {
    final host = Platform.localHostname.trim();
    if (host.isNotEmpty) return host;
  } catch (_) {}
  if (Platform.isIOS) return 'iPhone / iPad';
  if (Platform.isAndroid) return 'Android Device';
  if (Platform.isMacOS) return 'Mac';
  if (Platform.isWindows) return 'Windows PC';
  if (Platform.isLinux) return 'Linux Desktop';
  return 'SMRT Device';
}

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

Future<Map<String, VaultFileRef>> _loadRecentMap() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kRecentVaultsPrefKey);
    if (raw == null || raw.isEmpty) return {};
    final list = jsonDecode(raw) as List;
    final map = <String, VaultFileRef>{};
    for (final item in list.whereType<Map<String, dynamic>>()) {
      final ref = VaultFileRef.fromRecentJson(item);
      map[ref.id] = ref;
    }
    return map;
  } catch (_) {
    return {};
  }
}

Future<void> _saveRecentMap(Map<String, VaultFileRef> map) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final list = map.values.map((r) => r.toRecentJson()).toList();
    await prefs.setString(_kRecentVaultsPrefKey, jsonEncode(list));
  } catch (_) {}
}

Future<void> rememberRecentVault(VaultFileRef ref) async {
  final map = await _loadRecentMap();
  map[ref.id] = ref;
  await _saveRecentMap(map);
}

Future<void> forgetRecentVault(String vaultId) async {
  final map = await _loadRecentMap();
  map.remove(vaultId);
  await _saveRecentMap(map);
}

Future<List<VaultFileRef>> listLocalVaults() async {
  final recents = await _loadRecentMap();
  final result = <String, VaultFileRef>{};

  // 1. Include device-local remembered external vaults (still accessible)
  for (final ref in recents.values) {
    if (ref.platformHandle != null && ref.platformHandle!.isNotEmpty) {
      result[ref.id] = ref;
    } else if (await File(ref.id).exists()) {
      final stat = await File(ref.id).stat();
      result[ref.id] = ref.copyWith(
        sizeBytes: stat.size,
        lastModified: stat.modified,
      );
    }
  }

  // 2. Scan app Documents/SMRT_Vaults directory
  try {
    final dir = await _vaultsDirectory();
    final entities = await dir.list().toList();
    for (final entity in entities) {
      if (entity is! File) continue;
      if (!entity.path.toLowerCase().endsWith('.$kVaultFileExtension')) continue;
      if (result.containsKey(entity.path)) continue;

      try {
        final stat = await entity.stat();
        final bytes = await entity.readAsBytes();
        String displayName = p.basenameWithoutExtension(entity.path);
        String? encLabel;
        try {
          final header = SmrtVaultCodec.inspectHeader(bytes);
          if (header.legacyDisplayName != null &&
              header.legacyDisplayName!.isNotEmpty) {
            displayName = header.legacyDisplayName!;
          }
          encLabel = header.encryptionLabel;
        } catch (_) {}

        result[entity.path] = VaultFileRef(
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
          canWriteOriginal: true,
          isSampleDemo: entity.path.contains('demo'),
        );
      } catch (_) {}
    }
  } catch (_) {}

  final list = result.values.toList()
    ..sort((a, b) => b.lastModified.compareTo(a.lastModified));
  return list;
}

Future<VaultFileRef> createVaultFile({
  required String baseName,
  required String displayName,
  required Uint8List encryptedBytes,
  bool isSampleDemo = false,
}) async {
  final dir = await _vaultsDirectory();
  final safeBase = _sanitizeFileName(baseName);
  var candidate = p.join(dir.path, '$safeBase.$kVaultFileExtension');
  var idx = 1;
  while (await File(candidate).exists()) {
    candidate = p.join(dir.path, '${safeBase}_$idx.$kVaultFileExtension');
    idx++;
  }

  await atomicWriteFile(candidate, encryptedBytes);
  final stat = await File(candidate).stat();
  String? encLabel;
  try {
    encLabel = SmrtVaultCodec.inspectHeader(encryptedBytes).encryptionLabel;
  } catch (_) {}

  final ref = VaultFileRef(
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
    canWriteOriginal: true,
    isExternalOriginal: false,
    isSampleDemo: isSampleDemo,
  );
  await rememberRecentVault(ref);
  return ref;
}

Future<Uint8List> readVaultBytes(VaultFileRef ref) async {
  if (ref.platformHandle != null && ref.platformHandle!.isNotEmpty) {
    if (Platform.isAndroid) {
      final bytes = await _portableChannel.invokeMethod<Uint8List>(
        'readUri',
        {'uri': ref.platformHandle},
      );
      if (bytes == null) {
        throw const FileSystemException('Could not read SAF vault URI.');
      }
      return bytes;
    }
    if (Platform.isIOS) {
      final bytes = await _portableChannel.invokeMethod<Uint8List>(
        'readBookmark',
        {'bookmark': ref.platformHandle},
      );
      if (bytes == null) {
        throw const FileSystemException('Could not read security-scoped bookmark.');
      }
      return bytes;
    }
  }
  final file = File(ref.id);
  if (!await file.exists()) {
    throw const FileSystemException('Vault file could not be found on disk.');
  }
  return file.readAsBytes();
}

Future<VaultFileRef> writeVaultBytes(
  VaultFileRef ref,
  Uint8List encryptedBytes, {
  String? updatedDisplayName,
  int? expectedSizeBytes,
  DateTime? expectedLastModified,
  bool forceOverwrite = false,
}) async {
  // 1. Native Android SAF URI write-back
  if (ref.platformHandle != null && ref.platformHandle!.isNotEmpty && Platform.isAndroid) {
    if (!forceOverwrite && expectedSizeBytes != null) {
      try {
        final stat = await _portableChannel.invokeMapMethod<String, dynamic>(
          'statUri',
          {'uri': ref.platformHandle},
        );
        if (stat != null) {
          final diskSize = (stat['sizeBytes'] as num?)?.toInt() ?? expectedSizeBytes;
          final diskModMs = (stat['lastModifiedMs'] as num?)?.toInt();
          final diskMod = diskModMs != null
              ? DateTime.fromMillisecondsSinceEpoch(diskModMs)
              : ref.lastModified;
          if (diskSize != expectedSizeBytes ||
              (expectedLastModified != null &&
                  diskMod.difference(expectedLastModified).inSeconds.abs() > 2)) {
            throw VaultConflictException(
              message: 'This vault file was modified outside SMRT Ledger.',
              diskSizeBytes: diskSize,
              diskModifiedAt: diskMod,
            );
          }
        }
      } catch (e) {
        if (e is VaultConflictException) rethrow;
      }
    }
    final res = await _portableChannel.invokeMapMethod<String, dynamic>(
      'writeUri',
      {'uri': ref.platformHandle, 'bytes': encryptedBytes},
    );
    final modMs = (res?['lastModifiedMs'] as num?)?.toInt();
    final updated = ref.copyWith(
      displayName: updatedDisplayName ?? ref.displayName,
      sizeBytes: encryptedBytes.length,
      lastModified: modMs != null
          ? DateTime.fromMillisecondsSinceEpoch(modMs)
          : DateTime.now(),
      canWriteOriginal: true,
    );
    await rememberRecentVault(updated);
    return updated;
  }

  // 2. Native iOS Security-Scoped Bookmark write-back
  if (ref.platformHandle != null && ref.platformHandle!.isNotEmpty && Platform.isIOS) {
    if (!forceOverwrite && expectedSizeBytes != null) {
      try {
        final stat = await _portableChannel.invokeMapMethod<String, dynamic>(
          'statBookmark',
          {'bookmark': ref.platformHandle},
        );
        if (stat != null) {
          final diskSize = (stat['sizeBytes'] as num?)?.toInt() ?? expectedSizeBytes;
          final diskModMs = (stat['lastModifiedMs'] as num?)?.toInt();
          final diskMod = diskModMs != null
              ? DateTime.fromMillisecondsSinceEpoch(diskModMs)
              : ref.lastModified;
          if (diskSize != expectedSizeBytes ||
              (expectedLastModified != null &&
                  diskMod.difference(expectedLastModified).inSeconds.abs() > 2)) {
            throw VaultConflictException(
              message: 'This vault file was modified on another device or in Files/iCloud.',
              diskSizeBytes: diskSize,
              diskModifiedAt: diskMod,
            );
          }
        }
      } catch (e) {
        if (e is VaultConflictException) rethrow;
      }
    }
    final res = await _portableChannel.invokeMapMethod<String, dynamic>(
      'writeBookmark',
      {'bookmark': ref.platformHandle, 'bytes': encryptedBytes},
    );
    final modMs = (res?['lastModifiedMs'] as num?)?.toInt();
    final updated = ref.copyWith(
      displayName: updatedDisplayName ?? ref.displayName,
      sizeBytes: encryptedBytes.length,
      lastModified: modMs != null
          ? DateTime.fromMillisecondsSinceEpoch(modMs)
          : DateTime.now(),
      canWriteOriginal: true,
    );
    await rememberRecentVault(updated);
    return updated;
  }

  // 3. Direct filesystem atomic write + Conflict detection (§3.4 & §5 #8/#10)
  final target = File(ref.id);
  if (!forceOverwrite && await target.exists()) {
    final stat = await target.stat();
    final sizeChanged = expectedSizeBytes != null && stat.size != expectedSizeBytes;
    final mtimeChanged = expectedLastModified != null &&
        stat.modified.difference(expectedLastModified).inSeconds.abs() > 1;
    if (sizeChanged || mtimeChanged) {
      throw VaultConflictException(
        message:
            'The file "${ref.fileName}" was modified elsewhere since you opened it.',
        diskSizeBytes: stat.size,
        diskModifiedAt: stat.modified,
      );
    }
  }

  await atomicWriteFile(ref.id, encryptedBytes);
  final stat = await target.stat();
  final updated = ref.copyWith(
    displayName: updatedDisplayName ?? ref.displayName,
    sizeBytes: stat.size,
    lastModified: stat.modified,
  );
  await rememberRecentVault(updated);
  return updated;
}

/// Atomic temp-file write + flush + rename so a mid-save crash leaves the previous file intact (§5 #10).
Future<void> atomicWriteFile(String targetPath, Uint8List data) async {
  final tmpPath = '$targetPath.${DateTime.now().microsecondsSinceEpoch}.tmp';
  final tmpFile = File(tmpPath);
  try {
    await tmpFile.writeAsBytes(data, flush: true);
    final target = File(targetPath);
    if (Platform.isWindows && await target.exists()) {
      await target.delete();
    }
    await tmpFile.rename(targetPath);
  } catch (e) {
    try {
      if (await tmpFile.exists()) await tmpFile.delete();
    } catch (_) {}
    rethrow;
  }
}

Future<String> saveV1Backup(VaultFileRef ref, Uint8List originalV1Bytes) async {
  if (ref.platformHandle == null || ref.platformHandle!.isEmpty) {
    final bakPath = '${ref.id}.v1.bak';
    await atomicWriteFile(bakPath, originalV1Bytes);
    return bakPath;
  }
  final dir = await _vaultsDirectory();
  final bakPath = p.join(dir.path, '${ref.fileName}.v1.bak');
  await atomicWriteFile(bakPath, originalV1Bytes);
  return bakPath;
}

String? _lockPathFor(VaultFileRef ref) {
  if (ref.platformHandle != null && ref.platformHandle!.isNotEmpty) return null;
  if (ref.id.isEmpty) return null;
  return '${ref.id}.$kVaultLockExtension';
}

Future<VaultLockMarker?> readLockMarker(VaultFileRef ref) async {
  final lockPath = _lockPathFor(ref);
  if (lockPath == null) return null;
  final f = File(lockPath);
  if (!await f.exists()) return null;
  try {
    final decoded = jsonDecode(await f.readAsString());
    if (decoded is Map<String, dynamic>) {
      return VaultLockMarker.fromJson(decoded);
    }
  } catch (_) {}
  return null;
}

Future<void> writeLockMarker(VaultFileRef ref, VaultLockMarker marker) async {
  final lockPath = _lockPathFor(ref);
  if (lockPath == null) return;
  try {
    await File(lockPath).writeAsString(jsonEncode(marker.toJson()), flush: true);
  } catch (_) {}
}

Future<void> removeLockMarker(VaultFileRef ref) async {
  final lockPath = _lockPathFor(ref);
  if (lockPath == null) return;
  try {
    final f = File(lockPath);
    if (await f.exists()) await f.delete();
  } catch (_) {}
}

Future<void> deleteLocalVault(VaultFileRef ref) async {
  await removeLockMarker(ref);
  await forgetRecentVault(ref.id);
  if (ref.platformHandle == null || ref.platformHandle!.isEmpty) {
    final file = File(ref.id);
    if (await file.exists()) {
      await file.delete();
    }
  }
}

Future<PickedVaultFile?> pickExternalVaultFile() async {
  // Prefer native SAF / Security-Scoped Bookmark picker on Android & iOS for true write-back (§3.4)
  if (Platform.isAndroid || Platform.isIOS) {
    try {
      final res = await _portableChannel.invokeMapMethod<String, dynamic>(
        'pickExternalFile',
      );
      if (res == null) return null;
      final bytes = res['bytes'] as Uint8List?;
      if (bytes == null) return null;
      final handle = (res['uri'] as String?) ?? (res['bookmark'] as String?);
      final modMs = (res['lastModifiedMs'] as num?)?.toInt();
      return PickedVaultFile(
        fileName: (res['fileName'] as String?) ?? 'vault.$kVaultFileExtension',
        platformHandle: handle,
        canWriteOriginal: (res['canWrite'] as bool?) ?? false,
        lastModified: modMs != null
            ? DateTime.fromMillisecondsSinceEpoch(modMs)
            : DateTime.now(),
        bytes: bytes,
      );
    } catch (_) {
      // Graceful fallback to FilePicker if native channel unavailable (e.g. unit test environment)
    }
  }

  final picked = await FilePicker.pickFile(
    dialogTitle: 'Open SMRT Ledger Vault (.$kVaultFileExtension)',
    type: FileType.any,
  );
  if (picked == null) return null;
  final bytes = await picked.readAsBytes();
  DateTime mod = DateTime.now();
  var writable = false;
  if (picked.path != null && picked.path!.isNotEmpty) {
    final f = File(picked.path!);
    if (await f.exists()) {
      mod = (await f.stat()).modified;
      writable = Platform.isMacOS || Platform.isWindows || Platform.isLinux;
    }
  }
  return PickedVaultFile(
    fileName: picked.name,
    localPath: picked.path,
    canWriteOriginal: writable,
    lastModified: mod,
    bytes: bytes,
  );
}

Future<VaultFileRef> registerOrImportExternalVault({
  required PickedVaultFile picked,
  required String displayName,
}) async {
  String? encLabel;
  try {
    encLabel = SmrtVaultCodec.inspectHeader(picked.bytes).encryptionLabel;
  } catch (_) {}

  // 1. Android SAF persistable URI / iOS Security-Scoped Bookmark -> writes back to ORIGINAL file!
  if (picked.platformHandle != null && picked.platformHandle!.isNotEmpty) {
    final ref = VaultFileRef(
      id: picked.platformHandle!,
      fileName: picked.fileName,
      displayName: displayName,
      locationHint: Platform.isIOS
          ? 'Files / iCloud Drive (In-Place)'
          : 'Storage Access Framework (In-Place)',
      sizeBytes: picked.bytes.length,
      lastModified: picked.lastModified,
      encryptionLabel: encLabel,
      canWriteOriginal: picked.canWriteOriginal,
      isExternalOriginal: true,
      platformHandle: picked.platformHandle,
    );
    await rememberRecentVault(ref);
    return ref;
  }

  // 2. Desktop (macOS / Windows / Linux) -> edits original file directly in place!
  if ((Platform.isMacOS || Platform.isWindows || Platform.isLinux) &&
      picked.localPath != null &&
      picked.localPath!.isNotEmpty) {
    final f = File(picked.localPath!);
    if (await f.exists()) {
      final stat = await f.stat();
      final ref = VaultFileRef(
        id: f.path,
        fileName: p.basename(f.path),
        displayName: displayName,
        locationHint: f.parent.path,
        sizeBytes: stat.size,
        lastModified: stat.modified,
        encryptionLabel: encLabel,
        canWriteOriginal: true,
        isExternalOriginal: true,
      );
      await rememberRecentVault(ref);
      return ref;
    }
  }

  // 3. Fallback when provider disallows direct write-back -> copy locally & flag canWriteOriginal = false
  // so the UI keeps the persistent "Not saved to original — Export now" banner (§3.4)!
  final baseName = p.basenameWithoutExtension(picked.fileName);
  final localCopy = await createVaultFile(
    baseName: baseName.isEmpty ? displayName : baseName,
    displayName: displayName,
    encryptedBytes: picked.bytes,
  );
  final flagged = localCopy.copyWith(
    canWriteOriginal: false,
    isExternalOriginal: true,
  );
  await rememberRecentVault(flagged);
  return flagged;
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
    } catch (_) {}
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
