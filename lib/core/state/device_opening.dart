part of 'ledger_controller.dart';

/// Opening a file again with a fingerprint, a face or the code of the device (§4 Phase 6). Off until
/// somebody turns it on for a file. The password is asked for every two weeks, so nobody forgets it.
extension DeviceOpening on LedgerController {
  static const _key = 'smrt_opens_with_device';
  static const passwordEvery = Duration(days: 14);

  static String _idOf(VaultFileRef ref) => vaultDigest(Uint8List.fromList(utf8.encode(ref.id))).substring(0, 32);

  /// What this device asks for, such as "Face ID". Null when it has no lock.
  Future<String?> deviceLock() => DeviceKey.kind();

  /// Whether it is on for [ref], with or without needing the password this time.
  Future<bool> isDeviceOpeningOn(VaultFileRef ref) async => (await BackupActions._readMap(_key)).containsKey(_idOf(ref));

  /// Whether [ref] can be opened without its password now.
  Future<bool> opensWithDevice(VaultFileRef ref) async {
    final typed = DateTime.tryParse((await BackupActions._readMap(_key))[_idOf(ref)] ?? '');
    if (typed == null || await DeviceKey.kind() == null) return false;
    final since = DateTime.now().difference(typed);
    // A clock that was turned back does not make it last longer.
    return !since.isNegative && since < passwordEvery;
  }

  /// Turns it on for the open file. False when the person closed the window of the system.
  Future<bool> turnOnDeviceOpening() async {
    _ledgerDb!.authorize(const Access(owner: true));
    if (_isReadOnlySession) throw const FinancialIntegrityException('This file is open in read-only mode.');
    final ref = _activeVaultRef!, dek = _sessionKey!.extractRawDekCopy();
    try {
      if (!await DeviceKey.save(_idOf(ref), dek)) return false;
    } finally {
      dek.fillRange(0, dek.length, 0);
    }
    await BackupActions._writeMap(_key, {...await BackupActions._readMap(_key), _idOf(ref): DateTime.now().toIso8601String()});
    _ledgerDb?.recordAuditEvent(eventType: 'DEVICE_OPENING_ON', summary: 'This device can open the file without its password');
    _changed();
    return true;
  }

  Future<void> turnOffDeviceOpening(VaultFileRef ref) async {
    final all = await BackupActions._readMap(_key);
    if (all.remove(_idOf(ref)) == null) return;
    await BackupActions._writeMap(_key, all);
    await DeviceKey.delete(_idOf(ref));
    _changed();
  }

  /// False when the person closed the window. They can still type the password.
  Future<bool> openWithDevice(VaultFileRef ref, {bool openReadOnly = false}) async {
    final Uint8List? dek;
    try {
      dek = await DeviceKey.read(_idOf(ref), reason: 'Open ${ref.displayName}');
    } on DeviceKeyException {
      await turnOffDeviceOpening(ref);
      rethrow;
    }
    if (dek == null) return false;
    try {
      await _unlock(ref, (bytes) => SmrtVaultCodec.decryptWithKey(bytes, dek!), null, openReadOnly: openReadOnly);
      return true;
    } on VaultCryptoException {
      await turnOffDeviceOpening(ref);
      throw const VaultCryptoException('This file has another key now. Open it with its password.');
    } finally {
      dek.fillRange(0, dek.length, 0);
    }
  }

  Future<void> _notePasswordTyped(VaultFileRef ref) async {
    final all = await BackupActions._readMap(_key);
    if (!all.containsKey(_idOf(ref))) return;
    await BackupActions._writeMap(_key, {...all, _idOf(ref): DateTime.now().toIso8601String()});
  }
}
