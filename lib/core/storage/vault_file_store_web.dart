import 'dart:convert';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../constants/accounting_constants.dart';
import '../crypto/smrt_vault_codec.dart';
import 'vault_file_store.dart';
import 'web_files.dart';

const String _webVaultIndexKey = 'smrt_web_vault_index_v2';

/// Where files were kept before, in local storage.
const String _webVaultDataPrefix = 'smrt_web_vault_blob_';

String _fileKey(String id) => 'file:$id';
String _handleKey(String id) => 'handle:$id';
String _unsavedKey(String id) => 'unsaved:$id';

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
  final safeBase = _sanitizeFileName(baseName);
  final id = '${safeBase}_${DateTime.now().millisecondsSinceEpoch}';
  final fileName = '$safeBase.$kVaultFileExtension';
  String? encLabel;
  try {
    encLabel = SmrtVaultCodec.inspectHeader(encryptedBytes).encryptionLabel;
  } catch (_) {}

  await BrowserStore.put(_fileKey(id), encryptedBytes.toJS);
  await BrowserStore.keep();
  final ref = VaultFileRef(
    id: id,
    fileName: fileName,
    displayName: displayName,
    locationHint: 'In this browser. Download a copy to keep it safe.',
    sizeBytes: encryptedBytes.length,
    lastModified: DateTime.now(),
    encryptionLabel: encLabel,
    canWriteOriginal: false, // On web, remind user to download updated .smrtledg (§3.4)
    isExternalOriginal: false,
    isSampleDemo: isSampleDemo,
    hasUnexportedChanges: !isSampleDemo,
  );
  await rememberRecentVault(ref);
  return ref;
}

Future<Uint8List> readVaultBytes(VaultFileRef ref) async {
  if (await _onComputer(ref) case final file?) return _readFrom(file, ref);
  if (await BrowserStore.bytes(_fileKey(ref.id)) case final bytes?) return bytes;
  final prefs = await SharedPreferences.getInstance();
  final b64 = prefs.getString('$_webVaultDataPrefix${ref.id}');
  if (b64 == null) throw VaultMissingException(ref.fileName);
  final bytes = base64Decode(b64);
  await BrowserStore.put(_fileKey(ref.id), bytes.toJS);
  await prefs.remove('$_webVaultDataPrefix${ref.id}');
  return bytes;
}

/// The file on the computer that [ref] stands for, or null when it is kept in the browser.
Future<ComputerFile?> _onComputer(VaultFileRef ref) async {
  if (!ref.isInFileProvider) return null;
  final handle = await BrowserStore.get(_handleKey(ref.id));
  if (handle == null) throw VaultMissingException(ref.fileName);
  final file = ComputerFile.of(handle);
  if (await file.mayChange()) return file;
  throw StateError('The browser may not use "${ref.fileName}" any more. Open it again and allow it.');
}

Future<Uint8List> _readFrom(ComputerFile file, VaultFileRef ref) async {
  try {
    return await file.read();
  } catch (e) {
    if ('$e'.contains('NotFoundError')) throw VaultMissingException(ref.fileName);
    rethrow;
  }
}

Future<VaultFileRef> writeVaultBytes(
  VaultFileRef ref,
  Uint8List encryptedBytes, {
  String? updatedDisplayName,
  required String expectedDigest,
  bool forceOverwrite = false,
}) async {
  if (!forceOverwrite) {
    // Another browser tab may have the same vault open.
    try {
      if (await fileDigest(await readVaultBytes(ref)) != expectedDigest) {
        throw VaultConflictException(
          VaultConflictKind.changed,
          ref.isInFileProvider
              ? '"${ref.fileName}" was changed on this computer or by another device since you opened it.'
              : '"${ref.fileName}" was changed in another tab since you opened it.',
        );
      }
    } on VaultMissingException catch (e) {
      throw VaultConflictException(VaultConflictKind.missing, '$e');
    }
  }
  final file = await _onComputer(ref);
  if (file != null) {
    await file.write(encryptedBytes);
  } else {
    await BrowserStore.put(_fileKey(ref.id), encryptedBytes.toJS);
  }
  await dropUnsavedCopy(ref);
  final updated = ref.copyWith(
    displayName: updatedDisplayName ?? ref.displayName,
    sizeBytes: encryptedBytes.length,
    lastModified: DateTime.now(),
    hasUnexportedChanges: !ref.canWriteOriginal,
  );
  await rememberRecentVault(updated);
  return updated;
}

