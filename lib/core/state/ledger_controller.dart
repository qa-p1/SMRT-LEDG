import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../constants/accounting_constants.dart';
import '../crypto/recovery_key.dart';
import '../crypto/smrt_vault_codec.dart';
import '../database/access_control.dart';
import '../database/ledger_database.dart';
import '../database/phase2_khata_ops.dart';
import '../database/sample_vault_seeder.dart';
import '../database/schema.dart';
import '../models/account.dart';
import '../models/business_profile.dart';
import '../models/invoice.dart';
import '../models/ledger_entry.dart';
import '../models/money.dart';
import '../models/party.dart';
import '../models/payment_account.dart';
import '../models/report_models.dart';
import '../models/vault_entities.dart';
import '../services/csv_export_service.dart';
import '../services/pdf_export_service.dart';
import '../services/vcf_contact_parser.dart';
import '../storage/sqlite_engine.dart';
import '../storage/vault_file_store.dart';
import '../utils/date_helpers.dart';

const String _kThemePrefKey = 'smrt_theme_mode_v1';
const String _kAutoLockPrefKey = 'smrt_auto_lock_minutes_v1';

enum VaultSaveStatus {
  saved,
  saving,
  unsavedToOriginal,
  readOnly,
  conflict,
}

/// Reactive application controller owning:
/// - v2 Argon2id + DEK-wrapped `.smrtledg` vault lifecycle (with v1→v2 verified upgrade)
/// - Real carry-one-file write-back, conflict detection, and `.smrtlock` lock markers
/// - Double-entry integer-paise accounting state, profiles, branches, templates, recurring khata, collections & reports
class LedgerController extends ChangeNotifier {
  ThemeMode _themeMode = ThemeMode.light;
  int _autoLockMinutes = 15;
  bool _privacyMode = false;

  List<VaultFileRef> _availableVaults = [];
  bool _isBusy = false;
  String? _statusMessage;

  // Unlocked session state (wiped on lockVault)
  SmrtSqliteSession? _sqliteSession;
  LedgerDatabase? _ledgerDb;
  VaultSessionKey? _sessionKey;
  VaultFileRef? _activeVaultRef;
  VaultEncryptedMetadata? _vaultMeta;
  VaultSaveStatus _saveStatus = VaultSaveStatus.saved;
  bool _isReadOnlySession = false;
  bool _hasPendingExportToOriginal = false;
  VaultConflictException? _pendingConflict;
  int? _knownFileSizeBytes;
  DateTime? _knownFileModifiedAt;
  DateTime? _lastSavedAt;

  // Pending v1→v2 upgrade context (when user opens a legacy v0.1 file)
  Uint8List? _pendingLegacyV1Bytes;
  String? _pendingLegacyPassword;

  // Reactive snapshots
  BusinessProfile? _profile;
  List<VaultProfile> _profiles = [];
  VaultProfile? _activeProfile;
  List<BranchRecord> _branches = [];
  String? _activeBranchId;
  List<EntryTemplate> _entryTemplates = [];
  List<RecurringKhataRule> _recurringRules = [];
  List<LedgerAccount> _chartOfAccounts = [];
  List<PartySummary> _parties = [];
  List<PartySummary> _archivedParties = [];
  List<PaymentAccount> _accounts = [];
  List<LedgerEntry> _recentEntries = [];
  List<LedgerEntry> _recycleBin = [];
  List<FinancialYearRecord> _financialYears = [];
  DashboardStats? _dashboardStats;
  Map<String, int> _vaultCounts = const {};

  // Getters
  ThemeMode get themeMode => _themeMode;
  int get autoLockMinutes => _autoLockMinutes;
  bool get privacyMode => _privacyMode;
  List<VaultFileRef> get availableVaults => _availableVaults;
  bool get isBusy => _isBusy;
  String? get statusMessage => _statusMessage;
  bool get isUnlocked =>
      _sqliteSession != null && _ledgerDb != null && _sessionKey != null;
  VaultFileRef? get activeVaultRef => _activeVaultRef;
  VaultSessionKey? get sessionKey => _sessionKey;
  VaultEncryptedMetadata? get vaultMeta => _vaultMeta;
  VaultSaveStatus get saveStatus => _saveStatus;
  bool get isReadOnlySession => _isReadOnlySession;
  bool get hasPendingExportToOriginal => _hasPendingExportToOriginal;
  VaultConflictException? get pendingConflict => _pendingConflict;
  bool get needsV1FormatUpgrade => _pendingLegacyV1Bytes != null;
  DateTime? get lastSavedAt => _lastSavedAt;

  BusinessProfile get profile =>
      _profile ??
      BusinessProfile(
        businessName: 'SMRT Ledger',
        stateCode: '',
        financialYear: DateHelpers.currentFinancialYear(),
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );
  bool get gstEnabled => profile.gstEnabled;
  AccountingMode get accountingMode => profile.accountingMode;
  List<VaultProfile> get profiles => _profiles;
  VaultProfile? get activeProfile => _activeProfile;
  ProfilePermissions get activePermissions =>
      _activeProfile?.permissions ?? ProfilePermissions.none;

  /// True after a file is opened that has a PIN or more than one profile, until someone says who
  /// they are. Nothing is shown and nothing can be changed while this is true.
  bool get needsProfileChoice => isUnlocked && _activeProfile == null;
  bool get isOwner => _activeProfile?.isOwner ?? false;
  bool get canCreate => activePermissions.canCreate && !_isReadOnlySession;
  bool get canEdit => activePermissions.canEdit && !_isReadOnlySession;
  bool get canDelete => activePermissions.canDelete && !_isReadOnlySession;
  bool get canExport => activePermissions.canExport;
  bool get canManageSettings => activePermissions.canManageSettings;
  bool get canViewBalances => activePermissions.canViewBalances;
  bool get canViewProfit => activePermissions.canViewProfit;

  /// Whether totals that cover every party and branch may be shown.
  bool get canViewBusinessTotals => canViewBalances && !activePermissions.isLimited;

  static const _kMask = '••••••';

  /// The amount of a single entry. Hidden only by privacy mode.
  String formatMoney(Money v) => _privacyMode
      ? '${profile.currencySymbol} $_kMask'
      : v.format(
          symbol: profile.currencySymbol,
          indianGrouping: profile.indianNumbering,
        );

  /// A balance or a total. Hidden by privacy mode and from profiles that may not see balances.
  String formatBalance(Money v) =>
      canViewBalances ? formatMoney(v) : '${profile.currencySymbol} $_kMask';
  List<BranchRecord> get branches => _branches;
  String? get activeBranchId => _activeBranchId;
  List<EntryTemplate> get entryTemplates => _entryTemplates;
  List<RecurringKhataRule> get recurringRules => _recurringRules;
  List<LedgerAccount> get chartOfAccounts => _chartOfAccounts;
  List<PartySummary> get parties => _parties;
  List<PartySummary> get archivedParties => _archivedParties;
  List<PaymentAccount> get accounts => _accounts;
  List<LedgerEntry> get recentEntries => _recentEntries;
  List<LedgerEntry> get recycleBin => _recycleBin;
  List<FinancialYearRecord> get financialYears => _financialYears;
  DashboardStats? get dashboardStats => _dashboardStats;
  Map<String, int> get vaultCounts => _vaultCounts;

  void setActiveBranch(String? branchId) {
    _ledgerDb?.authorize(Access(branchId: branchId));
    _activeBranchId = branchId;
    _reloadSnapshots();
  }

