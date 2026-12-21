import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../constants/accounting_constants.dart';
import '../crypto/smrt_vault_codec.dart';
import 'vault_file_store.dart';

const String _webVaultIndexKey = 'smrt_web_vault_index_v1';
const String _webVaultDataPrefix = 'smrt_web_vault_blob_';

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

Future<List<VaultFileRef>> listLocalVaults() async {
  final index = await _loadIndex();
  final result = index.map((m) {
    return VaultFileRef(
      id: m['id'] as String,
      fileName: m['fileName'] as String,
      displayName: m['displayName'] as String,
      locationHint: 'Browser Encrypted Storage',
      sizeBytes: (m['sizeBytes'] as num?)?.toInt() ?? 0,
      lastModified: DateTime.tryParse(m['lastModified'] as String? ?? '') ??
          DateTime.now(),
      encryptionLabel: m['encryptionLabel'] as String?,
    );
  }).toList();
  result.sort((a, b) => b.lastModified.compareTo(a.lastModified));
  return result;
}

Future<VaultFileRef> createVaultFile({
  required String baseName,
  required String displayName,
  required Uint8List encryptedBytes,
}) async {
  final prefs = await SharedPreferences.getInstance();
  final index = await _loadIndex();
  final safeBase = _sanitizeFileName(baseName);
  final id = '${safeBase}_${DateTime.now().millisecondsSinceEpoch}';
  final fileName = '$safeBase.$kVaultFileExtension';
  String? encLabel;
  try {
    encLabel = SmrtVaultCodec.inspectHeader(encryptedBytes).encryptionLabel;
  } catch (_) {}

  await prefs.setString('$_webVaultDataPrefix$id', base64Encode(encryptedBytes));
  final now = DateTime.now();
  index.add({
    'id': id,
    'fileName': fileName,
    'displayName': displayName,
    'sizeBytes': encryptedBytes.length,
    'lastModified': now.toIso8601String(),
    'encryptionLabel': encLabel,
  });
  await _saveIndex(index);

  return VaultFileRef(
    id: id,
    fileName: fileName,
    displayName: displayName,
    locationHint: 'Browser Encrypted Storage',
    sizeBytes: encryptedBytes.length,
    lastModified: now,
    encryptionLabel: encLabel,
  );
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
}) async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.setString(
    '$_webVaultDataPrefix${ref.id}',
    base64Encode(encryptedBytes),
  );
  final now = DateTime.now();
  final index = await _loadIndex();
  for (final item in index) {
    if (item['id'] == ref.id) {
      item['displayName'] = updatedDisplayName ?? ref.displayName;
      item['sizeBytes'] = encryptedBytes.length;
      item['lastModified'] = now.toIso8601String();
    }
  }
  await _saveIndex(index);
  return ref.copyWith(
    displayName: updatedDisplayName ?? ref.displayName,
    sizeBytes: encryptedBytes.length,
    lastModified: now,
  );
}

Future<void> deleteLocalVault(VaultFileRef ref) async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.remove('$_webVaultDataPrefix${ref.id}');
  final index = await _loadIndex();
  index.removeWhere((m) => m['id'] == ref.id);
  await _saveIndex(index);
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
  return createVaultFile(
    baseName: base.isEmpty ? displayName : base,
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
  await FilePicker.saveFile(
    fileName: fileName,
    bytes: bytes,
    mimeType: mimeType,
    dialogTitle: subject ?? 'Download $fileName',
  );
  return 'Downloaded $fileName';
}
