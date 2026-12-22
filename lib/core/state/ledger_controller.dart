import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../constants/accounting_constants.dart';
import '../constants/gst_rates.dart';
import '../crypto/recovery_key.dart';
import '../crypto/smrt_vault_codec.dart';
import '../database/access_control.dart';
import '../database/ledger_database.dart';
import '../database/open_items.dart';
import '../database/phase2_khata_ops.dart';
import '../database/sample_vault_seeder.dart';
import '../database/schema.dart';
import '../device/device_key.dart';
import '../device/printer.dart';
import '../l10n/tr.dart';
import '../models/app_look.dart';
import '../models/app_part.dart';
import '../models/custom_field.dart';
import '../models/account.dart';
import '../models/bank.dart';
import '../models/bill_draft.dart';
import '../models/bill_settings.dart';
import '../models/books.dart';
import '../models/business_profile.dart';
import '../models/counter.dart';
import '../models/health.dart';
import '../models/import_data.dart';
import '../models/invoice.dart';
import '../models/forecast.dart';
import '../models/item.dart';
import '../models/ledger_entry.dart';
import '../models/money.dart';
import '../models/party.dart';
import '../models/payroll.dart';
import '../models/payment_account.dart';
import '../models/payments.dart';
import '../models/report_models.dart';
import '../models/report_spec.dart';
import '../models/report_table.dart';
import '../models/stock.dart';
import '../models/vault_entities.dart';
import '../services/bill_pdf.dart';
import '../services/gst_returns.dart';
import '../services/gstr2b.dart';
import '../services/item_import.dart';
import '../services/label_pdf.dart';
import '../services/open_export.dart';
import '../services/pdf_export_service.dart';
import '../services/report_export.dart';
import '../services/tally_xml.dart';
import '../services/vcf_contact_parser.dart';
import '../storage/backup_store.dart';
import '../storage/sqlite_engine.dart';
import '../storage/vault_file_store.dart';
import '../utils/date_helpers.dart';

part 'app_parts.dart';
part 'backup_actions.dart';
part 'billing_actions.dart';
part 'books_actions.dart';
part 'device_opening.dart';
part 'import_actions.dart';
part 'report_actions.dart';
part 'search_actions.dart';
part 'staff_actions.dart';
part 'stock_actions.dart';

const String _kThemePrefKey = 'smrt_theme_mode_v1';
const String _kAutoLockPrefKey = 'smrt_auto_lock_minutes_v1';

enum VaultSaveStatus {
  saved,
  saving,
  unsavedToOriginal,
  readOnly,
  conflict,
  failed,
}

/// The open file has changes that could be stored neither in the file nor on this device, so
/// closing it would lose them.
class UnsavedChangesException implements Exception {
  const UnsavedChangesException();

  @override
  String toString() =>
      'Your last changes are not saved yet. Save or export the open file first.';
}

/// A decrypted file that is about to become the open book.
class _OpenedFile {
  final Uint8List bytes;

  /// [vaultDigest] of what is in the file now, which is not always [bytes].
  final String digest;
  final DecryptedVaultPayload payload;

  /// [bytes] are changes from an earlier session that never reached the file.
  final bool isUnsavedCopy;
  final VaultConflictException? conflict;

  const _OpenedFile({
    required this.bytes,
    required this.digest,
    required this.payload,
    this.isUnsavedCopy = false,
    this.conflict,
  });
}

/// Reactive application controller owning:
/// - v2 Argon2id + DEK-wrapped `.smrtledg` vault lifecycle (with v1→v2 verified upgrade)
/// - Real carry-one-file write-back, conflict detection, and `.smrtlock` lock markers
/// - Double-entry integer-paise accounting state, profiles, branches, templates, recurring khata, collections & reports
class LedgerController extends ChangeNotifier {
  ThemeMode _themeMode = ThemeMode.light;
  AppLook _look = const AppLook();
  int _autoLockMinutes = 15;
  bool _privacyMode = false;
  bool _khataAsTable = false;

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
  VaultConflictException? _pendingConflict;
  DateTime? _lastSavedAt;

  /// [vaultDigest] of the file as this app last read or wrote it.
  String _knownDigest = '';

  // Saving
  Future<void>? _saving;
  bool _dirty = false;
  bool _forceNextSave = false;
  String? _saveError;
  bool _unsavedCopyKept = false;

