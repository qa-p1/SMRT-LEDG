part of 'ledger_controller.dart';

/// Encrypted copies the app keeps on this device, and copies taken elsewhere (§4 Phase 6).
extension BackupActions on LedgerController {
  static const _everyKey = 'smrt_backup_every';
  static const _keepKey = 'smrt_backup_keep';
  static const _namesKey = 'smrt_backup_names';
  static const _outKey = 'smrt_copy_taken';

  BackupRules get backupRules => _backupRules;

  /// Why the last automatic backup could not be made, if it could not.
  String? get backupProblem => _backupProblem;

  /// The file ID of the open file.
  String? get _backupKey => _sessionKey == null || _pendingLegacyV1Bytes != null ? null : _sessionKey!.fileIdHex;

  void _readBackupRules(SharedPreferences prefs) => _backupRules = BackupRules(
        everySaves: prefs.getInt(_everyKey) ?? const BackupRules().everySaves,
        keep: prefs.getInt(_keepKey) ?? const BackupRules().keep,
      );

  Future<void> setBackupRules(BackupRules rules) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_everyKey, rules.everySaves);
    await prefs.setInt(_keepKey, rules.keep);
    _backupRules = rules;
    if (_backupKey case final key?) await BackupStore.tidy(key, rules);
    _changed();
  }

  /// Backups of the open file, or of every file while none is open.
  Future<List<BackupFile>> getBackups() async {
    if (!isUnlocked) return BackupStore.list();
    _ledgerDb!.authorize(const Access(owner: true));
    final key = _backupKey;
    return key == null ? const [] : BackupStore.list(key);
  }

  /// What the files are called, by [BackupFile.key]. Known only to this device.
  Future<Map<String, String>> getBackupNames() => _readMap(_namesKey);

  Future<void> deleteBackup(BackupFile b) async {
    if (isUnlocked) _ledgerDb!.authorize(const Access(owner: true));
    await BackupStore.delete(b);
  }

  /// Makes a backup now, for example before something large is changed.
  Future<void> backUpNow({String why = 'asked'}) async {
    final key = _backupKey;
    if (key == null || !BackupStore.supported) return;
    await _keepBackup(key, (await _encryptCurrent()).$1, why);
  }

  /// Looks for things in the file that cannot be right.
  List<HealthFinding> checkHealth() => _reader(_wholeFile)?.checkHealth() ?? const [];

  /// Repairs what was found, after putting the file aside as it is.
  Future<void> repairHealth(Set<HealthKind> kinds) async {
    _ledgerDb!.authorize(_wholeFile);
    if (_isReadOnlySession) throw const FinancialIntegrityException('This file is open in read-only mode.');
    await _backUpFirst('fix');
    await _commitMutation((_) => _wholeFile, (db) => db.repairHealth(kinds));
  }

  static const _wholeFile = Access(owner: true);

  /// Puts a backup into the list of files as a file of its own. The file it was made from is not touched.
  Future<VaultFileRef> restoreBackup(BackupFile b) async {
    if (isUnlocked) _ledgerDb!.authorize(const Access(owner: true));
    final name = (await getBackupNames())[b.key] ?? 'Business';
    final ref = await VaultFileStore.createVaultFile(
      baseName: '${name}_backup_${DateHelpers.isoDate.format(b.at)}',
      displayName: '$name (backup of ${DateHelpers.dateTime.format(b.at)})',
      encryptedBytes: await BackupStore.read(b),
    );
    await refreshAvailableVaults();
    return ref;
  }

  /// Opens [ref], which was restored from a backup of the open file, without asking for the password.
  /// Returns false if the file had another key then; it can be opened with the password it had.
  Future<bool> openRestored(VaultFileRef ref) async {
    final key = _sessionKey;
    if (key == null) return false;
    _setBusy(true, 'Opening the backup...');
    try {
      final bytes = await VaultFileStore.readVaultBytes(ref);
      final DecryptedVaultPayload payload;
      try {
        payload = await SmrtVaultCodec.decryptOtherVersion(fileBytes: bytes, current: key);
      } on VaultCryptoException {
        return false;
      }
      await _open(ref, _OpenedFile(bytes: bytes, digest: await fileDigest(bytes), payload: payload), null);
      _noteOpened('Opened a backup');
      await refreshAvailableVaults();
      return true;
    } finally {
      _setBusy(false);
    }
  }

  /// Saves an encrypted copy with today's date in its name to a place the person chooses.
  Future<String?> backUpTo() async {
    final bytes = await encryptedCopy();
    final base = _activeVaultRef!.fileName.replaceAll(RegExp('\\.$kVaultFileExtension\$'), '');
    final message = await VaultFileStore.exportOrShareBytes(
      fileName: '${base}_${DateHelpers.isoDate.format(DateTime.now())}.$kVaultFileExtension',
      bytes: bytes,
      mimeType: 'application/octet-stream',
      subject: '${profile.businessName}, backup',
      preferSaveDialog: true,
    );
    if (message != null) await _copyTaken('Saved a backup outside the app');
    return message;
  }

  /// When a copy last left this app for a folder, a drive or another person.
  DateTime? get lastCopyTaken => _lastCopyTaken;

  /// The file lives only inside this app and nobody has taken a copy for two weeks.
  bool get needsCopyElsewhere {
    final ref = _activeVaultRef, made = _vaultMeta?.createdAt;
    if (ref == null || made == null || ref.isExternalOriginal || ref.isSampleDemo || !canExport || _isReadOnlySession) return false;
    return DateTime.now().difference(_lastCopyTaken ?? made).inDays >= 14;
  }

  Future<void> _copyTaken(String summary) async {
    _ledgerDb!.recordAuditEvent(eventType: 'EXPORTED', summary: summary);
    _lastCopyTaken = DateTime.now();
    _alertsCache = null;
    if (_backupKey case final key?) {
      await _writeMap(_outKey, {...await _readMap(_outKey), key: _lastCopyTaken!.toIso8601String()});
    }
    _changed();
  }

  /// Called when a file was opened.
  Future<void> _noteBackupKey() async {
    final key = _backupKey;
    _backupProblem = null;
    _backedUpOn = null;
    _lastCopyTaken = null;
    if (key == null) return;
    _lastCopyTaken = DateTime.tryParse((await _readMap(_outKey))[key] ?? '');
    if (BackupStore.supported) await _writeMap(_namesKey, {...await _readMap(_namesKey), key: profile.businessName});
  }

  /// Before the first change of a day, the file as it was is put aside. Never stands in the way of saving.
  Future<void> _dailyBackup() async {
    final key = _backupKey, now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    if (key == null || !BackupStore.supported || _backedUpOn == today) return;
    _backedUpOn = today;
    try {
      // A file made today has nothing worth keeping from before.
      if (!(_vaultMeta?.createdAt.toLocal().isBefore(today) ?? false)) return;
      if ((await BackupStore.list(key)).any((b) => b.why == 'daily' && !b.at.isBefore(today))) return;
      final bytes = await VaultFileStore.readVaultBytes(_activeVaultRef!);
      if (await fileDigest(bytes) == _knownDigest) await _keepBackup(key, bytes, 'daily');
    } catch (e) {
      _backupProblem = VaultFileStore.describeFileError(e);
    }
  }

  Future<void> _backupAfterSave(Uint8List encrypted, int revision) async {
    final key = _backupKey;
    if (key == null || !BackupStore.supported) return;
    if (_backupRules.everySaves == 0 || revision % _backupRules.everySaves != 0) return;
    try {
      await _keepBackup(key, encrypted, 'saves');
    } catch (e) {
      _backupProblem = VaultFileStore.describeFileError(e);
    }
  }

  Future<void> _keepBackup(String key, Uint8List encrypted, String why) async {
    await BackupStore.add(key, encrypted, why: why, at: DateTime.now());
    await BackupStore.tidy(key, _backupRules);
    _backupProblem = null;
  }

  static Future<Map<String, String>> _readMap(String name) async {
    final raw = (await SharedPreferences.getInstance()).getString(name);
    if (raw == null) return {};
    try {
      return (jsonDecode(raw) as Map).cast<String, String>();
    } catch (_) {
      return {};
    }
  }

  static Future<void> _writeMap(String name, Map<String, String> map) async =>
      (await SharedPreferences.getInstance()).setString(name, jsonEncode(map));
}
