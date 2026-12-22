import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show listEquals;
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
    if (ref.isInFileProvider) {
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
              ? 'Files app · On My iPhone · SMRT Ledger'
              : Platform.isAndroid
                  ? 'On this device'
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

  final unsaved = await _unsavedFileNames();
  final list = [
    for (final ref in result.values)
      ref.copyWith(hasUnsavedCopy: unsaved.any((n) => n.startsWith(_unsavedPrefix(ref)))),
  ]..sort((a, b) => b.lastModified.compareTo(a.lastModified));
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
        ? 'Files app · On My iPhone · SMRT Ledger'
        : Platform.isAndroid
            ? 'On this device'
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

/// Reads and replaces one file, wherever it lives.
abstract interface class _FileAccess {
  factory _FileAccess(VaultFileRef ref) => ref.isInFileProvider
      ? _ProviderAccess(ref)
      : _PathAccess(ref);

  Future<Uint8List> read();

  /// Returns the new platform handle, if the platform issued one.
  Future<String?> write(Uint8List bytes);
}

/// A file at a path: desktop files, and vaults inside the app's own folder.
class _PathAccess implements _FileAccess {
  final VaultFileRef ref;
  _PathAccess(this.ref);

  @override
  Future<Uint8List> read() async {
    final file = File(ref.id);
    if (!await file.exists() && !await _recoverInterruptedReplace(ref.id)) {
      throw VaultMissingException(ref.fileName);
    }
    return file.readAsBytes();
  }

  @override
  Future<String?> write(Uint8List bytes) async {
    await atomicWriteFile(ref.id, bytes);
    return null;
  }
}

/// A file the user picked on a phone: an Android document URI or an iOS security-scoped bookmark.
class _ProviderAccess implements _FileAccess {
  final VaultFileRef ref;
  _ProviderAccess(this.ref);

  @override
  Future<Uint8List> read() async {
    try {
      final bytes = await _portableChannel.invokeMethod<Uint8List>(
        'readFile',
        {'handle': ref.platformHandle},
      );
      if (bytes == null) throw FileSystemException('Could not read the file.', ref.fileName);
      return bytes;
    } on PlatformException catch (e) {
      if (e.code == 'MISSING') throw VaultMissingException(ref.fileName);
      if (e.code == 'DENIED') {
        throw FileSystemException(
          'This device no longer lets SMRT Ledger use this file. Open it again with "Open file"',
          ref.fileName,
        );
      }
      throw FileSystemException(e.message ?? 'Could not read the file', ref.fileName);
    }
  }

  @override
  Future<String?> write(Uint8List bytes) async {
    try {
      final res = await _portableChannel.invokeMapMethod<String, dynamic>(
        'writeFile',
        {'handle': ref.platformHandle, 'bytes': bytes},
      );
      return res?['handle'] as String?;
    } on PlatformException catch (e) {
      if (e.code == 'MISSING') throw VaultMissingException(ref.fileName);
      throw FileSystemException(e.message ?? 'Could not write the file', ref.fileName);
    }
  }
}

Future<Uint8List> readVaultBytes(VaultFileRef ref) => _FileAccess(ref).read();

Future<VaultFileRef> writeVaultBytes(
  VaultFileRef ref,
  Uint8List encryptedBytes, {
  String? updatedDisplayName,
  required String expectedDigest,
  bool forceOverwrite = false,
}) async {
  // The content is compared, not the size and date: dates are missing or wrong with some
  // providers, and a sync service can touch a file without changing it.
  Object? problem;
  String? current;
  var cutShortByUs = false;
  try {
    final bytes = await _FileAccess(ref).read();
    current = await fileDigest(bytes);
    if (current != expectedDigest && ref.isInFileProvider) {
      cutShortByUs = (await readUnsavedCopy(ref))?.wasCutShortAs(bytes) ?? false;
    }
  } catch (e) {
    problem = e;
  }
  if (!forceOverwrite && !cutShortByUs && current != expectedDigest) {
    if (problem is VaultMissingException) {
      throw VaultConflictException(VaultConflictKind.missing, '$problem');
    }
    if (problem != null) {
      throw VaultConflictException(
        VaultConflictKind.cannotCheck,
        'Could not check whether "${ref.fileName}" was changed on another device, so it was not saved. (${describeFileError(problem)})',
      );
    }
    throw VaultConflictException(
      VaultConflictKind.changed,
      '"${ref.fileName}" was changed somewhere else since you opened it.',
    );
  }

  var saved = ref;
  if (ref.isInFileProvider) {
    // A provider may stop half way through a write, which would leave a damaged file. Keep a full
    // copy here first, so the next open can finish the job.
    await keepUnsavedCopy(ref, UnsavedCopy(bytes: encryptedBytes, baseDigest: current ?? ''));
    final handle = await _FileAccess(ref).write(encryptedBytes);
    saved = ref.copyWith(platformHandle: handle);
    if (!listEquals(await _FileAccess(saved).read(), encryptedBytes)) {
      throw FileSystemException('The file was not written completely', ref.fileName);
    }
  } else {
    await _FileAccess(ref).write(encryptedBytes);
  }
  await dropUnsavedCopy(ref);

  saved = saved.copyWith(
    displayName: updatedDisplayName,
    sizeBytes: encryptedBytes.length,
    lastModified: DateTime.now(),
    hasUnexportedChanges: !ref.canWriteOriginal,
  );
  await rememberRecentVault(saved);
  return saved;
}

/// The part of a file error a user can act on, without paths and error numbers.
String describeFileError(Object e) {
  if (e is! FileSystemException) return '$e';
  final reason = e.osError?.message.trim();
  return (reason != null && reason.isNotEmpty) ? reason : e.message;
}

/// Writes a temporary file next to the target, then replaces the target with it in one step, so a
/// crash leaves either the old file or the new one (§5 #10). `rename` replaces an existing file on
/// every platform, Windows included; never delete the target first.
Future<void> atomicWriteFile(String targetPath, Uint8List data) async {
  final tmpFile = File('$targetPath.${DateTime.now().microsecondsSinceEpoch}.tmp');
  try {
    await tmpFile.writeAsBytes(data, flush: true);
    for (var attempt = 1;; attempt++) {
      try {
        await tmpFile.rename(targetPath);
        return;
      } on FileSystemException {
        // On Windows a virus scanner or sync tool can hold the file open for a moment.
        if (attempt == 5) rethrow;
        await Future<void>.delayed(Duration(milliseconds: 40 * attempt));
      }
    }
  } catch (e) {
    try {
      if (await tmpFile.exists()) await tmpFile.delete();
    } catch (_) {}
    rethrow;
  }
}

/// v0.1 on Windows deleted the original before renaming the temporary file. If it was stopped in
/// between, the temporary file is the only copy left. Puts the newest complete one back.
Future<bool> _recoverInterruptedReplace(String path) async {
  final dir = File(path).parent;
  if (!await dir.exists()) return false;
  final candidates = <String>[];
  await for (final e in dir.list()) {
    final name = p.basename(e.path);
    if (e is File && name.startsWith('${p.basename(path)}.') && name.endsWith('.tmp')) {
      candidates.add(e.path);
    }
  }
  candidates.sort();
  for (final c in candidates.reversed) {
    try {
      SmrtVaultCodec.inspectHeader(await File(c).readAsBytes());
      await File(c).rename(path);
      return true;
    } catch (_) {}
  }
  return false;
}

// Unsaved copies: `<which file>_<digest of the file they were made to>.smrtledg`, in the app's
// private folder. One per file; the bytes are an encrypted vault like any other.

Future<Directory> _unsavedDirectory() async => Directory(
      p.join((await getApplicationSupportDirectory()).path, 'SMRT_Unsaved'),
    );

String _unsavedPrefix(VaultFileRef ref) =>
    '${vaultDigest(utf8.encode(ref.id)).substring(0, 32)}_';

Future<List<String>> _unsavedFileNames() async {
  try {
    final dir = await _unsavedDirectory();
    if (!await dir.exists()) return const [];
    return [
      for (final e in await dir.list().toList())
        if (p.extension(e.path) == '.$kVaultFileExtension') p.basename(e.path),
    ];
  } catch (_) {
    return const [];
  }
}

Future<bool> keepUnsavedCopy(VaultFileRef ref, UnsavedCopy copy) async {
  try {
    final dir = await _unsavedDirectory();
    await dir.create(recursive: true);
    final name = '${_unsavedPrefix(ref)}${copy.baseDigest}.$kVaultFileExtension';
    final older = await _unsavedFileNames();
    await atomicWriteFile(p.join(dir.path, name), copy.bytes);
    for (final n in older) {
      if (n != name && n.startsWith(_unsavedPrefix(ref))) await File(p.join(dir.path, n)).delete();
    }
    return true;
  } catch (_) {
    return false;
  }
}

Future<UnsavedCopy?> readUnsavedCopy(VaultFileRef ref) async {
  final prefix = _unsavedPrefix(ref);
  for (final name in await _unsavedFileNames()) {
    if (!name.startsWith(prefix)) continue;
    return UnsavedCopy(
      bytes: await File(p.join((await _unsavedDirectory()).path, name)).readAsBytes(),
      baseDigest: p.basenameWithoutExtension(name).substring(prefix.length),
    );
  }
  return null;
}

Future<void> dropUnsavedCopy(VaultFileRef ref) async {
  for (final name in await _unsavedFileNames()) {
    if (!name.startsWith(_unsavedPrefix(ref))) continue;
    try {
      await File(p.join((await _unsavedDirectory()).path, name)).delete();
    } catch (_) {}
  }
}

Future<String> saveV1Backup(VaultFileRef ref, Uint8List originalV1Bytes) async {
  if (!ref.isInFileProvider) {
    final bakPath = '${ref.id}.v1.bak';
    await atomicWriteFile(bakPath, originalV1Bytes);
    return bakPath;
  }
  final dir = await _vaultsDirectory();
  final bakPath = p.join(dir.path, '${ref.fileName}.v1.bak');
  await atomicWriteFile(bakPath, originalV1Bytes);
  return bakPath;
}

/// Null for a file picked on a phone: iOS and Android give access to that one file only, so a
/// marker cannot be put next to it. The check before every save covers that case.
String? _lockPathFor(VaultFileRef ref) {
  if (ref.isInFileProvider) return null;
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
  await dropUnsavedCopy(ref);
  if (!ref.isInFileProvider) {
    final file = File(ref.id);
    if (await file.exists()) {
      await file.delete();
    }
  }
}

PickedVaultFile? _picked(Map<String, dynamic>? res) {
  final bytes = res?['bytes'] as Uint8List?;
  if (res == null || bytes == null) return null;
  return PickedVaultFile(
    fileName: (res['fileName'] as String?) ?? 'vault.$kVaultFileExtension',
    platformHandle: res['handle'] as String?,
    stableId: res['stableId'] as String?,
    canWriteOriginal: (res['canWrite'] as bool?) ?? false,
    bytes: bytes,
  );
}

Future<PickedVaultFile?> takeOpenedFile() async {
  try {
    return _picked(await _portableChannel.invokeMapMethod<String, dynamic>('takeOpenedFile'));
  } on MissingPluginException {
    return null; // Desktop.
  } on PlatformException catch (e) {
    throw FileSystemException(e.message ?? 'Could not open the file');
  }
}

void onFileOpened(void Function() handler) =>
    _portableChannel.setMethodCallHandler((call) async {
      if (call.method == 'fileOpened') handler();
    });

Future<PickedVaultFile?> pickExternalVaultFile() async {
  // Prefer native SAF / Security-Scoped Bookmark picker on Android & iOS for true write-back (§3.4)
  if (Platform.isAndroid || Platform.isIOS) {
    try {
      return _picked(await _portableChannel.invokeMapMethod<String, dynamic>('pickExternalFile'));
    } on MissingPluginException {
      // No native picker (tests): use the generic one below.
    } on PlatformException catch (e) {
      throw FileSystemException(e.message ?? 'Could not open the file');
    }
  }

  final picked = await FilePicker.pickFile(
    dialogTitle: 'Open a SMRT Ledger file (.$kVaultFileExtension)',
    type: FileType.any,
  );
  if (picked == null) return null;
  final bytes = await picked.readAsBytes();
  final writable = (Platform.isMacOS || Platform.isWindows || Platform.isLinux) &&
      (picked.path?.isNotEmpty ?? false) &&
      await File(picked.path!).exists();
  return PickedVaultFile(
    fileName: picked.name,
    localPath: picked.path,
    canWriteOriginal: writable,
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
  if (picked.canWriteOriginal && (picked.platformHandle?.isNotEmpty ?? false)) {
    final ref = VaultFileRef(
      id: picked.stableId ?? picked.platformHandle!,
      fileName: picked.fileName,
      displayName: displayName,
      locationHint: Platform.isIOS
          ? 'Files app or iCloud Drive'
          : 'Your file, where you opened it',
      sizeBytes: picked.bytes.length,
      lastModified: DateTime.now(),
      encryptionLabel: encLabel,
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

Future<String?> exportOrShareBytes({
  required String fileName,
  required Uint8List bytes,
  required String mimeType,
  String? subject,
  String? text,
  bool preferSaveDialog = false,
}) async {
  if (preferSaveDialog ||
      Platform.isMacOS ||
      Platform.isWindows ||
      Platform.isLinux) {
    final uri = await FilePicker.saveFile(
      fileName: fileName,
      bytes: bytes,
      mimeType: mimeType,
      dialogTitle: subject ?? 'Save $fileName',
    );
    return uri == null ? null : 'Saved $fileName';
  }

  // The share sheet needs a real file. Reports are readable by anyone, so the previous one is
  // removed before each share and when the vault is locked.
  await clearSharedFiles();
  final dir = await _shareDirectory();
  await dir.create(recursive: true);
  final file = File(p.join(dir.path, fileName));
  await file.writeAsBytes(bytes, flush: true);

  final result = await SharePlus.instance.share(
    ShareParams(
      files: [XFile(file.path, mimeType: mimeType, name: fileName)],
      subject: subject ?? fileName,
      text: text ?? subject,
    ),
  );
  return result.status == ShareResultStatus.dismissed ? null : 'Shared $fileName';
}

Future<Directory> _shareDirectory() async =>
    Directory(p.join((await getTemporaryDirectory()).path, 'smrt_share'));

Future<void> clearSharedFiles() async {
  try {
    final dir = await _shareDirectory();
    if (await dir.exists()) await dir.delete(recursive: true);
  } catch (_) {}
}

Future<void> discardPickedCopy(String? path) async {
  if (path == null || !(Platform.isIOS || Platform.isAndroid)) return;
  try {
    final ours = [Directory.systemTemp.path, (await getTemporaryDirectory()).path];
    if (ours.any((dir) => p.isWithin(dir, path))) await File(path).delete();
  } catch (_) {}
}

bool canShowInFolder(VaultFileRef ref) =>
    !ref.isInFileProvider && (Platform.isMacOS || Platform.isWindows || Platform.isLinux);

Future<void> showInFolder(VaultFileRef ref) async {
  final (command, arguments) = showInFolderCommand(Platform.operatingSystem, ref.id);
  await Process.start(command, arguments, mode: ProcessStartMode.detached);
}

/// The Linux file managers have no common way to select a file, so its folder is opened.
(String, List<String>) showInFolderCommand(String os, String path) => switch (os) {
      'macos' => ('open', ['-R', path]),
      'windows' => ('explorer.exe', ['/select,', path]),
      _ => ('xdg-open', [p.dirname(path)]),
    };