  // Backups
  BackupRules _backupRules = const BackupRules();
  String? _backupProblem;
  DateTime? _backedUpOn;
  DateTime? _lastCopyTaken;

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
  List<ItemStock>? _itemsCache;
  List<String>? _favouritesCache;
  Map<String, Object?>? _partsCache;
  final List<String> _recents = [];
  List<ForecastStep>? _forecastCache;
  List<BookAlert>? _alertsCache;
  List<PartySummary> _archivedParties = [];
  List<PaymentAccount> _accounts = [];
  List<LedgerEntry> _recentEntries = [];
  List<LedgerEntry> _recycleBin = [];
  List<FinancialYearRecord> _financialYears = [];
  DashboardStats? _dashboardStats;
  Map<String, int> _vaultCounts = const {};

  // Getters
  ThemeMode get themeMode => _themeMode;
  AppLook get look => _look;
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
  bool get hasPendingExportToOriginal => _activeVaultRef?.hasUnexportedChanges ?? false;

  /// Why the last save failed, or null.
  String? get saveError => _saveError;

  /// The book on screen has changes its file does not have.
  bool get hasUnsavedChanges => _dirty;
  bool get isSaving => _saving != null;

  /// The changes the file does not have are kept, encrypted, on this device.
  bool get unsavedChangesAreKept => _unsavedCopyKept;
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