/// Changes that could not go to a file on the computer stay in the browser, encrypted.
Future<bool> keepUnsavedCopy(VaultFileRef ref, UnsavedCopy copy) async {
  try {
    // The digest first: 64 letters.
    final both = Uint8List(64 + copy.bytes.length)
      ..setAll(0, ascii.encode(copy.baseDigest.padRight(64)))
      ..setAll(64, copy.bytes);
    await BrowserStore.put(_unsavedKey(ref.id), both.toJS);
    return true;
  } catch (_) {
    return false;
  }
}

Future<UnsavedCopy?> readUnsavedCopy(VaultFileRef ref) async {
  final both = await BrowserStore.bytes(_unsavedKey(ref.id));
  if (both == null) return null;
  return UnsavedCopy(bytes: both.sublist(64), baseDigest: ascii.decode(both.sublist(0, 64)).trim());
}

Future<void> dropUnsavedCopy(VaultFileRef ref) => BrowserStore.remove(_unsavedKey(ref.id));
Future<void> clearSharedFiles() async {}
Future<void> discardPickedCopy(String? path) async {}

/// Files on the computer that were chosen, until one is opened and its permission is kept.
final Map<String, ComputerFile> _chosen = {};
ComputerFile? _opened;

Future<PickedVaultFile> _picked(ComputerFile file) async {
  // The same file again must not become a second one in the list.
  String? known;
  for (final m in await _loadIndex()) {
    if (m['platformHandle'] == null) continue;
    final handle = await BrowserStore.get(_handleKey(m['id'] as String));
    if (handle != null && await ComputerFile.of(handle).isSame(file)) known = m['id'] as String;
  }
  final id = known ?? 'computer_${DateTime.now().millisecondsSinceEpoch}';
  _chosen[id] = file;
  return PickedVaultFile(
    fileName: file.handle.name,
    bytes: await file.read(),
    platformHandle: id,
    stableId: id,
    canWriteOriginal: true,
  );
}

Future<PickedVaultFile?> takeOpenedFile() async {
  final file = _opened;
  _opened = null;
  return file == null ? null : _picked(file);
}

void onFileOpened(void Function() handler) => ComputerFile.onOpened((file) {
      _opened = file;
      handler();
    });
String describeFileError(Object e) => '$e';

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
  for (final key in [_fileKey(ref.id), _handleKey(ref.id), _unsavedKey(ref.id)]) {
    await BrowserStore.remove(key);
  }
  await forgetRecentVault(ref.id);
}

Future<PickedVaultFile?> pickExternalVaultFile() async {
  if (ComputerFile.isSupported) {
    final file = await ComputerFile.pick();
    if (file == null) return null;
    // Right after the tap on the file, since a browser does not let the page ask later.
    await file.mayChange();
    return _picked(file);
  }
  final picked = await FilePicker.pickFile(
    dialogTitle: 'Open a SMRT Ledger file (.$kVaultFileExtension)',
    type: FileType.any,
  );
  if (picked == null) return null;
  final bytes = await picked.readAsBytes();
  return PickedVaultFile(
    fileName: picked.name,
    bytes: bytes,
    canWriteOriginal: false,
  );
}

Future<VaultFileRef> registerOrImportExternalVault({
  required PickedVaultFile picked,
  required String displayName,
}) async {
  final chosen = _chosen.remove(picked.platformHandle);
  if (chosen != null && await chosen.mayChange()) {
    await BrowserStore.put(_handleKey(picked.stableId!), chosen.handle);
    final ref = VaultFileRef(
      id: picked.stableId!,
      fileName: picked.fileName,
      displayName: displayName,
      locationHint: 'Your file on this computer',
      sizeBytes: picked.bytes.length,
      lastModified: DateTime.now(),
      encryptionLabel: SmrtVaultCodec.inspectHeader(picked.bytes).encryptionLabel,
      isExternalOriginal: true,
      platformHandle: picked.platformHandle,
    );
    await rememberRecentVault(ref);
    return ref;
  }
  final base = picked.fileName.replaceAll(
    RegExp(r'\.smrtledg$', caseSensitive: false),
    '',
  );
  final ref = await createVaultFile(
    baseName: base.isEmpty ? displayName : base,
    displayName: displayName,
    encryptedBytes: picked.bytes,
  );
  final external = ref.copyWith(
    isExternalOriginal: true,
    canWriteOriginal: false,
    hasUnexportedChanges: false,
  );
  await rememberRecentVault(external);
  return external;
}

Future<String?> exportOrShareBytes({
  required String fileName,
  required Uint8List bytes,
  required String mimeType,
  String? subject,
  String? text,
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

bool canShowInFolder(VaultFileRef ref) => false;

Future<void> showInFolder(VaultFileRef ref) async {}