  Future<void> initialize() async {
    final prefs = await SharedPreferences.getInstance();
    final themeIndex = prefs.getInt(_kThemePrefKey);
    if (themeIndex != null &&
        themeIndex >= 0 &&
        themeIndex < ThemeMode.values.length) {
      _themeMode = ThemeMode.values[themeIndex];
    }
    _autoLockMinutes = prefs.getInt(_kAutoLockPrefKey) ?? 15;
    await refreshAvailableVaults();
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    _themeMode = mode;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_kThemePrefKey, mode.index);
  }

  Future<void> setAutoLockMinutes(int minutes) async {
    _autoLockMinutes = minutes;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_kAutoLockPrefKey, minutes);
  }

  void togglePrivacyMode() {
    _privacyMode = !_privacyMode;
    notifyListeners();
  }

  Future<void> refreshAvailableVaults() async {
    _availableVaults = await VaultFileStore.listLocalVaults();
    notifyListeners();
  }

  void _setBusy(bool value, [String? msg]) {
    _isBusy = value;
    _statusMessage = msg;
    notifyListeners();
  }

  // ---------------------------------------------------------------------------
  // Vault Creation, Unlock, v1→v2 Upgrade, Conflict Resolution, Lock
  // ---------------------------------------------------------------------------

  /// Creates a new v2 Argon2id+DEK `.smrtledg` vault and returns the one-time
  /// 24-word Recovery Key phrase so the user can record/print it (§3.3).
  Future<String> createNewVault({
    required String businessName,
    required String password,
    required String stateCode,
    String ownerName = '',
    String phone = '',
    String email = '',
    String address = '',
    String city = '',
    String gstin = '',
    String pan = '',
    String udyamNo = '',
    String upiId = '',
    String bankName = '',
    String bankAccountNo = '',
    String bankIfsc = '',
    BusinessType businessType = BusinessType.wholesale,
    bool gstEnabled = true,
    int fyStartMonth = 4,
    Money openingCash = Money.zero,
    Money openingBank = Money.zero,
    bool generateRecoveryKey = true,
    Argon2Params kdfParams = const Argon2Params(),
  }) async {
    _setBusy(true, 'Deriving Argon2id key & creating v2 encrypted vault...');
    try {
      await lockVault(silent: true);

      final recoveryPhrase =
          generateRecoveryKey ? VaultRecoveryKey.generatePhrase() : '';
      final session = await SmrtSqliteEngine.openEmpty();
      final ledger = LedgerDatabase(session.db);
      ledger.initializeNewVault(
        businessName: businessName,
        stateCode: stateCode,
        ownerName: ownerName,
        phone: phone,
        email: email,
        address: address,
        city: city,
        gstin: gstin,
        pan: pan,
        udyamNo: udyamNo,
        upiId: upiId,
        bankName: bankName,
        bankAccountNo: bankAccountNo,
        bankIfsc: bankIfsc,
        businessType: businessType,
        gstEnabled: gstEnabled,
        fyStartMonth: fyStartMonth,
        openingCashBalance: openingCash,
        openingBankBalance: openingBank,
      );

      final sessionKey = await SmrtVaultCodec.createNewSessionKey(
        password: password,
        recoveryKeyPhrase: recoveryPhrase.isNotEmpty ? recoveryPhrase : null,
        params: kdfParams,
      );

      final nowUtc = DateTime.now().toUtc();
      final meta = VaultEncryptedMetadata(
        businessName: businessName.trim(),
        schemaVersion: kLedgerSchemaVersion,
        appVersion: '0.2.0',
        revision: 1,
        lastSavedDevice: VaultFileStore.currentDeviceName,
        lastSavedAt: nowUtc,
        createdAt: nowUtc,
      );

      final encrypted = await SmrtVaultCodec.encryptV2(
        sqliteBytes: session.exportSqliteBytes(),
        sessionKey: sessionKey,
        metadata: meta,
      );

      final ref = await VaultFileStore.createVaultFile(
        baseName: businessName,
        displayName: businessName.trim(),
        encryptedBytes: encrypted,
      );

      await _activateUnlockedSession(
        session: session,
        ledger: ledger,
        sessionKey: sessionKey,
        ref: ref,
        meta: meta,
        readOnly: false,
      );
      await refreshAvailableVaults();
      return recoveryPhrase;
    } finally {
      _setBusy(false);
    }
  }

  Future<void> createSampleDemoVault({
    String password = 'demo1234',
    Argon2Params kdfParams = const Argon2Params(),
  }) async {
    _setBusy(true, 'Building sample Indian business vault (Argon2id v2)...');
    try {
      await lockVault(silent: true);

      final session = await SmrtSqliteEngine.openEmpty();
      final ledger = LedgerDatabase(session.db);
      SampleVaultSeeder.seedIndianBusinessDemo(ledger);

      final displayName = ledger.getBusinessProfile().businessName;
      final sessionKey = await SmrtVaultCodec.createNewSessionKey(
        password: password,
        recoveryKeyPhrase: VaultRecoveryKey.generatePhrase(),
        params: kdfParams,
      );

      final nowUtc = DateTime.now().toUtc();
      final meta = VaultEncryptedMetadata(
        businessName: displayName,
        schemaVersion: kLedgerSchemaVersion,
        appVersion: '0.2.0',
        revision: 1,
        lastSavedDevice: VaultFileStore.currentDeviceName,
        lastSavedAt: nowUtc,
        createdAt: nowUtc,
      );

      final encrypted = await SmrtVaultCodec.encryptV2(
        sqliteBytes: session.exportSqliteBytes(),
        sessionKey: sessionKey,
        metadata: meta,
      );

      final ref = await VaultFileStore.createVaultFile(
        baseName: 'bharat_apex_demo',
        displayName: displayName,
        encryptedBytes: encrypted,
        isSampleDemo: true,
      );

      await _activateUnlockedSession(
        session: session,
        ledger: ledger,
        sessionKey: sessionKey,
        ref: ref,
        meta: meta,
        readOnly: false,
      );
      await refreshAvailableVaults();
    } finally {
      _setBusy(false);
    }
  }

  /// Checks if another device holds an active `.smrtlock` on [ref] (§3.4).
  Future<VaultLockMarker?> checkLockMarker(VaultFileRef ref) =>
      VaultFileStore.readLockMarker(ref);

  Future<void> unlockVault(
    VaultFileRef ref,
    String passwordOrRecoveryKey, {
    bool openReadOnly = false,
  }) async {
    _setBusy(true, 'Deriving Argon2id key & verifying AES-256-GCM vault...');
    try {
      final rawFileBytes = await VaultFileStore.readVaultBytes(ref);
      final decrypted = await SmrtVaultCodec.decrypt(
        fileBytes: rawFileBytes,
        passwordOrRecoveryKey: passwordOrRecoveryKey,
      );

      await lockVault(silent: true);
      final session = await SmrtSqliteEngine.openFromBytes(decrypted.sqliteBytes);
      final detectedSchema = LedgerSchema.detectSchemaVersion(session.db);

      if (decrypted.needsFormatUpgrade || detectedSchema == 1) {
        // Migrate in RAM first with strict pre/post total verification (§3.1)
        // Hold original v1 bytes until user explicitly approves upgrade & keeps .v1.bak (§3.3)!
        LedgerSchema.prepareForUse(session.db);
        _pendingLegacyV1Bytes = rawFileBytes;
        _pendingLegacyPassword = passwordOrRecoveryKey;
      } else {
        LedgerSchema.prepareForUse(session.db);
        _pendingLegacyV1Bytes = null;
        _pendingLegacyPassword = null;
      }

      final ledger = LedgerDatabase(session.db);
      final resolvedName = ledger.getBusinessProfile().businessName;
      final updatedRef = ref.copyWith(
        displayName: resolvedName,
        sizeBytes: rawFileBytes.length,
      );

      await _activateUnlockedSession(
        session: session,
        ledger: ledger,
        sessionKey: decrypted.sessionKey,
        ref: updatedRef,
        meta: decrypted.metadata.copyWith(businessName: resolvedName),
        readOnly: openReadOnly || _pendingLegacyV1Bytes != null,
      );
      await VaultFileStore.rememberRecentVault(updatedRef);

      if (!openReadOnly && _pendingLegacyV1Bytes == null) {
        ledger.recordAuditEvent(
          eventType: 'VAULT_UNLOCKED',
          summary: decrypted.unlockedWithRecoveryKey
              ? 'Unlocked ${ref.fileName} using 24-word Recovery Key'
              : 'Unlocked ${ref.fileName}',
        );
        _reloadSnapshots();
        await _persistEncryptedVault();
      } else {
        _reloadSnapshots();
      }
    } finally {
      _setBusy(false);
    }
  }

  /// Explicitly upgrades an opened legacy v1 `.smrtledg` file to v2 Argon2id+DEK,
  /// keeping a `<file>.v1.bak` copy untouched first (§3.3).
  Future<(String backupPath, String recoveryPhrase)> approveV1ToV2Upgrade({
    Argon2Params kdfParams = const Argon2Params(),
  }) async {
    if (_pendingLegacyV1Bytes == null ||
        _pendingLegacyPassword == null ||
        _activeVaultRef == null ||
        _sqliteSession == null) {
      throw StateError('No pending v1 vault upgrade.');
    }
    _setBusy(true, 'Backing up .v1.bak & upgrading vault to Argon2id v2...');
    try {
      final bakPath = await VaultFileStore.saveV1Backup(
        _activeVaultRef!,
        _pendingLegacyV1Bytes!,
      );
      final recoveryPhrase = VaultRecoveryKey.generatePhrase();
      final newKey = await SmrtVaultCodec.createNewSessionKey(
        password: _pendingLegacyPassword!,
        recoveryKeyPhrase: recoveryPhrase,
        params: kdfParams,
      );
      _sessionKey?.wipe();
      _sessionKey = newKey;
      _pendingLegacyV1Bytes = null;
      _pendingLegacyPassword = null;
      _isReadOnlySession = false;

      _ledgerDb!.recordAuditEvent(
        eventType: 'FORMAT_UPGRADED_V2',
        summary: 'Upgraded .smrtledg container from v1 (PBKDF2) to v2 (Argon2id + DEK). Backup saved at $bakPath.',
      );
      await _persistEncryptedVault(forceOverwrite: true);
      _reloadSnapshots();
      return (bakPath, recoveryPhrase);
    } finally {
      _setBusy(false);
    }
  }

  Future<PickedVaultFile?> pickExternalVaultFile() =>
      VaultFileStore.pickExternalVaultFile();

  Future<void> unlockPickedExternalVault({
    required PickedVaultFile picked,
    required String passwordOrRecoveryKey,
    bool openReadOnly = false,
  }) async {
    _setBusy(true, 'Decrypting ${picked.fileName}...');
    try {
      final decrypted = await SmrtVaultCodec.decrypt(
        fileBytes: picked.bytes,
        passwordOrRecoveryKey: passwordOrRecoveryKey,
      );
      final session = await SmrtSqliteEngine.openFromBytes(decrypted.sqliteBytes);
      final detectedSchema = LedgerSchema.detectSchemaVersion(session.db);
      final isV1 = decrypted.needsFormatUpgrade || detectedSchema == 1;
      if (isV1) {
        LedgerSchema.prepareForUse(session.db);
      } else {
        LedgerSchema.prepareForUse(session.db);
      }
      final ledger = LedgerDatabase(session.db);
      final displayName = ledger.getBusinessProfile().businessName;

      final ref = await VaultFileStore.registerOrImportExternalVault(
        picked: picked,
        displayName: displayName,
      );

      await lockVault(silent: true);
      if (isV1) {
        _pendingLegacyV1Bytes = picked.bytes;
        _pendingLegacyPassword = passwordOrRecoveryKey;
      }
      await _activateUnlockedSession(
        session: session,
        ledger: ledger,
        sessionKey: decrypted.sessionKey,
        ref: ref,
        meta: decrypted.metadata.copyWith(businessName: displayName),
        readOnly: openReadOnly || isV1,
      );
      if (!openReadOnly && !isV1) {
        ledger.recordAuditEvent(
          eventType: 'VAULT_OPENED',
          summary: 'Opened portable vault ${picked.fileName} (${ref.canWriteOriginal ? "in-place write-back" : "export required"})',
        );
        _reloadSnapshots();
        await _persistEncryptedVault();
      } else {
        _reloadSnapshots();
      }
      await refreshAvailableVaults();
    } finally {
      _setBusy(false);
    }
  }

  Future<void> _activateUnlockedSession({
    required SmrtSqliteSession session,
    required LedgerDatabase ledger,
    required VaultSessionKey sessionKey,
    required VaultFileRef ref,
    required VaultEncryptedMetadata meta,
    required bool readOnly,
  }) async {
    _sqliteSession = session;
    _ledgerDb = ledger;
    _sessionKey = sessionKey;
    _activeVaultRef = ref;
    _vaultMeta = meta;
    _isReadOnlySession = readOnly;
    _pendingConflict = null;
    _knownFileSizeBytes = ref.sizeBytes;
    _knownFileModifiedAt = ref.lastModified;
    _lastSavedAt = ref.lastModified;
    _hasPendingExportToOriginal = !ref.canWriteOriginal;
    _saveStatus = readOnly
        ? VaultSaveStatus.readOnly
        : (ref.canWriteOriginal
            ? VaultSaveStatus.saved
            : VaultSaveStatus.unsavedToOriginal);

    if (!readOnly) {
      await VaultFileStore.writeLockMarker(
        ref,
        VaultLockMarker(
          deviceName: VaultFileStore.currentDeviceName,
          openedAt: DateTime.now().toUtc(),
        ),
      );
    }
    _reloadSnapshots();
  }

  /// Changes the master password by re-wrapping ONLY the 32-byte DEK slot without
  /// re-encrypting the SQLite payload bytes (§3.3)!
  Future<void> changeVaultPassword({
    required String currentPassword,
    required String newPassword,
  }) async {
    if (!isUnlocked || _activeVaultRef == null || _sessionKey == null) return;
    if (_isReadOnlySession) {
      throw const FinancialIntegrityException('Cannot change password in read-only mode.');
    }
    _ledgerDb!.authorize(const Access(owner: true));
    _setBusy(true, 'Re-wrapping DEK slot with new Argon2id password...');
    try {
      final currentBytes = await VaultFileStore.readVaultBytes(_activeVaultRef!);
      final verified = await SmrtVaultCodec.decrypt(
        fileBytes: currentBytes,
        passwordOrRecoveryKey: currentPassword,
      );
      verified.sessionKey.wipe();

      final (rewrappedBytes, updatedSessionKey) =
          await SmrtVaultCodec.rewrapKeySlotsInPlace(
        existingV2Bytes: currentBytes,
        currentSessionKey: _sessionKey!,
        newPassword: newPassword,
      );

      _sessionKey?.wipe();
      _sessionKey = updatedSessionKey;

      final updatedRef = await VaultFileStore.writeVaultBytes(
        _activeVaultRef!,
        rewrappedBytes,
        expectedSizeBytes: _knownFileSizeBytes,
        expectedLastModified: _knownFileModifiedAt,
      );
      _activeVaultRef = updatedRef;
      _knownFileSizeBytes = updatedRef.sizeBytes;
      _knownFileModifiedAt = updatedRef.lastModified;
      _lastSavedAt = DateTime.now();

      _ledgerDb!.recordAuditEvent(
        eventType: 'PASSWORD_CHANGED',
        summary: 'Rotated master password (DEK re-wrapped without payload re-encryption)',
      );
      _reloadSnapshots();
      await _persistEncryptedVault();
    } finally {
      _setBusy(false);
    }
  }

  /// Generates a fresh 24-word Recovery Key and re-wraps Slot 2 without re-encrypting payload.
  Future<String> regenerateRecoveryKey(String currentPassword) async {
    if (!isUnlocked || _activeVaultRef == null || _sessionKey == null) {
      throw StateError('Vault is locked.');
    }
    if (_isReadOnlySession) {
      throw const FinancialIntegrityException('Cannot change the recovery key in read-only mode.');
    }
    _ledgerDb!.authorize(const Access(owner: true));
    _setBusy(true, 'Generating new 24-word Recovery Key...');
    try {
      final currentBytes = await VaultFileStore.readVaultBytes(_activeVaultRef!);
      final verified = await SmrtVaultCodec.decrypt(
        fileBytes: currentBytes,
        passwordOrRecoveryKey: currentPassword,
      );
      verified.sessionKey.wipe();

      final phrase = VaultRecoveryKey.generatePhrase();
      final (rewrappedBytes, updatedKey) =
          await SmrtVaultCodec.rewrapKeySlotsInPlace(
        existingV2Bytes: currentBytes,
        currentSessionKey: _sessionKey!,
        newPassword: currentPassword,
        newRecoveryKeyPhrase: phrase,
      );
      _sessionKey?.wipe();
      _sessionKey = updatedKey;

      final updatedRef = await VaultFileStore.writeVaultBytes(
        _activeVaultRef!,
        rewrappedBytes,
        expectedSizeBytes: _knownFileSizeBytes,
        expectedLastModified: _knownFileModifiedAt,
      );
      _activeVaultRef = updatedRef;
      _knownFileSizeBytes = updatedRef.sizeBytes;
      _knownFileModifiedAt = updatedRef.lastModified;
      _ledgerDb!.recordAuditEvent(
        eventType: 'RECOVERY_KEY_ROTATED',
        summary: 'Generated new 24-word Recovery Key slot',
      );
      _reloadSnapshots();
      await _persistEncryptedVault();
      return phrase;
    } finally {
      _setBusy(false);
    }
  }

  // Conflict Resolution Actions (§3.4)
  Future<void> resolveConflictOverwrite() async {
    _pendingConflict = null;
    await _persistEncryptedVault(forceOverwrite: true);
  }

  Future<VaultFileRef> resolveConflictSaveAsCopy() async {
    if (!isUnlocked || _sqliteSession == null || _sessionKey == null) {
      throw StateError('Vault is locked.');
    }
    _pendingConflict = null;
    final nextRev = (_vaultMeta?.revision ?? 1) + 1;
    final meta = (_vaultMeta ??
            VaultEncryptedMetadata(
              businessName: profile.businessName,
              schemaVersion: kLedgerSchemaVersion,
              appVersion: '0.2.0',
              revision: nextRev,
              lastSavedDevice: VaultFileStore.currentDeviceName,
              lastSavedAt: DateTime.now().toUtc(),
              createdAt: DateTime.now().toUtc(),
            ))
        .copyWith(
      businessName: profile.businessName,
      revision: nextRev,
      lastSavedDevice: VaultFileStore.currentDeviceName,
      lastSavedAt: DateTime.now().toUtc(),
    );
    final encrypted = await SmrtVaultCodec.encryptV2(
      sqliteBytes: _sqliteSession!.exportSqliteBytes(),
      sessionKey: _sessionKey!,
      metadata: meta,
    );
    final copyRef = await VaultFileStore.createVaultFile(
      baseName: '${profile.businessName}_copy',
      displayName: '${profile.businessName} (Copy)',
      encryptedBytes: encrypted,
    );
    _activeVaultRef = copyRef;
    _vaultMeta = meta;
    _knownFileSizeBytes = copyRef.sizeBytes;
    _knownFileModifiedAt = copyRef.lastModified;
    _saveStatus = VaultSaveStatus.saved;
    _lastSavedAt = DateTime.now();
    await refreshAvailableVaults();
    notifyListeners();
    return copyRef;
  }

  Future<void> resolveConflictReloadTheirs(String password) async {
    final ref = _activeVaultRef;
    if (ref == null) return;
    _pendingConflict = null;
    await unlockVault(ref, password);
  }

  Future<void> forgetRecentVault(VaultFileRef ref) async {
    await VaultFileStore.forgetRecentVault(ref.id);
    await refreshAvailableVaults();
  }

  Future<void> deleteLocalVault(VaultFileRef ref) async {
    if (_activeVaultRef?.id == ref.id) {
      await lockVault();
    }
    await VaultFileStore.deleteLocalVault(ref);
    await refreshAvailableVaults();
  }

  Future<String> exportEncryptedVaultCopy({bool preferSaveDialog = false}) async {
    if (!isUnlocked || _activeVaultRef == null || _sqliteSession == null || _sessionKey == null) {
      throw StateError('No active unlocked vault.');
    }
    // A copy is also how changes leave a device that cannot write to the original file, so that
    // case is always allowed. The copy is encrypted with the same password either way.
    if (!_hasPendingExportToOriginal) _ledgerDb!.authorize(const Access(export: true));
    if (!_isReadOnlySession && _pendingLegacyV1Bytes == null) {
      await _persistEncryptedVault();
    }
    final bytes = await VaultFileStore.readVaultBytes(_activeVaultRef!);
    final msg = await VaultFileStore.exportOrShareBytes(
      fileName: _activeVaultRef!.fileName,
      bytes: bytes,
      mimeType: 'application/octet-stream',
      subject: '${profile.businessName} — Encrypted SMRT Ledger Vault',
      preferSaveDialog: preferSaveDialog,
    );
    _hasPendingExportToOriginal = false;
    if (!_isReadOnlySession) {
      _saveStatus = VaultSaveStatus.saved;
    }
    notifyListeners();
    return msg;
  }

  Future<void> lockVault({bool silent = false}) async {
    final ref = _activeVaultRef;
    if (ref != null && !_isReadOnlySession) {
      await VaultFileStore.removeLockMarker(ref);
    }
    _sqliteSession?.disposeAndWipe();
    _sqliteSession = null;
    _ledgerDb = null;
    _sessionKey?.wipe();
    _sessionKey = null;
    _activeVaultRef = null;
    _vaultMeta = null;
    _pendingConflict = null;
    _pendingLegacyV1Bytes = null;
    _pendingLegacyPassword = null;
    _isReadOnlySession = false;
    _hasPendingExportToOriginal = false;
    _profile = null;
    _profiles = [];
    _activeProfile = null;
    _clearBookSnapshots();
    if (!silent) notifyListeners();
  }

  Future<void> _persistEncryptedVault({bool forceOverwrite = false}) async {
    if (!isUnlocked || _activeVaultRef == null || _isReadOnlySession) return;
    if (_pendingLegacyV1Bytes != null) return;

    _saveStatus = VaultSaveStatus.saving;
    notifyListeners();

    final nextRev = (_vaultMeta?.revision ?? 0) + 1;
    final nowUtc = DateTime.now().toUtc();
    final nextMeta = (_vaultMeta ??
            VaultEncryptedMetadata(
              businessName: profile.businessName,
              schemaVersion: kLedgerSchemaVersion,
              appVersion: '0.2.0',
              revision: nextRev,
              lastSavedDevice: VaultFileStore.currentDeviceName,
              lastSavedAt: nowUtc,
              createdAt: nowUtc,
            ))
        .copyWith(
      businessName: profile.businessName,
      schemaVersion: kLedgerSchemaVersion,
      appVersion: '0.2.0',
      revision: nextRev,
      lastSavedDevice: VaultFileStore.currentDeviceName,
      lastSavedAt: nowUtc,
    );

    final encrypted = await SmrtVaultCodec.encryptV2(
      sqliteBytes: _sqliteSession!.exportSqliteBytes(),
      sessionKey: _sessionKey!,
      metadata: nextMeta,
    );

    try {
      final updatedRef = await VaultFileStore.writeVaultBytes(
        _activeVaultRef!,
        encrypted,
        updatedDisplayName: profile.businessName,
        expectedSizeBytes: _knownFileSizeBytes,
        expectedLastModified: _knownFileModifiedAt,
        forceOverwrite: forceOverwrite,
      );
      _activeVaultRef = updatedRef;
      _vaultMeta = nextMeta;
      _knownFileSizeBytes = updatedRef.sizeBytes;
      _knownFileModifiedAt = updatedRef.lastModified;
      _lastSavedAt = DateTime.now();
      _pendingConflict = null;
      _hasPendingExportToOriginal = !updatedRef.canWriteOriginal;
      _saveStatus = updatedRef.canWriteOriginal
          ? VaultSaveStatus.saved
          : VaultSaveStatus.unsavedToOriginal;
      await refreshAvailableVaults();
      notifyListeners();
    } on VaultConflictException catch (conflict) {
      _pendingConflict = conflict;
      _saveStatus = VaultSaveStatus.conflict;
      notifyListeners();
      rethrow;
    }
  }

  void _reloadSnapshots() {
    final db = _ledgerDb;
    if (db == null) return;
    _profile = db.getBusinessProfile();
    _profiles = db.getProfiles();
    _activeProfile = db.getActiveProfileRecord();
    if (_activeProfile == null) {
      _clearBookSnapshots();
      notifyListeners();
      return;
    }
    final perm = activePermissions;
    final branches = db.getBranches();
    _branches = perm.restrictedBranchIds.isEmpty
        ? branches
        : branches.where((b) => perm.restrictedBranchIds.contains(b.id)).toList();
    if (!_branches.any((b) => b.id == _activeBranchId)) _activeBranchId = null;
    _entryTemplates = db.getEntryTemplates();
    _recurringRules =
        db.getRecurringKhataRules().where((r) => perm.allowsParty(r.partyId)).toList();
    _chartOfAccounts = db.getChartOfAccounts();
    final allParties = db.getPartySummaries(includeArchived: true);
    bool allowed(PartySummary s) => perm.allowsParty(s.party.id);
    _parties = allParties.where((s) => !s.party.isArchived && allowed(s)).toList();
    _archivedParties = allParties.where((s) => s.party.isArchived && allowed(s)).toList();
    _accounts = db.getPaymentAccounts();
    _recentEntries = db
        .visibleEntries(
          db.getEntries(branchId: _activeBranchId, limit: perm.isLimited ? null : 40),
        )
        .take(40)
        .toList();
    _recycleBin = db.visibleEntries(db.getRecycleBinEntries());
    _financialYears = db.getFinancialYears();
    _dashboardStats = canViewBusinessTotals ? db.getDashboardStats() : null;
    _vaultCounts = db.getVaultCounts();
    notifyListeners();
  }

  void _clearBookSnapshots() {
    _branches = [];
    _activeBranchId = null;
    _entryTemplates = [];
    _recurringRules = [];
    _chartOfAccounts = [];
    _parties = [];
    _archivedParties = [];
    _accounts = [];
    _recentEntries = [];
    _recycleBin = [];
    _financialYears = [];
    _dashboardStats = null;
    _vaultCounts = const {};
  }

  /// Runs a change, refreshes what is on screen, and saves the file.
  ///
  /// [access] is required so that no change can be added without saying who may make it.
  Future<T> _commitMutation<T>(
    Access Function(LedgerDatabase db) access,
    T Function(LedgerDatabase db) action,
  ) async {
    final db = _ledgerDb;
    if (db == null) throw StateError('Vault is locked.');
    db.authorize(access(db));
    if (_isReadOnlySession) {
      throw const FinancialIntegrityException(
        'This vault is currently open in Read-Only mode.',
      );
    }
    final result = action(db);
    _reloadSnapshots();
    await _persistEncryptedVault();
    return result;
  }

  /// Like [_commitMutation]'s check, for things that only read.
  LedgerDatabase? _reader(Access access) {
    final db = _ledgerDb;
    if (db != null && _activeProfile != null) db.authorize(access);
    return _activeProfile == null ? null : db;
  }

  // ---------------------------------------------------------------------------
  // Business Settings, Mode, Period Lock, Profiles & Chart of Accounts
  // ---------------------------------------------------------------------------

  static Access _settings(LedgerDatabase _) => const Access(settings: true);
  static Access _owner(LedgerDatabase _) => const Access(owner: true);

  Future<void> toggleGstMode(bool enabled, {DateTime? effectiveDate}) => _commitMutation(
        _settings,
        (db) => db.setGstEnabled(enabled, effectiveDate: effectiveDate),
      );

  Future<void> setAccountingMode(AccountingMode mode) =>
      _commitMutation(_settings, (db) => db.setAccountingMode(mode));

  Future<void> updateBusinessProfile(BusinessProfile updated) =>
      _commitMutation(_settings, (db) => db.updateBusinessProfile(updated));

  Future<void> lockPeriodUntil(DateTime date, {String reason = 'Period lock'}) =>
      _commitMutation(_settings, (db) => db.lockPeriodUntil(date, reason: reason));

  Future<void> unlockPeriod(String reason) => _commitMutation(
        _owner,
        (db) => db.unlockPeriod(reason: reason, actor: _activeProfile!),
      );

  Future<void> closeFinancialYear(String fyLabel) => _commitMutation(
        _owner,
        (db) => db.closeFinancialYear(fyLabel, actor: _activeProfile!),
      );

  // Wrong PIN tries per profile. Kept across lock and unlock so re-opening does not clear them.
  static const _kFreePinTries = 5;
  final Map<String, ({int fails, DateTime? blockedUntil})> _pinTries = {};

  void _checkPin(String profileId, bool Function() matches) {
    final now = DateTime.now();
    final tries = _pinTries[profileId];
    final until = tries?.blockedUntil;
    if (until != null && now.isBefore(until)) {
      throw FinancialIntegrityException(
        'Too many wrong PINs. Try again in ${until.difference(now).inSeconds + 1} seconds.',
      );
    }
    if (matches()) {
      _pinTries.remove(profileId);
      return;
    }
    final fails = (tries?.fails ?? 0) + 1;
    final over = fails - _kFreePinTries;
    _pinTries[profileId] = (
      fails: fails,
      blockedUntil: over < 0 ? null : now.add(Duration(seconds: 30 << over.clamp(0, 6))),
    );
    throw const FinancialIntegrityException('Incorrect profile PIN.');
  }

  /// Signs [target] in on this device. Also used right after opening a file that has profiles.
  Future<void> switchProfile(VaultProfile target, {String pin = ''}) async {
    final db = _ledgerDb;
    if (db == null) return;
    final fresh = db.getProfiles().where((p) => p.id == target.id).firstOrNull;
    if (fresh == null) {
      throw const FinancialIntegrityException('That profile no longer exists.');
    }
    if (fresh.hasPin) _checkPin(fresh.id, () => db.verifyProfilePin(fresh.id, pin));
    db.setActiveProfile(fresh);
    db.recordAuditEvent(
      eventType: 'PROFILE_SWITCHED',
      summary: '${fresh.name} (${fresh.role.label}) is now using the file',
    );
    _reloadSnapshots();
    await _persistEncryptedVault();
  }

  /// Hands the device to someone else without closing the file: whoever is next has to choose their
  /// profile and enter its PIN. Does nothing when there is nobody else and no PIN to ask for.
  void leaveProfile() {
    if (_ledgerDb == null || (profiles.length < 2 && !profiles.any((p) => p.hasPin))) return;
    _ledgerDb!.clearActiveProfile();
    _reloadSnapshots();
    notifyListeners();
  }

  Future<String> saveLocalProfile({
    String? id,
    required String name,
    required ProfileRole role,
    String? pin,
    ProfilePermissions? permissions,
  }) =>
      _commitMutation(
        _owner,
        (db) => db.saveProfile(
          id: id,
          name: name,
          role: role,
          pin: pin,
          permissions: permissions,
        ),
      );

  Future<void> removeLocalProfile(String id) =>
      _commitMutation(_owner, (db) => db.removeProfile(id));

  /// Any profile may change its own PIN if it knows the current one.
  Future<void> changeOwnPin({String currentPin = '', required String newPin}) =>
      _commitMutation((_) => const Access(), (db) {
        final me = _activeProfile!;
        if (me.hasPin) _checkPin(me.id, () => db.verifyProfilePin(me.id, currentPin));
        db.changeOwnPin(currentPin: currentPin, newPin: newPin);
      });

  /// For an owner who forgot their PIN. Needs the 24-word recovery key: the file password is shared
  /// with everyone who uses the file, so it proves nothing about who the owner is.
  Future<void> resetOwnerPin({required String recoveryKey, required String newPin}) async {
    final db = _ledgerDb;
    if (db == null || _activeVaultRef == null) throw StateError('Vault is locked.');
    if (_isReadOnlySession) {
      throw const FinancialIntegrityException('Cannot reset a PIN in read-only mode.');
    }
    _setBusy(true, 'Checking recovery key...');
    try {
      var proven = false;
      try {
        final opened = await SmrtVaultCodec.decrypt(
          fileBytes: await VaultFileStore.readVaultBytes(_activeVaultRef!),
          passwordOrRecoveryKey: recoveryKey,
        );
        proven = opened.unlockedWithRecoveryKey;
        opened.sessionKey.wipe();
      } on VaultCryptoException {
        proven = false;
      }
      if (!proven) {
        throw const FinancialIntegrityException('That is not the recovery key for this file.');
      }
      db.resetOwnerPin(newPin);
      _pinTries.clear();
      _reloadSnapshots();
      await _persistEncryptedVault();
    } finally {
      _setBusy(false);
    }
  }

  Future<String> savePaymentAccount({
    String? id,
    required String name,
    required AccountType accountType,
    String? accountNumber,
    String? ifscCode,
    String? upiId,
    Money? overdraftLimit,
    Money? openingBalance,
    DateTime? openingBalanceDate,
    bool? isDefault,
  }) async {
    late String acctId;
    await _commitMutation(
      (_) => const Access(edit: true),
      (db) {
      acctId = db.savePaymentAccount(
        id: id,
        name: name,
        accountType: accountType,
        accountNumber: accountNumber,
        ifscCode: ifscCode,
        upiId: upiId,
        overdraftLimit: overdraftLimit,
        openingBalance: openingBalance,
        openingBalanceDate: openingBalanceDate,
        isDefault: isDefault,
      );
    });
    return acctId;
  }

  Future<String> saveLedgerAccount({
    String? id,
    required String code,
    required String name,
    required AccountGroup group,
    String? subGroup,
    Money? openingBalance,
    DateTime? openingBalanceDate,
  }) async {
    late String acctId;
    await _commitMutation(
      (_) => const Access(edit: true),
      (db) {
      acctId = db.saveLedgerAccount(
        id: id,
        code: code,
        name: name,
        group: group,
        subGroup: subGroup,
        openingBalance: openingBalance,
        openingBalanceDate: openingBalanceDate,
      );
    });
    return acctId;
  }

  // ---------------------------------------------------------------------------
  // Parties CRUD, Archive & Merge
  // ---------------------------------------------------------------------------

  /// Stands for "a party that does not exist yet" in access checks. A profile limited to certain
  /// parties can never hold it, so it cannot add parties it would then not be able to see.
  static const _kNewParty = '(new party)';

  /// Null when the party does not exist or the profile in use may not see it.
  PartySummary? getPartySummary(String partyId) => [..._parties, ..._archivedParties]
      .where((p) => p.party.id == partyId)
      .firstOrNull;

  Future<String> saveParty({
    String? id,
    required String name,
    PartyType? partyType,
    String? phone,
    String? secondaryPhones,
    String? email,
    String? address,
    String? shippingAddress,
    String? city,
    String? stateCode,
    String? gstin,
    String? pan,
    String? udyamNo,
    bool? isMsme,
    Money? openingBalance,
    DateTime? openingBalanceDate,
    Money? creditLimit,
    String? creditLimitAction,
    int? creditDays,
    RateBps? discountRate,
    String? partyGroup,
    String? tags,
    String? areaRoute,
    String? category,
    String? notes,
    String? photoBase64,
    bool? doNotRemind,
  }) async {
    late String savedId;
    await _commitMutation(
      (_) => Access(create: id == null, edit: id != null, partyIds: [id ?? _kNewParty]),
      (db) {
      savedId = db.saveParty(
        id: id,
        name: name,
        partyType: partyType,
        phone: phone,
        secondaryPhones: secondaryPhones,
        email: email,
        address: address,
        shippingAddress: shippingAddress,
        city: city,
        stateCode: stateCode,
        gstin: gstin,
        pan: pan,
        udyamNo: udyamNo,
        isMsme: isMsme,
        openingBalance: openingBalance,
        openingBalanceDate: openingBalanceDate,
        creditLimit: creditLimit,
        creditLimitAction: creditLimitAction,
        creditDays: creditDays,
        discountRate: discountRate,
        partyGroup: partyGroup,
        tags: tags,
        areaRoute: areaRoute,
        category: category,
        notes: notes,
        photoBase64: photoBase64,
        doNotRemind: doNotRemind,
      );
    });
    return savedId;
  }

  Future<void> archiveParty(String partyId, {bool archived = true}) async {
    await _commitMutation(
      (_) => Access(edit: true, partyIds: [partyId]),
      (db) {
      db.archiveParty(partyId, archived: archived);
    });
  }

  Future<void> deleteParty(String partyId) async {
    await _commitMutation(
      (_) => Access(delete: true, partyIds: [partyId]),
      (db) {
      db.deleteParty(partyId);
    });
  }

  Future<void> mergeParties({
    required String sourcePartyId,
    required String targetPartyId,
  }) async {
    await _commitMutation(
      (_) => Access(edit: true, partyIds: [sourcePartyId, targetPartyId]),
      (db) {
      db.mergeParties(
        sourcePartyId: sourcePartyId,
        targetPartyId: targetPartyId,
      );
    });
  }

  // ---------------------------------------------------------------------------
  // Phase 2: Branches, Attachments, Templates, Recurring, Follow-ups & Khata Tools
  // ---------------------------------------------------------------------------

  Future<String> saveBranch({
    String? id,
    required String name,
    String code = '',
    String address = '',
    String stateCode = '',
    bool isDefault = false,
  }) async {
    late String branchId;
    await _commitMutation(
      _settings,
      (db) {
      branchId = db.saveBranch(
        id: id,
        name: name,
        code: code,
        address: address,
        stateCode: stateCode,
        isDefault: isDefault,
      );
    });
    return branchId;
  }

  Future<void> archiveBranch(String branchId, {bool archived = true}) async {
    await _commitMutation(
      _settings,
      (db) => db.archiveBranch(branchId, archived: archived));
  }

  Future<String> addEntryAttachment({
    required String voucherId,
    required String fileName,
    required String mimeType,
    required String attachmentType,
    required String dataBase64,
    required int sizeBytes,
  }) async {
    late String attId;
    await _commitMutation(
      (_) => Access(create: true, voucherId: voucherId),
      (db) {
      attId = db.addEntryAttachment(
        voucherId: voucherId,
        fileName: fileName,
        mimeType: mimeType,
        attachmentType: attachmentType,
        dataBase64: dataBase64,
        sizeBytes: sizeBytes,
      );
    });
    return attId;
  }

  /// The open database, if the profile in use may see this entry.
  LedgerDatabase? _readerFor(String voucherId) {
    final db = _reader(const Access());
    if (db == null) return null;
    try {
      db.authorize(Access(voucherId: voucherId));
      return db;
    } on PermissionDeniedException {
      return null;
    }
  }

  List<EntryAttachment> getAttachmentsForVoucher(String voucherId) =>
      _readerFor(voucherId)?.getAttachmentsForVoucher(voucherId) ?? const [];

  Future<void> deleteEntryAttachment(String attachmentId) async {
    await _commitMutation(
      (db) => Access(delete: true, voucherId: db.voucherIdOfAttachment(attachmentId)),
      (db) {
      db.deleteEntryAttachment(attachmentId);
    });
  }

  Future<String> saveEntryTemplate({
    String? id,
    required String name,
    required VoucherType voucherType,
    required Money amount,
    PaymentMode paymentMode = PaymentMode.cash,
    String category = 'General',
    String narration = '',
    QtyMilli? quantity,
    Money? unitRate,
    String unit = 'PCS',
  }) async {
    late String tid;
    await _commitMutation(
      (_) => Access(create: id == null, edit: id != null),
      (db) {
      tid = db.saveEntryTemplate(
        id: id,
        name: name,
        voucherType: voucherType,
        amount: amount,
        paymentMode: paymentMode,
        category: category,
        narration: narration,
        quantity: quantity,
        unitRate: unitRate,
        unit: unit,
      );
    });
    return tid;
  }

  Future<void> deleteEntryTemplate(String id) async {
    await _commitMutation(
      (_) => const Access(edit: true),
      (db) => db.deleteEntryTemplate(id));
  }

  String? _partyOfRule(String? ruleId) => _ledgerDb
      ?.getRecurringKhataRules()
      .where((r) => r.id == ruleId)
      .firstOrNull
      ?.partyId;

  Future<String> saveRecurringKhataRule({
    String? id,
    required String title,
    String? partyId,
    required VoucherType voucherType,
    required Money amount,
    QtyMilli? quantity,
    Money? unitRate,
    String unit = 'PCS',
    String frequency = 'daily',
    required DateTime nextRunDate,
    String narration = '',
    bool isActive = true,
  }) async {
    late String rid;
    await _commitMutation(
      (_) => Access(
        create: id == null,
        edit: id != null,
        partyIds: [?partyId, ?_partyOfRule(id)],
        voucherType: voucherType,
      ),
      (db) {
      rid = db.saveRecurringKhataRule(
        id: id,
        title: title,
        partyId: partyId,
        voucherType: voucherType,
        amount: amount,
        quantity: quantity,
        unitRate: unitRate,
        unit: unit,
        frequency: frequency,
        nextRunDate: nextRunDate,
        narration: narration,
        isActive: isActive,
      );
    });
    return rid;
  }

  Future<void> toggleRecurringKhataRule(String id, bool isActive) async {
    await _commitMutation(
      (_) => Access(edit: true, partyIds: [?_partyOfRule(id)]),
      (db) => db.toggleRecurringKhataRule(id, isActive));
  }

  Future<void> deleteRecurringKhataRule(String id) async {
    await _commitMutation(
      (_) => Access(edit: true, partyIds: [?_partyOfRule(id)]),
      (db) => db.deleteRecurringKhataRule(id));
  }

  Future<int> postDueRecurringKhataRules() async {
    var count = 0;
    await _commitMutation(
      (_) => const Access(create: true),
      (db) {
      count = db.postDueRecurringKhataRules().length;
    });
    return count;
  }

  Future<String> addSplitPaymentEntry({
    required VoucherType voucherType,
    required String partyId,
    required List<SplitPaymentPart> parts,
    DateTime? entryDate,
    DateTime? dueDate,
    String? branchId,
    String category = 'Split Settlement',
    String narration = '',
    String? idempotencyKey,
  }) async {
    late String vid;
    await _commitMutation(
      (db) => Access(
        create: true,
        partyIds: [partyId],
        branchId: db.branchForNewEntry(branchId ?? _activeBranchId),
        voucherType: voucherType,
      ),
      (db) {
      vid = db.addSplitPaymentEntry(
        voucherType: voucherType,
        partyId: partyId,
        parts: parts,
        entryDate: entryDate,
        dueDate: dueDate,
        branchId: db.branchForNewEntry(branchId ?? _activeBranchId),
        category: category,
        narration: narration,
        idempotencyKey: idempotencyKey,
      );
    });
    return vid;
  }

  InterestCalculationResult calculateOverdueInterest({
    required Money principal,
    required int overdueDays,
    required RateBps annualRateBps,
    int graceDays = 0,
    bool isCompoundMonthly = false,
  }) {
    final db = _ledgerDb;
    if (db == null) {
      return InterestCalculationResult(
        principal: principal,
        overdueDays: overdueDays,
        chargeableDays: 0,
        annualRateBps: annualRateBps,
        isCompoundMonthly: isCompoundMonthly,
        interestAmount: Money.zero,
      );
    }
    return db.calculateOverdueInterest(
      principal: principal,
      overdueDays: overdueDays,
      annualRateBps: annualRateBps,
      graceDays: graceDays,
      isCompoundMonthly: isCompoundMonthly,
    );
  }

  Future<String> postOverdueInterestEntry({
    required String partyId,
    required InterestCalculationResult calculation,
    DateTime? entryDate,
    String narration = '',
  }) async {
    late String vid;
    await _commitMutation(
      (_) => Access(
        create: true,
        partyIds: [partyId],
        voucherType: VoucherType.interest,
      ),
      (db) {
      vid = db.postOverdueInterestEntry(
        partyId: partyId,
        calculation: calculation,
        entryDate: entryDate,
        narration: narration,
      );
    });
    return vid;
  }

  Future<String> postBadDebtWriteOff({
    required String partyId,
    required Money amount,
    DateTime? entryDate,
    String reason = 'Bad debt written off',
  }) async {
    late String vid;
    await _commitMutation(
      (_) => Access(
        create: true,
        edit: true,
        partyIds: [partyId],
        voucherType: VoucherType.badDebt,
      ),
      (db) {
      vid = db.postBadDebtWriteOff(
        partyId: partyId,
        amount: amount,
        entryDate: entryDate,
        reason: reason,
      );
    });
    return vid;
  }

  Future<String> addPartyFollowup({
    required String partyId,
    required String logType,
    required String note,
    Money promiseAmount = Money.zero,
    DateTime? followUpDate,
  }) async {
    late String fid;
    await _commitMutation(
      (_) => Access(create: true, partyIds: [partyId]),
      (db) {
      fid = db.addPartyFollowup(
        partyId: partyId,
        logType: logType,
        note: note,
        promiseAmount: promiseAmount,
        followUpDate: followUpDate,
      );
    });
    return fid;
  }

  List<PartyFollowup> getPartyFollowups(String partyId) =>
      activePermissions.allowsParty(partyId)
          ? _reader(const Access())?.getPartyFollowups(partyId) ?? const []
          : const [];

  List<CollectTodayItem> getCollectTodayList({String? routeFilter}) => [
        ...?_reader(const Access(balances: true))
            ?.getCollectTodayList(routeFilter: routeFilter)
            .where((i) => activePermissions.allowsParty(i.summary.party.id)),
      ];

  PartyPaymentScore getPartyPaymentScore(String partyId) =>
      _ledgerDb?.getPartyPaymentScore(partyId) ??
      const PartyPaymentScore(
        onTimePercent: 100,
        avgDelayDays: 0,
        evaluatedBills: 0,
      );

  Future<int> importPartiesFromVcfString(
    String vcfContent, {
    PartyType defaultType = PartyType.customer,
  }) async {
    final parsed = VcfContactParser.parse(vcfContent);
    if (parsed.isEmpty) return 0;
    var count = 0;
    await _commitMutation(
      (_) => const Access(create: true, partyIds: [_kNewParty]),
      (db) {
      count = db.importPartiesFromContacts(parsed, defaultType: defaultType);
    });
    return count;
  }

  Future<Uint8List> buildPartyStatementPdfBytes(String partyId) async {
    _reader(Access(export: true, balances: true, partyIds: [partyId]));
    final summary = getPartySummary(partyId);
    if (summary == null) throw StateError('Party not found');
    final rows = getPartyLedgerRows(partyId);
    return PdfExportService.generatePartyStatementPdf(
      business: profile,
      partySummary: summary,
      rows: rows,
    );
  }

  // ---------------------------------------------------------------------------
  // Entries, Invoices, Versioning, Recycle Bin & Cancellation
  // ---------------------------------------------------------------------------

  Future<String> addLedgerEntry({
    required VoucherType voucherType,
    required Money amount,
    DateTime? entryDate,
    DateTime? dueDate,
    String? partyId,
    String? accountId,
    String? toAccountId,
    String? branchId,
    QtyMilli? quantity,
    String unit = '',
    Money? unitRate,
    bool? isDebitOverride,
    RateBps gstRate = RateBps.zero,
    bool gstApplied = false,
    bool isInterstate = false,
    bool isTaxInclusive = false,
    PaymentMode paymentMode = PaymentMode.cash,
    String referenceNo = '',
    String category = 'General',
    String narration = '',
    String? idempotencyKey,
    bool bypassCreditLimitBlock = false,
    List<({String accountId, String? partyId, Money debit, Money credit, String narration})>? customJournalLines,
  }) async {
    late String entryId;
    await _commitMutation(
      (db) => Access(
        create: true,
        partyIds: [?partyId],
        branchId: db.branchForNewEntry(branchId ?? _activeBranchId),
        voucherType: voucherType,
      ),
      (db) {
      entryId = db.addLedgerEntry(
        voucherType: voucherType,
        amount: amount,
        entryDate: entryDate,
        dueDate: dueDate,
        partyId: partyId,
        accountId: accountId,
        toAccountId: toAccountId,
        branchId: db.branchForNewEntry(branchId ?? _activeBranchId),
        quantity: quantity,
        unit: unit,
        unitRate: unitRate,
        isDebitOverride: isDebitOverride,
        gstRate: gstRate,
        gstApplied: gstApplied,
        isInterstate: isInterstate,
        isTaxInclusive: isTaxInclusive,
        paymentMode: paymentMode,
        referenceNo: referenceNo,
        category: category,
        narration: narration,
        idempotencyKey: idempotencyKey,
        bypassCreditLimitBlock: bypassCreditLimitBlock,
        customJournalLines: customJournalLines,
      );
    });
    return entryId;
  }

  Future<void> updateLedgerEntry({
    required String id,
    required Money amount,
    required DateTime entryDate,
    DateTime? dueDate,
    String? accountId,
    String? toAccountId,
    required PaymentMode paymentMode,
    required String referenceNo,
    required String category,
    required String narration,
    bool? gstApplied,
    RateBps? gstRate,
    bool? isInterstate,
    bool amountIncludesTax = true,
    QtyMilli? quantity,
    String? unit,
    Money? unitRate,
    List<SplitPaymentPart>? splitParts,
    String reason = 'Edited entry',
  }) async {
    await _commitMutation(
      (_) => Access(edit: true, voucherId: id),
      (db) {
      db.updateLedgerEntry(
        id: id,
        amount: amount,
        entryDate: entryDate,
        dueDate: dueDate,
        accountId: accountId,
        toAccountId: toAccountId,
        paymentMode: paymentMode,
        referenceNo: referenceNo,
        category: category,
        narration: narration,
        gstApplied: gstApplied,
        gstRate: gstRate,
        isInterstate: isInterstate,
        amountIncludesTax: amountIncludesTax,
        quantity: quantity,
        unit: unit,
        unitRate: unitRate,
        splitParts: splitParts,
        reason: reason,
      );
    });
  }

  Future<void> deleteLedgerEntry(String id, {String reason = 'Moved to Recycle Bin'}) async {
    await _commitMutation(
      (_) => Access(delete: true, voucherId: id),
      (db) {
      db.deleteLedgerEntry(id, reason: reason);
    });
  }

  Future<void> restoreLedgerEntry(String id) async {
    await _commitMutation(
      (_) => Access(delete: true, voucherId: id),
      (db) => db.restoreLedgerEntry(id));
  }

  Future<void> purgeFromRecycleBin(String id) async {
    await _commitMutation(
      (_) => Access(delete: true, settings: true, voucherId: id),
      (db) => db.purgeFromRecycleBin(id));
  }

  Future<void> cancelInvoice(String invoiceId, {required String reason}) async {
    await _commitMutation(
      (_) => Access(delete: true, invoiceId: invoiceId),
      (db) => db.cancelInvoice(invoiceId, reason: reason));
  }

  Future<String> createInvoice({
    required VoucherType invoiceType,
    required String partyId,
    required DateTime invoiceDate,
    DateTime? dueDate,
    required String placeOfSupplyCode,
    required bool gstApplied,
    required bool isInterstate,
    bool isTaxInclusive = false,
    bool isReverseCharge = false,
    bool isComposition = false,
    bool isExportLut = false,
    required List<InvoiceLineItem> items,
    Money extraDiscount = Money.zero,
    Money extraCharges = Money.zero,
    Money extraChargesTax = Money.zero,
    bool autoRoundOff = true,
    Money paidAmount = Money.zero,
    PaymentMode paymentMode = PaymentMode.credit,
    String? accountId,
    String irn = '',
    String ackNo = '',
    String ewayBillNo = '',
    String vehicleNo = '',
    String lrNo = '',
    String transporterName = '',
    String notes = '',
    String? branchId,
    String? idempotencyKey,
  }) async {
    late String invoiceId;
    await _commitMutation(
      (db) => Access(
        create: true,
        partyIds: [partyId],
        branchId: db.branchForNewEntry(branchId ?? _activeBranchId),
        voucherType: invoiceType,
      ),
      (db) {
      invoiceId = db.createInvoice(
        invoiceType: invoiceType,
        partyId: partyId,
        invoiceDate: invoiceDate,
        dueDate: dueDate,
        placeOfSupplyCode: placeOfSupplyCode,
        gstApplied: gstApplied,
        isInterstate: isInterstate,
        isTaxInclusive: isTaxInclusive,
        isReverseCharge: isReverseCharge,
        isComposition: isComposition,
        isExportLut: isExportLut,
        items: items,
        extraDiscount: extraDiscount,
        extraCharges: extraCharges,
        extraChargesTax: extraChargesTax,
        autoRoundOff: autoRoundOff,
        paidAmount: paidAmount,
        paymentMode: paymentMode,
        accountId: accountId,
        irn: irn,
        ackNo: ackNo,
        ewayBillNo: ewayBillNo,
        vehicleNo: vehicleNo,
        lrNo: lrNo,
        transporterName: transporterName,
        notes: notes,
        branchId: db.branchForNewEntry(branchId ?? _activeBranchId),
        idempotencyKey: idempotencyKey,
      );
    });
    return invoiceId;
  }

  // ---------------------------------------------------------------------------
  // Queries & Financial Reports
  // ---------------------------------------------------------------------------

  List<RunningLedgerRow> getPartyLedgerRows(String partyId) =>
      [
        ...?_reader(const Access())
            ?.getPartyLedgerRows(partyId)
            .where((r) => _ledgerDb!.canSeeEntry(r.entry)),
      ];

  List<JournalLine> getJournalLinesForVoucher(String voucherId) =>
      _readerFor(voucherId)?.getJournalLinesForVoucher(voucherId) ?? const [];

  List<EntityVersion> getEntityVersions(String entityType, String entityId) =>
      (entityType == 'voucher' ? _readerFor(entityId) : _reader(const Access(balances: true)))
          ?.getEntityVersions(entityType, entityId) ??
      const [];

  Invoice? getInvoiceById(String invoiceId) {
    final inv = _reader(const Access())?.getInvoiceById(invoiceId);
    return inv != null && activePermissions.allowsParty(inv.partyId) ? inv : null;
  }

  List<LedgerEntry> queryEntries({
    DateTime? startDate,
    DateTime? endDate,
    VoucherType? voucherType,
    String? accountId,
    String? partyId,
    String? searchQuery,
  }) {
    final db = _reader(const Access());
    if (db == null) return const [];
    return db.visibleEntries(
      db.getEntries(
        startDate: startDate,
        endDate: endDate,
        voucherType: voucherType,
        accountId: accountId,
        partyId: partyId,
        searchQuery: searchQuery,
      ),
    );
  }

  List<AgingRow> getAgingReport({required bool receivables}) => [
        ...?_reader(const Access(balances: true))
            ?.getAgingReport(receivables: receivables)
            .where((r) => activePermissions.allowsParty(r.partySummary.party.id)),
      ];

  static const _kProfitReport = Access(balances: true, profit: true, wholeBusiness: true);

  ProfitAndLossReport getProfitAndLoss({DateTime? startDate, DateTime? endDate}) =>
      _reader(_kProfitReport)?.getProfitAndLoss(startDate: startDate, endDate: endDate) ??
      const ProfitAndLossReport(
        totalSales: Money.zero,
        otherIncome: Money.zero,
        totalPurchases: Money.zero,
        operatingExpenses: Money.zero,
        expenseByCategory: {},
        incomeByCategory: {},
      );

  TrialBalanceReport getTrialBalance({DateTime? asOfDate}) =>
      _reader(_kProfitReport)?.getTrialBalance(asOfDate: asOfDate) ??
      const TrialBalanceReport(
        rows: [],
        totalDebit: Money.zero,
        totalCredit: Money.zero,
      );

  BalanceSheetReport getBalanceSheet({DateTime? asOfDate}) =>
      _reader(_kProfitReport)?.getBalanceSheet(asOfDate: asOfDate) ??
      const BalanceSheetReport(
        assets: [],
        liabilities: [],
        equity: [],
        netProfitOrLoss: Money.zero,
        totalAssets: Money.zero,
        totalLiabilitiesAndEquity: Money.zero,
      );

  GstSummaryReport getGstSummary({DateTime? startDate, DateTime? endDate}) =>
      _reader(const Access(balances: true, wholeBusiness: true))?.getGstSummary(startDate: startDate, endDate: endDate) ??
      const GstSummaryReport(
        outwardTaxable: Money.zero,
        outwardCgst: Money.zero,
        outwardSgst: Money.zero,
        outwardIgst: Money.zero,
        outwardCess: Money.zero,
        b2bTaxable: Money.zero,
        b2cTaxable: Money.zero,
        outwardInvoiceCount: 0,
        inwardTaxable: Money.zero,
        inwardCgst: Money.zero,
        inwardSgst: Money.zero,
        inwardIgst: Money.zero,
        inwardCess: Money.zero,
        inwardInvoiceCount: 0,
        outwardRateBuckets: [],
        inwardRateBuckets: [],
        hsnRows: [],
      );

  List<AuditLogEntry> getAuditLogs() =>
      canManageSettings ? _reader(const Access())?.getAuditLogs() ?? const [] : const [];

  // ---------------------------------------------------------------------------
  // Exports
  // ---------------------------------------------------------------------------

  Future<String> exportPartyStatementPdf(String partyId) async {
    _reader(Access(export: true, balances: true, partyIds: [partyId]));
    final summary = getPartySummary(partyId);
    if (summary == null) throw StateError('Party not found');
    final rows = getPartyLedgerRows(partyId);
    final bytes = await PdfExportService.generatePartyStatementPdf(
      business: profile,
      partySummary: summary,
      rows: rows,
    );
    final safeName = summary.party.name.replaceAll(RegExp(r'[^a-zA-Z0-9]+'), '_');
    return VaultFileStore.exportOrShareBytes(
      fileName: 'Ledger_$safeName.pdf',
      bytes: bytes,
      mimeType: 'application/pdf',
      subject: '${summary.party.name} — Party Ledger Statement',
    );
  }

  Future<String> exportInvoicePdf(String invoiceId) async {
    _reader(Access(export: true, invoiceId: invoiceId));
    final invoice = getInvoiceById(invoiceId);
    if (invoice == null) throw StateError('Invoice not found');
    final party = getPartySummary(invoice.partyId)?.party;
    final bytes = await PdfExportService.generateInvoicePdf(
      business: profile,
      invoice: invoice,
      party: party,
    );
    final safeNo = invoice.invoiceNo.replaceAll(RegExp(r'[^a-zA-Z0-9]+'), '_');
    return VaultFileStore.exportOrShareBytes(
      fileName: '$safeNo.pdf',
      bytes: bytes,
      mimeType: 'application/pdf',
      subject: '${invoice.invoiceNo} — ${profile.businessName}',
    );
  }

  Future<String> exportOutstandingPdf() async {
    _reader(const Access(export: true, balances: true));
    final bytes = await PdfExportService.generateOutstandingPdf(
      business: profile,
      receivables: getAgingReport(receivables: true),
      payables: getAgingReport(receivables: false),
    );
    return VaultFileStore.exportOrShareBytes(
      fileName: 'SMRT_Outstanding_Report.pdf',
      bytes: bytes,
      mimeType: 'application/pdf',
      subject: '${profile.businessName} — Outstanding & Aging Report',
    );
  }

  Future<String> exportPartiesCsv() async {
    _reader(const Access(export: true, balances: true));
    final bytes = CsvExportService.exportPartiesCsv(_parties);
    return VaultFileStore.exportOrShareBytes(
      fileName: 'SMRT_Parties.csv',
      bytes: bytes,
      mimeType: 'text/csv',
      subject: '${profile.businessName} — Parties Export',
    );
  }

  Future<String> exportDaybookCsv({DateTime? start, DateTime? end}) async {
    _reader(const Access(export: true));
    final entries = queryEntries(startDate: start, endDate: end);
    final bytes = CsvExportService.exportDaybookCsv(entries);
    return VaultFileStore.exportOrShareBytes(
      fileName: 'SMRT_Daybook.csv',
      bytes: bytes,
      mimeType: 'text/csv',
      subject: '${profile.businessName} — Daybook Export',
    );
  }

  Future<String> exportGstSummaryCsv({DateTime? start, DateTime? end}) async {
    _reader(const Access(export: true));
    final bytes = CsvExportService.exportGstSummaryCsv(
      getGstSummary(startDate: start, endDate: end),
    );
    return VaultFileStore.exportOrShareBytes(
      fileName: 'SMRT_GST_Summary.csv',
      bytes: bytes,
      mimeType: 'text/csv',
      subject: '${profile.businessName} — GST GSTR-1 / ITC Summary',
    );
  }

  @override
  void dispose() {
    unawaited(lockVault(silent: true));
    super.dispose();
  }
}

class LedgerScope extends InheritedNotifier<LedgerController> {
  const LedgerScope({
    super.key,
    required LedgerController controller,
    required super.child,
  }) : super(notifier: controller);

  static LedgerController of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<LedgerScope>();
    assert(scope != null, 'LedgerScope not found in widget tree');
    return scope!.notifier!;
  }
}
