import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../constants/accounting_constants.dart';
import '../crypto/smrt_vault_codec.dart';
import 'vault_file_store.dart';

const String _webVaultIndexKey = 'smrt_web_vault_index_v2';
const String _webVaultDataPrefix = 'smrt_web_vault_blob_';

String currentDeviceName() => 'Web Browser';

String _sanitizeFileName(String raw) {
  final cleaned = raw
      .trim()
      .replaceAll(RegExp(r'[^a-zA-Z0-9_\-\s]'), '')
      .replaceAll(RegExp(r'\s+'), '_');
  if (cleaned.isEmpty) return 'my_ledger';
  return cleaned.length > 48 ? cleaned.substring(0, 48) : cleaned;
}

Future<List<Map<String, dynamic>>> _loadIndex() async {
  final prefs = await SharedPreferences.getInstance();
  final raw = prefs.getString(_webVaultIndexKey);
  if (raw == null || raw.isEmpty) return [];
  final decoded = jsonDecode(raw);
  if (decoded is List) {
    return decoded.whereType<Map<String, dynamic>>().toList();
  }
  return [];
}

Future<void> _saveIndex(List<Map<String, dynamic>> index) async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.setString(_webVaultIndexKey, jsonEncode(index));
}

Future<void> rememberRecentVault(VaultFileRef ref) async {
  final index = await _loadIndex();
  final idx = index.indexWhere((m) => m['id'] == ref.id);
  final entry = ref.toRecentJson();
  if (idx >= 0) {
    index[idx] = entry;
  } else {
    index.add(entry);
  }
  await _saveIndex(index);
}

Future<void> forgetRecentVault(String vaultId) async {
  final index = await _loadIndex();
  index.removeWhere((m) => m['id'] == vaultId);
  await _saveIndex(index);
}

Future<List<VaultFileRef>> listLocalVaults() async {
  final index = await _loadIndex();
  final result = index.map(VaultFileRef.fromRecentJson).toList()
    ..sort((a, b) => b.lastModified.compareTo(a.lastModified));
  return result;
}

Future<VaultFileRef> createVaultFile({
  required String baseName,
  required String displayName,
  required Uint8List encryptedBytes,
  bool isSampleDemo = false,
}) async {
  final prefs = await SharedPreferences.getInstance();
  final safeBase = _sanitizeFileName(baseName);
  final id = '${safeBase}_${DateTime.now().millisecondsSinceEpoch}';
  final fileName = '$safeBase.$kVaultFileExtension';
  String? encLabel;
  try {
    encLabel = SmrtVaultCodec.inspectHeader(encryptedBytes).encryptionLabel;
  } catch (_) {}

  await prefs.setString('$_webVaultDataPrefix$id', base64Encode(encryptedBytes));
  final ref = VaultFileRef(
    id: id,
    fileName: fileName,
    displayName: displayName,
    locationHint: 'Browser Encrypted Storage',
    sizeBytes: encryptedBytes.length,
    lastModified: DateTime.now(),
    encryptionLabel: encLabel,
    canWriteOriginal: false, // On web, remind user to download updated .smrtledg (§3.4)
    isExternalOriginal: false,
    isSampleDemo: isSampleDemo,
  );
  await rememberRecentVault(ref);
  return ref;
}

Future<Uint8List> readVaultBytes(VaultFileRef ref) async {
  final prefs = await SharedPreferences.getInstance();
  final b64 = prefs.getString('$_webVaultDataPrefix${ref.id}');
  if (b64 == null) {
    throw StateError('Encrypted vault blob not found in browser storage.');
  }
  return Uint8List.fromList(base64Decode(b64));
}

Future<VaultFileRef> writeVaultBytes(
  VaultFileRef ref,
  Uint8List encryptedBytes, {
  String? updatedDisplayName,
  int? expectedSizeBytes,
  DateTime? expectedLastModified,
  bool forceOverwrite = false,
}) async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.setString(
    '$_webVaultDataPrefix${ref.id}',
    base64Encode(encryptedBytes),
  );
  final updated = ref.copyWith(
    displayName: updatedDisplayName ?? ref.displayName,
    sizeBytes: encryptedBytes.length,
    lastModified: DateTime.now(),
  );
  await rememberRecentVault(updated);
  return updated;
}

Future<String> saveV1Backup(VaultFileRef ref, Uint8List originalV1Bytes) async {
  await exportOrShareBytes(
    fileName: '${ref.fileName}.v1.bak',
    bytes: originalV1Bytes,
    mimeType: 'application/octet-stream',
  );
  return '${ref.fileName}.v1.bak';
}

Future<VaultLockMarker?> readLockMarker(VaultFileRef ref) async => null;
Future<void> writeLockMarker(VaultFileRef ref, VaultLockMarker marker) async {}
Future<void> removeLockMarker(VaultFileRef ref) async {}

Future<void> deleteLocalVault(VaultFileRef ref) async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.remove('$_webVaultDataPrefix${ref.id}');
  await forgetRecentVault(ref.id);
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
    bytes: bytes,
    canWriteOriginal: false,
    lastModified: DateTime.now(),
  );
}

Future<VaultFileRef> registerOrImportExternalVault({
  required PickedVaultFile picked,
  required String displayName,
}) async {
  final base = picked.fileName.replaceAll(
    RegExp(r'\.smrtledg$', caseSensitive: false),
    '',
  );
  final ref = await createVaultFile(
    baseName: base.isEmpty ? displayName : base,
    displayName: displayName,
    encryptedBytes: picked.bytes,
  );
  final external = ref.copyWith(isExternalOriginal: true, canWriteOriginal: false);
  await rememberRecentVault(external);
  return external;
}

Future<String> exportOrShareBytes({
  required String fileName,
  required Uint8List bytes,
  required String mimeType,
  String? subject,
  bool preferSaveDialog = false,
}) async {
  await FilePicker.saveFile(
    fileName: fileName,
    bytes: bytes,
    mimeType: mimeType,
    dialogTitle: subject ?? 'Download $fileName',
  );
  return 'Downloaded $fileName';
}