  /// Archived ones too, for the screen where they are managed.
  List<BranchRecord> get allBranches =>
      _reader(const Access(settings: true))?.getBranches(includeArchived: true) ?? const [];
  String? get activeBranchId => _activeBranchId;
  List<EntryTemplate> get entryTemplates => _entryTemplates;
  List<RecurringKhataRule> get recurringRules => _recurringRules;
  List<LedgerAccount> get chartOfAccounts => _chartOfAccounts;
  /// To damage a file on purpose.
  @visibleForTesting
  LedgerDatabase? get databaseForTest => _ledgerDb;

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
    _look = AppLook(
      textScale: prefs.getDouble('smrt_text_scale') ?? 1,
      highContrast: prefs.getBool('smrt_high_contrast') ?? false,
      language: prefs.getString('smrt_language') ?? '',
    );
    await Tr.use(_look.shownLanguage);
    _autoLockMinutes = prefs.getInt(_kAutoLockPrefKey) ?? 15;
    _khataAsTable = prefs.getBool('smrt_khata_table') ?? false;
    _readBackupRules(prefs);
    await refreshAvailableVaults();
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    _themeMode = mode;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_kThemePrefKey, mode.index);
  }

  Future<void> setLook(AppLook look) async {
    await Tr.use(look.shownLanguage);
    _look = look;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble('smrt_text_scale', look.textScale);
    await prefs.setBool('smrt_high_contrast', look.highContrast);
    await prefs.setString('smrt_language', look.language);
  }

  /// Whether a party's khata is shown as a table instead of a timeline.
  bool get khataAsTable => _khataAsTable;

  Future<void> setKhataAsTable(bool value) async {
    _khataAsTable = value;
    notifyListeners();
    await (await SharedPreferences.getInstance()).setBool('smrt_khata_table', value);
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

  /// For the parts of this class in other files.
  void _changed() => notifyListeners();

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
    String logoBase64 = '',
    String signatureBase64 = '',
    BusinessType businessType = BusinessType.wholesale,
    bool gstEnabled = true,
    int fyStartMonth = 4,
    Money openingCash = Money.zero,
    Money openingBank = Money.zero,
    bool generateRecoveryKey = true,
    Argon2Params kdfParams = const Argon2Params(),
  }) async {
    _setBusy(true, 'Creating your business file...');
    try {
      await _closeCurrent();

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
      if (logoBase64.isNotEmpty || signatureBase64.isNotEmpty) {
        ledger.updateBusinessProfile(
          ledger.getBusinessProfile().copyWith(
                logoBase64: logoBase64,
                signatureBase64: signatureBase64,
              ),
        );
      }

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

      _knownDigest = await fileDigest(encrypted);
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
    _setBusy(true, 'Preparing the sample business...');
    try {
      await _closeCurrent();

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

      _knownDigest = await fileDigest(encrypted);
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
    await _unlock(
      ref,
      (bytes) => SmrtVaultCodec.decrypt(fileBytes: bytes, passwordOrRecoveryKey: passwordOrRecoveryKey),
      passwordOrRecoveryKey,
      openReadOnly: openReadOnly,
    );
    await _notePasswordTyped(ref);
  }

  Future<void> _unlock(
    VaultFileRef ref,
    Future<DecryptedVaultPayload> Function(Uint8List bytes) decrypt,
    String? secret, {
    required bool openReadOnly,
  }) async {
    _setBusy(true, 'Unlocking...');
    try {
      final found = await _readForOpening(ref, decrypt, openReadOnly);
      await _open(ref, found, secret, openReadOnly: openReadOnly);
      if (_isReadOnlySession) return;
      _noteOpened(
        found.payload.unlockedWithRecoveryKey
            ? 'Unlocked ${ref.fileName} using 24-word Recovery Key'
            : 'Unlocked ${ref.fileName}',
      );
      if (found.isUnsavedCopy) {
        _dirty = true;
        _unsavedCopyKept = true;
        if (found.conflict != null) {
          _pendingConflict = found.conflict;
          _saveStatus = VaultSaveStatus.conflict;
          notifyListeners();
        } else {
          await _save();
        }
      }
    } finally {
      _setBusy(false);
    }
  }

  /// Being opened is recorded in the audit log, but written to the file only with the next real
  /// change. Otherwise just looking at a file on one device would make a conflict on another.
  void _noteOpened(String summary) {
    _ledgerDb!.recordAuditEvent(eventType: 'VAULT_UNLOCKED', summary: summary);
    _reloadSnapshots();
  }

  /// Reads and decrypts [ref]. If an earlier save could not be finished, its changes are used.
  Future<_OpenedFile> _readForOpening(
    VaultFileRef ref,
    Future<DecryptedVaultPayload> Function(Uint8List bytes) decrypt,
    bool openReadOnly,
  ) async {
    Uint8List? disk;
    Object? diskError;
    try {
      disk = await VaultFileStore.readVaultBytes(ref);
    } catch (e) {
      diskError = e;
    }
    final kept = openReadOnly ? null : await VaultFileStore.readUnsavedCopy(ref);

    Future<_OpenedFile> openDisk() async {
      if (disk == null) throw diskError!;
      return _OpenedFile(
        bytes: disk,
        digest: await fileDigest(disk),
        payload: await decrypt(disk!),
      );
    }

    if (kept == null) return openDisk();
    final diskDigest = disk == null ? null : await fileDigest(disk);
    if (diskDigest == await fileDigest(kept.bytes)) {
      // The write did finish; the app was stopped before it could note that.
      await VaultFileStore.dropUnsavedCopy(ref);
      return openDisk();
    }

    final DecryptedVaultPayload mine;
    try {
      mine = await decrypt(kept.bytes);
    } on VaultCryptoException {
      // The password was changed elsewhere in the meantime. Open the file, and keep the changes
      // as a separate file that still has the old password.
      final opened = await openDisk();
      await VaultFileStore.createVaultFile(
        baseName: '${ref.displayName}_unsaved_changes',
        displayName: '${ref.displayName} (unsaved changes, old password)',
        encryptedBytes: kept.bytes,
      );
      await VaultFileStore.dropUnsavedCopy(ref);
      return opened;
    }

    final untouched = diskDigest == kept.baseDigest;
    final halfWritten = disk != null && kept.wasCutShortAs(disk);
    return _OpenedFile(
      bytes: kept.bytes,
      digest: diskDigest ?? kept.baseDigest,
      payload: mine,
      isUnsavedCopy: true,
      conflict: untouched || halfWritten
          ? null
          : disk != null
              ? VaultConflictException(
                  VaultConflictKind.changed,
                  '"${ref.fileName}" was changed somewhere else while changes from this device were waiting to be saved. You are looking at this device\'s version.',
                )
              : VaultConflictException(
                  diskError is VaultMissingException
                      ? VaultConflictKind.missing
                      : VaultConflictKind.cannotCheck,
                  '${VaultFileStore.describeFileError(diskError!)} You are looking at the version kept on this device.',
                ),
    );
  }

  /// Makes [found] the open book. The one that was open stays open until the new one is ready.
  Future<void> _open(
    VaultFileRef ref,
    _OpenedFile found,
    String? secret, {
    bool openReadOnly = false,
    bool discardCurrent = false,
  }) async {
    final payload = found.payload;
    final session = await SmrtSqliteEngine.openFromBytes(payload.sqliteBytes);
    final bool isV1;
    final LedgerDatabase ledger;
    final String businessName;
    try {
      isV1 = payload.needsFormatUpgrade || LedgerSchema.detectSchemaVersion(session.db) == 1;
      LedgerSchema.prepareForUse(session.db);
      ledger = LedgerDatabase(session.db);
      businessName = ledger.getBusinessProfile().businessName;
      await _closeCurrent(discardUnsaved: discardCurrent);
    } catch (_) {
      session.disposeAndWipe();
      payload.sessionKey.wipe();
      rethrow;
    }
    if (isV1) {
      // Migrated in memory only. The file is not touched until the user approves the upgrade, and
      // the original bytes are backed up first (§3.3).
      _pendingLegacyV1Bytes = found.bytes;
      _pendingLegacyPassword = secret;
    }
    final updatedRef = ref.copyWith(displayName: businessName, sizeBytes: found.bytes.length);
    _knownDigest = found.digest;
    await _activateUnlockedSession(
      session: session,
      ledger: ledger,
      sessionKey: payload.sessionKey,
      ref: updatedRef,
      meta: payload.metadata.copyWith(businessName: businessName),
      readOnly: openReadOnly || isV1,
    );
    await VaultFileStore.rememberRecentVault(updatedRef);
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
    _setBusy(true, 'Making a backup and updating the file...');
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
      _reloadSnapshots();
      await _save();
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
    _setBusy(true, 'Unlocking ${picked.fileName}...');
    try {
      final payload = await SmrtVaultCodec.decrypt(
        fileBytes: picked.bytes,
        passwordOrRecoveryKey: passwordOrRecoveryKey,
      );
      final ref = await VaultFileStore.registerOrImportExternalVault(
        picked: picked,
        displayName: payload.metadata.businessName,
      );
      if (!openReadOnly && await VaultFileStore.readUnsavedCopy(ref) != null) {
        payload.sessionKey.wipe();
        await unlockVault(ref, passwordOrRecoveryKey);
        return;
      }
      try {
        await _open(
          ref,
          _OpenedFile(bytes: picked.bytes, digest: await fileDigest(picked.bytes), payload: payload),
          passwordOrRecoveryKey,
          openReadOnly: openReadOnly,
        );
      } catch (_) {
        // Leave no copy or recent entry behind for a file that cannot be used.
        ref.canWriteOriginal
            ? await VaultFileStore.forgetRecentVault(ref.id)
            : await VaultFileStore.deleteLocalVault(ref);
        rethrow;
      }
      if (!_isReadOnlySession) _noteOpened('Opened ${picked.fileName}');
      await refreshAvailableVaults();
    } finally {
      _setBusy(false);
    }
  }

  /// The status when the file holds everything.
  VaultSaveStatus get _savedStatus => hasPendingExportToOriginal
      ? VaultSaveStatus.unsavedToOriginal
      : VaultSaveStatus.saved;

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
    _dirty = false;
    _saveError = null;
    _unsavedCopyKept = false;
    _lastSavedAt = null;
    _saveStatus = readOnly ? VaultSaveStatus.readOnly : _savedStatus;

    if (!readOnly) await _writeLockMarker(ref);
    _reloadSnapshots();
    await _noteBackupKey();
  }

  Future<void> _writeLockMarker(VaultFileRef ref) => VaultFileStore.writeLockMarker(
        ref,
        VaultLockMarker(
          deviceName: VaultFileStore.currentDeviceName,
          openedAt: DateTime.now().toUtc(),
        ),
      );

  /// Changes the master password by re-wrapping ONLY the 32-byte DEK slot without
  /// re-encrypting the SQLite payload bytes (§3.3)!
  Future<void> changeVaultPassword({
    required String currentPassword,
    required String newPassword,
  }) =>
      _changeKeys(
        currentPassword: currentPassword,
        newPassword: newPassword,
        eventType: 'PASSWORD_CHANGED',
        summary: 'Changed the file password',
      );

  /// Generates a fresh 24-word Recovery Key and re-wraps Slot 2 without re-encrypting payload.
  Future<String> regenerateRecoveryKey(String currentPassword) async {
    final phrase = VaultRecoveryKey.generatePhrase();
    await _changeKeys(
      currentPassword: currentPassword,
      newPassword: currentPassword,
      newRecoveryPhrase: phrase,
      eventType: 'RECOVERY_KEY_ROTATED',
      summary: 'Generated new 24-word Recovery Key slot',
    );
    return phrase;
  }

  /// The new keys are used only once the file holding them has been written, so a failure leaves
  /// the old password working.
  Future<void> _changeKeys({
    required String currentPassword,
    required String newPassword,
    String? newRecoveryPhrase,
    required String eventType,
    required String summary,
  }) async {
    if (!isUnlocked || _activeVaultRef == null) throw StateError('Vault is locked.');
    if (_isReadOnlySession) {
      throw const FinancialIntegrityException('This file is open in read-only mode.');
    }
    _ledgerDb!.authorize(const Access(owner: true));
    _setBusy(true, 'Changing the password...');
    try {
      if (_dirty) await _save();
      if (_dirty) throw const UnsavedChangesException();
      final currentBytes = await VaultFileStore.readVaultBytes(_activeVaultRef!);
      final verified = await SmrtVaultCodec.decrypt(
        fileBytes: currentBytes,
        passwordOrRecoveryKey: currentPassword,
      );
      verified.sessionKey.wipe();
      if (newRecoveryPhrase != null && verified.unlockedWithRecoveryKey) {
        throw const FinancialIntegrityException('Enter the file password, not the recovery key.');
      }

      final (rewrapped, newKey) = await SmrtVaultCodec.rewrapKeySlotsInPlace(
        existingV2Bytes: currentBytes,
        currentSessionKey: _sessionKey!,
        newPassword: newPassword,
        newRecoveryKeyPhrase: newRecoveryPhrase,
      );
      try {
        _activeVaultRef = await VaultFileStore.writeVaultBytes(
          _activeVaultRef!,
          rewrapped,
          expectedDigest: _knownDigest,
        );
      } catch (_) {
        newKey.wipe();
        // The write may have stopped half way. Put the file back with the keys still in use.
        await _save();
        rethrow;
      }
      _knownDigest = await fileDigest(rewrapped);
      _sessionKey!.wipe();
      _sessionKey = newKey;
      if (newPassword != currentPassword) await turnOffDeviceOpening(_activeVaultRef!);
      _ledgerDb!.recordAuditEvent(eventType: eventType, summary: summary);
      _reloadSnapshots();
      await _save();
    } finally {
      _setBusy(false);
    }
  }

  // Conflict Resolution Actions (§3.4)
  Future<void> resolveConflictOverwrite() => _save(forceOverwrite: true);

  Future<VaultFileRef> resolveConflictSaveAsCopy() async {
    if (!isUnlocked) throw StateError('Vault is locked.');
    await _saving;
    final old = _activeVaultRef!;
    final (encrypted, meta) = await _encryptCurrent();
    final copyRef = await VaultFileStore.createVaultFile(
      baseName: '${profile.businessName}_copy',
      displayName: '${profile.businessName} (Copy)',
      encryptedBytes: encrypted,
    );
    await VaultFileStore.dropUnsavedCopy(old);
    await VaultFileStore.removeLockMarker(old);
    await _writeLockMarker(copyRef);
    _activeVaultRef = copyRef;
    _knownDigest = await fileDigest(encrypted);
    _markSaved(meta);
    await refreshAvailableVaults();
    return copyRef;
  }

  /// Opens the version that is in the file now. The changes made here are lost.
  Future<void> resolveConflictReloadTheirs() async {
    final ref = _activeVaultRef;
    if (ref == null || _sessionKey == null) return;
    _setBusy(true, 'Opening the other version...');
    try {
      await _saving;
      final bytes = await VaultFileStore.readVaultBytes(ref);
      final payload = await SmrtVaultCodec.decryptOtherVersion(
        fileBytes: bytes,
        current: _sessionKey!,
      );
      final me = _activeProfile?.id;
      await _open(
        ref,
        _OpenedFile(bytes: bytes, digest: await fileDigest(bytes), payload: payload),
        null,
        discardCurrent: true,
      );
      // Same person, same device: do not ask for the PIN again if the profile still exists.
      final same = _ledgerDb!.getProfiles().where((p) => p.id == me).firstOrNull;
      if (same != null) _ledgerDb!.setActiveProfile(same);
      _reloadSnapshots();
    } finally {
      _setBusy(false);
    }
  }

  Future<void> forgetRecentVault(VaultFileRef ref) async {
    await turnOffDeviceOpening(ref);
    await VaultFileStore.forgetRecentVault(ref.id);
    await refreshAvailableVaults();
  }

  Future<void> deleteLocalVault(VaultFileRef ref) async {
    if (_activeVaultRef?.id == ref.id) await lockVault(discardUnsaved: true);
    await VaultFileStore.deleteLocalVault(ref);
    await refreshAvailableVaults();
  }

  /// The open book as it is on screen, encrypted, whether or not it could be saved.
  Future<Uint8List> encryptedCopy() async {
    if (!isUnlocked) throw StateError('No file is open.');
    // A copy is also how changes leave a device that cannot write to the original file, so that
    // case is always allowed. The copy is encrypted with the same password either way.
    if (!hasPendingExportToOriginal && !_dirty) {
      _ledgerDb!.authorize(const Access(export: true));
    }
    // An old-format file is handed over as it is until its upgrade is approved.
    return _pendingLegacyV1Bytes ?? (await _encryptCurrent()).$1;
  }

  Future<String?> exportEncryptedVaultCopy({bool preferSaveDialog = false}) async {
    final bytes = await encryptedCopy();
    final msg = await VaultFileStore.exportOrShareBytes(
      fileName: _activeVaultRef!.fileName,
      bytes: bytes,
      mimeType: 'application/octet-stream',
      subject: '${profile.businessName} — Encrypted SMRT Ledger Vault',
      preferSaveDialog: preferSaveDialog,
    );
    final ref = _activeVaultRef;
    if (msg != null && ref != null) {
      await _copyTaken('Exported an encrypted copy');
      // Where the user's own file cannot be written, saving this note would make the copy they
      // just took look out of date. It goes along with the next change instead.
      if (ref.canWriteOriginal) await _save();
    }
    if (msg != null && ref != null && ref.hasUnexportedChanges) {
      _activeVaultRef = ref.copyWith(hasUnexportedChanges: false);
      await VaultFileStore.rememberRecentVault(_activeVaultRef!);
      if (_saveStatus == VaultSaveStatus.unsavedToOriginal) _saveStatus = VaultSaveStatus.saved;
      notifyListeners();
    }
    return msg;
  }

  /// Closes the open file. Changes that cannot be written to it are kept on this device and added
  /// the next time it is opened. Returns false, and stays open, if they cannot be kept either and
  /// [discardUnsaved] is not set.
  Future<bool> lockVault({bool silent = false, bool discardUnsaved = false}) async {
    if (!discardUnsaved) await _keepOpenWork();
    await _saving;
    if (_dirty && !discardUnsaved) {
      await _save();
      if (_dirty && !_unsavedCopyKept) return false;
    }
    final ref = _activeVaultRef;
    if (ref != null && !_isReadOnlySession) {
      if (discardUnsaved) await VaultFileStore.dropUnsavedCopy(ref);
      await VaultFileStore.removeLockMarker(ref);
      await VaultFileStore.clearSharedFiles();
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
    _dirty = false;
    _saveError = null;
    _unsavedCopyKept = false;
    _profile = null;
    _profiles = [];
    _activeProfile = null;
    _clearBookSnapshots();
    if (!silent) await refreshAvailableVaults();
    return true;
  }

  Future<void> _closeCurrent({bool discardUnsaved = false}) async {
    if (!await lockVault(silent: true, discardUnsaved: discardUnsaved)) {
      throw const UnsavedChangesException();
    }
  }

  // ---------------------------------------------------------------------------
  // Saving
  // ---------------------------------------------------------------------------

  /// Finishes once every change is in the file, or the save has failed.
  Future<void> saveNow() async => _dirty ? await _save() : await _saving;

  /// Writes the open book to its file. Never throws: the change is already in the book, so a
  /// caller that saw an error would make the user enter it twice. [saveStatus] says how it went.
  ///
  /// Only one save runs at a time. A change made meanwhile is picked up before it finishes.
  Future<void> _save({bool forceOverwrite = false}) {
    if (!isUnlocked || _isReadOnlySession || _pendingLegacyV1Bytes != null) {
      return Future.value();
    }
    _dirty = true;
    _forceNextSave |= forceOverwrite;
    return _saving ??= _runSave();
  }

  /// Saves that are still at work, also after the file is written and the status says "saved".
  @visibleForTesting
  static int runningSaves = 0;

  Future<void> _runSave() async {
    runningSaves++;
    try {
      await _saveLoop();
    } finally {
      runningSaves--;
      _saving = null;
    }
  }

  Future<void> _saveLoop() async {
    do {
      _dirty = false;
      final force = _forceNextSave;
      _forceNextSave = false;
      _saveStatus = VaultSaveStatus.saving;
      notifyListeners();

      await _dailyBackup();
      Uint8List? encrypted;
      try {
        final VaultEncryptedMetadata meta;
        (encrypted, meta) = await _encryptCurrent();
        _activeVaultRef = await VaultFileStore.writeVaultBytes(
          _activeVaultRef!,
          encrypted,
          updatedDisplayName: profile.businessName,
          expectedDigest: _knownDigest,
          forceOverwrite: force,
        );
        _knownDigest = await fileDigest(encrypted);
        await _backupAfterSave(encrypted, meta.revision);
        _markSaved(meta);
      } catch (e) {
        _dirty = true;
        _unsavedCopyKept = encrypted != null &&
            await VaultFileStore.keepUnsavedCopy(
              _activeVaultRef!,
              UnsavedCopy(bytes: encrypted, baseDigest: _knownDigest),
            );
        if (e is VaultConflictException) {
          _pendingConflict = e;
          _saveError = null;
          _saveStatus = VaultSaveStatus.conflict;
        } else {
          _pendingConflict = null;
          _saveError = VaultFileStore.describeFileError(e);
          _saveStatus = VaultSaveStatus.failed;
        }
        notifyListeners();
        return;
      }
    } while (_dirty);
    await refreshAvailableVaults();
  }

  void _markSaved(VaultEncryptedMetadata meta) {
    _vaultMeta = meta;
    _lastSavedAt = DateTime.now();
    _pendingConflict = null;
    _saveError = null;
    _unsavedCopyKept = false;
    _saveStatus = _savedStatus;
    notifyListeners();
  }

  Future<(Uint8List, VaultEncryptedMetadata)> _encryptCurrent() async {
    final nowUtc = DateTime.now().toUtc();
    final revision = (_vaultMeta?.revision ?? 0) + 1;
    final meta = (_vaultMeta ??
            VaultEncryptedMetadata(
              businessName: profile.businessName,
              schemaVersion: kLedgerSchemaVersion,
              appVersion: '0.2.0',
              revision: revision,
              lastSavedDevice: VaultFileStore.currentDeviceName,
              lastSavedAt: nowUtc,
              createdAt: nowUtc,
            ))
        .copyWith(
      businessName: profile.businessName,
      schemaVersion: kLedgerSchemaVersion,
      appVersion: '0.2.0',
      revision: revision,
      lastSavedDevice: VaultFileStore.currentDeviceName,
      lastSavedAt: nowUtc,
    );
    final bytes = await SmrtVaultCodec.encryptV2(
      sqliteBytes: _sqliteSession!.exportSqliteBytes(),
      sessionKey: _sessionKey!,
      metadata: meta,
    );
    return (bytes, meta);
  }

  void _reloadSnapshots() {
    _itemsCache = null;
    _favouritesCache = null;
    _partsCache = null;
    _forecastCache = null;
    _alertsCache = null;
    final db = _ledgerDb;
    if (db == null) return;
    _profile = db.getBusinessProfile();
    DateHelpers.use(_profile!.dateFormat);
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
    _favouritesCache = null;
    _partsCache = null;
    _recents.clear();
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
    await _save();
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
    await _save();
  }

  /// Hands the device to someone else without closing the file: whoever is next has to choose their
  /// profile and enter its PIN. Does nothing when there is nobody else and no PIN to ask for.
  /// Keeps what is on the screen but not saved yet, such as a counter bill. Set by that screen.
  Future<void> Function()? beforeLeaving;

  Future<void> _keepOpenWork() async {
    if (_ledgerDb == null || beforeLeaving == null) return;
    try {
      await beforeLeaving!();
    } catch (_) {
      // Leaving matters more: the file must lock even when this cannot be kept.
    }
  }

  Future<void> leaveProfile() async {
    if (_ledgerDb == null || (profiles.length < 2 && !profiles.any((p) => p.hasPin))) return;
    await _keepOpenWork();
    if (_ledgerDb == null) return;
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
      await _save();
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
    String? msmeKind,
    bool? msmeAgreement,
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
    Map<String, String>? ownFields,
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
        msmeKind: msmeKind,
        msmeAgreement: msmeAgreement,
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
      if (ownFields != null) db.setCustomValues(savedId, ownFields);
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

  Future<void> addEntryAttachments(String voucherId, List<NewAttachment> files) => _commitMutation(
        (_) => Access(create: true, voucherId: voucherId),
        (db) => db.runInTransaction(() {
          for (final f in files) {
            db.addEntryAttachment(
              voucherId: voucherId,
              fileName: f.fileName,
              mimeType: f.mimeType,
              attachmentType: f.type,
              dataBase64: base64Encode(f.bytes),
              sizeBytes: f.bytes.length,
            );
          }
        }),
      );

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

  /// Null when there is none, or the profile in use may not see it.
  LedgerEntry? getEntryById(String id) => _readerFor(id)?.getEntryById(id);

  List<EntryAttachment> getAttachmentsForVoucher(String voucherId) =>
      _readerFor(voucherId)?.getAttachmentsForVoucher(voucherId) ?? const [];

  /// Saves or shares one attachment outside the encrypted file.
  Future<String?> exportAttachment(EntryAttachment a) {
    _reader(Access(export: true, voucherId: a.voucherId));
    return _export(
      fileName: a.fileName,
      bytes: base64Decode(a.dataBase64),
      mimeType: a.mimeType,
      subject: a.fileName,
    );
  }

  /// How an entry was paid when it was split over several accounts, or an empty list.
  List<SplitPaymentPart> getSplitPaymentParts(String voucherId) =>
      _readerFor(voucherId)?.getSplitPaymentParts(voucherId) ?? const [];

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
    DateTime? endDate,
    PaymentMode paymentMode = PaymentMode.credit,
    String? accountId,
    String narration = '',
    String category = '',
    bool isActive = true,
  }) async {
    // Otherwise a repeating entry would be a way around asking.
    if (isActive) _assertNeedNotAsk(voucherType, amount);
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
        endDate: endDate,
        paymentMode: paymentMode,
        accountId: accountId,
        narration: narration,
        category: category,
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

  /// Posts due recurring entries for the parties this profile may see.
  Future<RecurringPostResult> postDueRecurringKhataRules() => _commitMutation(
        (_) => const Access(create: true),
        (db) => db.postDueRecurringKhataRules(
          where: (r) => activePermissions.allowsParty(r.partyId),
        ),
      );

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
    ({String? costCentreId, String tags})? marks,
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
      if (marks != null) db.setEntryMarks(vid, costCentreId: marks.costCentreId, tags: marks.tags);
    });
    return vid;
  }

  bool _seesBalanceOf(String partyId) =>
      canViewBalances && activePermissions.allowsParty(partyId);

  /// Null when the profile in use may not see this party's balance.
  PartyInterest? calculatePartyInterest(
    String partyId, {
    required RateBps annualRate,
    int graceDays = 0,
    bool compoundMonthly = false,
    DateTime? asOf,
  }) =>
      _seesBalanceOf(partyId)
          ? _reader(const Access())?.calculatePartyInterest(
              partyId,
              annualRate: annualRate,
              graceDays: graceDays,
              compoundMonthly: compoundMonthly,
              asOf: asOf,
            )
          : null;

  Future<String> postPartyInterest(PartyInterest interest) => _commitMutation(
        (_) => Access(
          create: true,
          partyIds: [interest.partyId],
          voucherType: VoucherType.interest,
        ),
        (db) => db.postPartyInterest(interest),
      );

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

  /// How many parties have something to collect on each of the coming days. Numbers only.
  Map<DateTime, int> getDueCounts({int days = 7}) =>
      canViewBusinessTotals ? _reader(const Access())?.getDueCounts(days: days) ?? const {} : const {};

  /// Null when the profile in use may not see this party's balance.
  PartyPaymentScore? getPartyPaymentScore(String partyId) =>
      _seesBalanceOf(partyId)
          ? _reader(const Access())?.getPartyPaymentScore(partyId)
          : null;

  /// Parties this profile may see that already use [phone].
  List<Party> findPartiesByPhone(String phone, {String? exceptPartyId}) => [
        ...?_reader(const Access())
            ?.findPartiesByPhone(phone, exceptPartyId: exceptPartyId)
            .where((p) => activePermissions.allowsParty(p.id)),
      ];

  Future<({int imported, int skipped})> importContacts(
    List<ParsedContact> contacts, {
    PartyType defaultType = PartyType.customer,
  }) =>
      _commitMutation(
        (_) => const Access(create: true, partyIds: [_kNewParty]),
        (db) => db.importPartiesFromContacts(contacts, defaultType: defaultType),
      );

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
    ({String? costCentreId, String tags})? marks,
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
      _assertNeedNotAsk(voucherType, amount);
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
      if (marks != null) db.setEntryMarks(entryId, costCentreId: marks.costCentreId, tags: marks.tags);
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
    ({String? costCentreId, String tags})? marks,
  }) async {
    await _commitMutation(
      (_) => Access(edit: true, voucherId: id),
      (db) {
      final before = db.getEntryById(id);
      if (before != null && amount > before.amount) _assertNeedNotAsk(before.voucherType, amount);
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
      if (marks != null) db.setEntryMarks(id, costCentreId: marks.costCentreId, tags: marks.tags);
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
      switch (entityType) {
        'voucher' => _readerFor(entityId),
        'invoice' => getInvoiceById(entityId) == null ? null : _ledgerDb,
        _ => _reader(const Access(balances: true)),
      }
          ?.getEntityVersions(entityType, entityId) ??
      const [];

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

  /// What each entry did to cash and bank. Only for entries this profile may see.
  Map<String, Money> moneyByEntry({DateTime? from, String? accountId}) =>
      _reader(const Access())?.moneyByEntry(from: from, accountId: accountId) ?? const {};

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

  List<AuditLogEntry> getAuditLogs() =>
      canManageSettings ? _reader(const Access())?.getAuditLogs() ?? const [] : const [];

  // ---------------------------------------------------------------------------
  // Exports
  // ---------------------------------------------------------------------------

  /// Hands a report to the user and notes in the audit log who took what out of the file.
  Future<String?> _export({
    required String fileName,
    required Uint8List bytes,
    required String mimeType,
    required String subject,
    String? text,
  }) async {
    final message = await VaultFileStore.exportOrShareBytes(
      fileName: fileName,
      bytes: bytes,
      mimeType: mimeType,
      subject: subject,
      text: text,
    );
    if (message != null) {
      _ledgerDb?.recordAuditEvent(eventType: 'EXPORTED', summary: 'Exported $subject ($fileName)');
      await _save();
    }
    return message;
  }

  /// [message] goes with the PDF, for example a payment reminder.
  Future<String?> exportPartyStatementPdf(String partyId, {String? message}) async {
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
    return _export(
      fileName: 'Ledger_$safeName.pdf',
      bytes: bytes,
      mimeType: 'application/pdf',
      subject: '${summary.party.name} — Party Ledger Statement',
      text: message,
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
