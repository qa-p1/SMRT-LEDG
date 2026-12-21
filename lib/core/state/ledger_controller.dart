import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../constants/accounting_constants.dart';
import '../crypto/smrt_vault_codec.dart';
import '../database/ledger_database.dart';
import '../database/sample_vault_seeder.dart';
import '../database/schema.dart';
import '../models/business_profile.dart';
import '../models/invoice.dart';
import '../models/ledger_entry.dart';
import '../models/party.dart';
import '../models/payment_account.dart';
import '../models/report_models.dart';
import '../services/csv_export_service.dart';
import '../services/pdf_export_service.dart';
import '../storage/sqlite_engine.dart';
import '../storage/vault_file_store.dart';

const String _kThemePrefKey = 'smrt_theme_mode_v1';
const String _kAutoLockPrefKey = 'smrt_auto_lock_minutes_v1';

/// Reactive application controller owning:
/// - Encrypted `.smrtledg` vault lifecycle (Create, Open, Unlock, Auto-Save, Export, Change Password, Lock)
/// - Live SQLite accounting state (Profile, Parties, Entries, Accounts, Dashboard, Reports)
/// - UI preferences (Theme mode, GST toggle, Auto-lock timeout)
class LedgerController extends ChangeNotifier {
  ThemeMode _themeMode = ThemeMode.light;
  int _autoLockMinutes = 15;

  List<VaultFileRef> _availableVaults = [];
  bool _isBusy = false;
  String? _statusMessage;

  // Unlocked session state (all wiped on lockVault!)
  SmrtSqliteSession? _sqliteSession;
  LedgerDatabase? _ledgerDb;
  VaultSessionKey? _sessionKey;
  VaultFileRef? _activeVaultRef;
  DateTime? _lastSavedAt;

  // Reactive snapshots for UI
  BusinessProfile? _profile;
  List<PartySummary> _parties = [];
  List<PaymentAccount> _accounts = [];
  List<LedgerEntry> _recentEntries = [];
  DashboardStats? _dashboardStats;
  Map<String, int> _vaultCounts = const {};

  // Getters
  ThemeMode get themeMode => _themeMode;
  int get autoLockMinutes => _autoLockMinutes;
  List<VaultFileRef> get availableVaults => _availableVaults;
  bool get isBusy => _isBusy;
  String? get statusMessage => _statusMessage;
  bool get isUnlocked =>
      _sqliteSession != null && _ledgerDb != null && _sessionKey != null;
  VaultFileRef? get activeVaultRef => _activeVaultRef;
  VaultSessionKey? get sessionKey => _sessionKey;
  DateTime? get lastSavedAt => _lastSavedAt;

  BusinessProfile get profile =>
      _profile ??
      BusinessProfile(
        businessName: 'SMRT Ledger',
        financialYear: '2026-27',
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );
  bool get gstEnabled => profile.gstEnabled;
  List<PartySummary> get parties => _parties;
  List<PaymentAccount> get accounts => _accounts;
  List<LedgerEntry> get recentEntries => _recentEntries;
  DashboardStats? get dashboardStats => _dashboardStats;
  Map<String, int> get vaultCounts => _vaultCounts;

  Future<void> initialize() async {
    final prefs = await SharedPreferences.getInstance();
    final themeIndex = prefs.getInt(_kThemePrefKey);
    if (themeIndex != null && themeIndex >= 0 && themeIndex < ThemeMode.values.length) {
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
  // Vault Lifecycle (Create, Demo, Open, Unlock, Auto-Save, Export, Lock)
  // ---------------------------------------------------------------------------

  Future<void> createNewVault({
    required String businessName,
    required String password,
    String ownerName = '',
    String phone = '',
    String stateCode = '27',
    String gstin = '',
    String upiId = '',
    bool gstEnabled = true,
    double openingCash = 0,
    double openingBank = 0,
  }) async {
    _setBusy(true, 'Encrypting new .smrtledg SQLite vault...');
    try {
      lockVault(silent: true);

      final session = await SmrtSqliteEngine.openEmpty();
      final ledger = LedgerDatabase(session.db);
      ledger.initializeNewVault(
        businessName: businessName,
        ownerName: ownerName,
        phone: phone,
        stateCode: stateCode,
        gstin: gstin,
        upiId: upiId,
        gstEnabled: gstEnabled,
        openingCashBalance: openingCash,
        openingBankBalance: openingBank,
      );

      final sessionKey = await SmrtVaultCodec.deriveKey(password: password);
      final rawSqlite = session.exportSqliteBytes();
      final encrypted = await SmrtVaultCodec.encrypt(
        sqliteBytes: rawSqlite,
        sessionKey: sessionKey,
        vaultDisplayName: businessName.trim(),
        schemaVersion: kLedgerSchemaVersion,
      );

      final ref = await VaultFileStore.createVaultFile(
        baseName: businessName,
        displayName: businessName.trim(),
        encryptedBytes: encrypted,
      );

      _sqliteSession = session;
      _ledgerDb = ledger;
      _sessionKey = sessionKey;
      _activeVaultRef = ref;
      _lastSavedAt = DateTime.now();

      _reloadSnapshots();
      await refreshAvailableVaults();
    } finally {
      _setBusy(false);
    }
  }

  Future<void> createSampleDemoVault({String password = 'demo1234'}) async {
    _setBusy(true, 'Building sample Indian business vault...');
    try {
      lockVault(silent: true);

      final session = await SmrtSqliteEngine.openEmpty();
      final ledger = LedgerDatabase(session.db);
      SampleVaultSeeder.seedIndianBusinessDemo(ledger);

      final displayName = ledger.getBusinessProfile().businessName;
      final sessionKey = await SmrtVaultCodec.deriveKey(password: password);
      final rawSqlite = session.exportSqliteBytes();
      final encrypted = await SmrtVaultCodec.encrypt(
        sqliteBytes: rawSqlite,
        sessionKey: sessionKey,
        vaultDisplayName: displayName,
        schemaVersion: kLedgerSchemaVersion,
      );

      final ref = await VaultFileStore.createVaultFile(
        baseName: 'bharat_apex_demo',
        displayName: displayName,
        encryptedBytes: encrypted,
      );

      _sqliteSession = session;
      _ledgerDb = ledger;
      _sessionKey = sessionKey;
      _activeVaultRef = ref;
      _lastSavedAt = DateTime.now();

      _reloadSnapshots();
      await refreshAvailableVaults();
    } finally {
      _setBusy(false);
    }
  }

  Future<void> unlockVault(VaultFileRef ref, String password) async {
    _setBusy(true, 'Deriving key & verifying AES-256-GCM vault...');
    try {
      final bytes = await VaultFileStore.readVaultBytes(ref);
      final decrypted = await SmrtVaultCodec.decrypt(
        fileBytes: bytes,
        password: password,
      );

      lockVault(silent: true);
      final session = await SmrtSqliteEngine.openFromBytes(decrypted.sqliteBytes);
      LedgerSchema.initialize(session.db);
      final ledger = LedgerDatabase(session.db);
      ledger.recordAuditEvent(
        eventType: 'VAULT_UNLOCKED',
        summary: 'Unlocked ${ref.fileName}',
      );

      _sqliteSession = session;
      _ledgerDb = ledger;
      _sessionKey = decrypted.sessionKey;
      _activeVaultRef = ref;
      _lastSavedAt = ref.lastModified;

      _reloadSnapshots();
      await _persistEncryptedVault();
    } finally {
      _setBusy(false);
    }
  }

  Future<PickedVaultFile?> pickExternalVaultFile() {
    return VaultFileStore.pickExternalVaultFile();
  }

  Future<void> unlockPickedExternalVault({
    required PickedVaultFile picked,
    required String password,
  }) async {
    _setBusy(true, 'Decrypting ${picked.fileName}...');
    try {
      final decrypted = await SmrtVaultCodec.decrypt(
        fileBytes: picked.bytes,
        password: password,
      );
      final session = await SmrtSqliteEngine.openFromBytes(decrypted.sqliteBytes);
      LedgerSchema.initialize(session.db);
      final ledger = LedgerDatabase(session.db);
      final displayName = ledger.getBusinessProfile().businessName;

      final ref = await VaultFileStore.registerOrImportExternalVault(
        picked: picked,
        displayName: displayName,
      );

      lockVault(silent: true);
      _sqliteSession = session;
      _ledgerDb = ledger;
      _sessionKey = decrypted.sessionKey;
      _activeVaultRef = ref;
      _lastSavedAt = DateTime.now();

      ledger.recordAuditEvent(
        eventType: 'VAULT_IMPORTED',
        summary: 'Opened portable vault ${picked.fileName}',
      );
      _reloadSnapshots();
      await _persistEncryptedVault();
      await refreshAvailableVaults();
    } finally {
      _setBusy(false);
    }
  }

  Future<void> deleteLocalVault(VaultFileRef ref) async {
    if (_activeVaultRef?.id == ref.id) {
      lockVault();
    }
    await VaultFileStore.deleteLocalVault(ref);
    await refreshAvailableVaults();
  }

  Future<void> changeVaultPassword({
    required String currentPassword,
    required String newPassword,
  }) async {
    if (!isUnlocked || _activeVaultRef == null) return;
    _setBusy(true, 'Re-encrypting vault with new master password...');
    try {
      // Verify current password against stored ciphertext
      final currentBytes = await VaultFileStore.readVaultBytes(_activeVaultRef!);
      final verified = await SmrtVaultCodec.decrypt(
        fileBytes: currentBytes,
        password: currentPassword,
      );
      verified.sessionKey.wipe();

      final newKey = await SmrtVaultCodec.deriveKey(password: newPassword);
      _sessionKey?.wipe();
      _sessionKey = newKey;
      _ledgerDb!.recordAuditEvent(
        eventType: 'PASSWORD_CHANGED',
        summary: 'Master vault password rotated with fresh 256-bit salt',
      );
      await _persistEncryptedVault();
      _reloadSnapshots();
    } finally {
      _setBusy(false);
    }
  }

  Future<String> exportEncryptedVaultCopy({bool preferSaveDialog = false}) async {
    if (!isUnlocked || _activeVaultRef == null) {
      throw StateError('No active unlocked vault.');
    }
    await _persistEncryptedVault();
    final bytes = await VaultFileStore.readVaultBytes(_activeVaultRef!);
    return VaultFileStore.exportOrShareBytes(
      fileName: _activeVaultRef!.fileName,
      bytes: bytes,
      mimeType: 'application/octet-stream',
      subject: '${profile.businessName} — Encrypted SMRT Ledger Vault',
      preferSaveDialog: preferSaveDialog,
    );
  }

  void lockVault({bool silent = false}) {
    _sqliteSession?.disposeAndWipe();
    _sqliteSession = null;
    _ledgerDb = null;
    _sessionKey?.wipe();
    _sessionKey = null;
    _activeVaultRef = null;
    _profile = null;
    _parties = [];
    _accounts = [];
    _recentEntries = [];
    _dashboardStats = null;
    _vaultCounts = const {};
    if (!silent) {
      notifyListeners();
    }
  }

  Future<void> _persistEncryptedVault() async {
    if (!isUnlocked || _activeVaultRef == null) return;
    final rawSqlite = _sqliteSession!.exportSqliteBytes();
    final encrypted = await SmrtVaultCodec.encrypt(
      sqliteBytes: rawSqlite,
      sessionKey: _sessionKey!,
      vaultDisplayName: profile.businessName,
      schemaVersion: kLedgerSchemaVersion,
    );
    _activeVaultRef = await VaultFileStore.writeVaultBytes(
      _activeVaultRef!,
      encrypted,
      updatedDisplayName: profile.businessName,
    );
    _lastSavedAt = DateTime.now();
    await refreshAvailableVaults();
  }

  void _reloadSnapshots() {
    final db = _ledgerDb;
    if (db == null) return;
    _profile = db.getBusinessProfile();
    _parties = db.getPartySummaries();
    _accounts = db.getPaymentAccounts();
    _recentEntries = db.getEntries(limit: 40);
    _dashboardStats = db.getDashboardStats();
    _vaultCounts = db.getVaultCounts();
    notifyListeners();
  }

  Future<void> _commitMutation(void Function(LedgerDatabase db) action) async {
    final db = _ledgerDb;
    if (db == null) throw StateError('Vault is locked.');
    action(db);
    _reloadSnapshots();
    await _persistEncryptedVault();
  }

  // ---------------------------------------------------------------------------
  // Business Profile & GST Toggle
  // ---------------------------------------------------------------------------

  Future<void> toggleGstMode(bool enabled) async {
    await _commitMutation((db) => db.setGstEnabled(enabled));
  }

  Future<void> updateBusinessProfile(BusinessProfile updated) async {
    await _commitMutation((db) => db.updateBusinessProfile(updated));
  }

  // ---------------------------------------------------------------------------
  // Payment Accounts
  // ---------------------------------------------------------------------------

  Future<String> savePaymentAccount({
    String? id,
    required String name,
    required AccountType accountType,
    String accountNumber = '',
    String ifscCode = '',
    String upiId = '',
    double openingBalance = 0,
    bool isDefault = false,
  }) async {
    late String acctId;
    await _commitMutation((db) {
      acctId = db.savePaymentAccount(
        id: id,
        name: name,
        accountType: accountType,
        accountNumber: accountNumber,
        ifscCode: ifscCode,
        upiId: upiId,
        openingBalance: openingBalance,
        isDefault: isDefault,
      );
    });
    return acctId;
  }

  // ---------------------------------------------------------------------------
  // Parties CRUD
  // ---------------------------------------------------------------------------

  PartySummary? getPartySummary(String partyId) {
    for (final p in _parties) {
      if (p.party.id == partyId) return p;
    }
    return _ledgerDb?.getPartySummary(partyId);
  }

  Future<String> saveParty({
    String? id,
    required String name,
    PartyType partyType = PartyType.customer,
    String phone = '',
    String email = '',
    String address = '',
    String city = '',
    String stateCode = '27',
    String gstin = '',
    String pan = '',
    double openingBalance = 0,
    double creditLimit = 0,
    int creditDays = 30,
    String category = 'General',
    String notes = '',
  }) async {
    late String savedId;
    await _commitMutation((db) {
      savedId = db.saveParty(
        id: id,
        name: name,
        partyType: partyType,
        phone: phone,
        email: email,
        address: address,
        city: city,
        stateCode: stateCode,
        gstin: gstin,
        pan: pan,
        openingBalance: openingBalance,
        creditLimit: creditLimit,
        creditDays: creditDays,
        category: category,
        notes: notes,
      );
    });
    return savedId;
  }

  Future<void> deleteParty(String partyId) async {
    await _commitMutation((db) => db.deleteParty(partyId));
  }

  // ---------------------------------------------------------------------------
  // Entries & Invoices CRUD
  // ---------------------------------------------------------------------------

  Future<String> addLedgerEntry({
    required VoucherType voucherType,
    required double amount,
    DateTime? entryDate,
    DateTime? dueDate,
    String? partyId,
    String? accountId,
    String? toAccountId,
    bool? isDebitOverride,
    double gstRate = 0,
    bool gstApplied = false,
    bool isInterstate = false,
    bool isTaxInclusive = false,
    PaymentMode paymentMode = PaymentMode.cash,
    String referenceNo = '',
    String category = 'General',
    String narration = '',
  }) async {
    late String entryId;
    await _commitMutation((db) {
      entryId = db.addLedgerEntry(
        voucherType: voucherType,
        amount: amount,
        entryDate: entryDate,
        dueDate: dueDate,
        partyId: partyId,
        accountId: accountId,
        toAccountId: toAccountId,
        isDebitOverride: isDebitOverride,
        gstRate: gstRate,
        gstApplied: gstApplied,
        isInterstate: isInterstate,
        isTaxInclusive: isTaxInclusive,
        paymentMode: paymentMode,
        referenceNo: referenceNo,
        category: category,
        narration: narration,
      );
    });
    return entryId;
  }

  Future<void> updateLedgerEntry({
    required String id,
    required double amount,
    required DateTime entryDate,
    DateTime? dueDate,
    String? accountId,
    required PaymentMode paymentMode,
    required String referenceNo,
    required String category,
    required String narration,
  }) async {
    await _commitMutation((db) {
      db.updateLedgerEntry(
        id: id,
        amount: amount,
        entryDate: entryDate,
        dueDate: dueDate,
        accountId: accountId,
        paymentMode: paymentMode,
        referenceNo: referenceNo,
        category: category,
        narration: narration,
      );
    });
  }

  Future<void> deleteLedgerEntry(String id) async {
    await _commitMutation((db) => db.deleteLedgerEntry(id));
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
    required List<InvoiceLineItem> items,
    double extraDiscount = 0,
    bool autoRoundOff = true,
    double paidAmount = 0,
    PaymentMode paymentMode = PaymentMode.credit,
    String? accountId,
    String notes = '',
  }) async {
    late String invoiceId;
    await _commitMutation((db) {
      invoiceId = db.createInvoice(
        invoiceType: invoiceType,
        partyId: partyId,
        invoiceDate: invoiceDate,
        dueDate: dueDate,
        placeOfSupplyCode: placeOfSupplyCode,
        gstApplied: gstApplied,
        isInterstate: isInterstate,
        isTaxInclusive: isTaxInclusive,
        items: items,
        extraDiscount: extraDiscount,
        autoRoundOff: autoRoundOff,
        paidAmount: paidAmount,
        paymentMode: paymentMode,
        accountId: accountId,
        notes: notes,
      );
    });
    return invoiceId;
  }

  // ---------------------------------------------------------------------------
  // Read Queries & Reports
  // ---------------------------------------------------------------------------

  List<RunningLedgerRow> getPartyLedgerRows(String partyId) =>
      _ledgerDb?.getPartyLedgerRows(partyId) ?? const [];

  Invoice? getInvoiceById(String invoiceId) =>
      _ledgerDb?.getInvoiceById(invoiceId);

  List<LedgerEntry> queryEntries({
    DateTime? startDate,
    DateTime? endDate,
    VoucherType? voucherType,
    String? accountId,
    String? partyId,
    String? searchQuery,
  }) =>
      _ledgerDb?.getEntries(
        startDate: startDate,
        endDate: endDate,
        voucherType: voucherType,
        accountId: accountId,
        partyId: partyId,
        searchQuery: searchQuery,
      ) ??
      const [];

  List<AgingRow> getAgingReport({required bool receivables}) =>
      _ledgerDb?.getAgingReport(receivables: receivables) ?? const [];

  ProfitAndLossReport getProfitAndLoss({DateTime? startDate, DateTime? endDate}) =>
      _ledgerDb?.getProfitAndLoss(startDate: startDate, endDate: endDate) ??
      const ProfitAndLossReport(
        totalSales: 0,
        otherIncome: 0,
        totalPurchases: 0,
        operatingExpenses: 0,
        expenseByCategory: {},
        incomeByCategory: {},
      );

  TrialBalanceReport getTrialBalance() =>
      _ledgerDb?.getTrialBalance() ??
      const TrialBalanceReport(rows: [], totalDebit: 0, totalCredit: 0);

  GstSummaryReport getGstSummary({DateTime? startDate, DateTime? endDate}) =>
      _ledgerDb?.getGstSummary(startDate: startDate, endDate: endDate) ??
      const GstSummaryReport(
        outwardTaxable: 0,
        outwardCgst: 0,
        outwardSgst: 0,
        outwardIgst: 0,
        outwardCess: 0,
        b2bTaxable: 0,
        b2cTaxable: 0,
        outwardInvoiceCount: 0,
        inwardTaxable: 0,
        inwardCgst: 0,
        inwardSgst: 0,
        inwardIgst: 0,
        inwardCess: 0,
        inwardInvoiceCount: 0,
        outwardRateBuckets: [],
        inwardRateBuckets: [],
        hsnRows: [],
      );

  List<AuditLogEntry> getAuditLogs() => _ledgerDb?.getAuditLogs() ?? const [];

  // ---------------------------------------------------------------------------
  // Exports (PDF & CSV)
  // ---------------------------------------------------------------------------

  Future<String> exportPartyStatementPdf(String partyId) async {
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
      fileName: 'Ledger_${safeName}.pdf',
      bytes: bytes,
      mimeType: 'application/pdf',
      subject: '${summary.party.name} — Party Ledger Statement',
    );
  }

  Future<String> exportInvoicePdf(String invoiceId) async {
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
      fileName: '${safeNo}.pdf',
      bytes: bytes,
      mimeType: 'application/pdf',
      subject: '${invoice.invoiceNo} — ${profile.businessName}',
    );
  }

  Future<String> exportOutstandingPdf() async {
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
    final bytes = CsvExportService.exportPartiesCsv(_parties);
    return VaultFileStore.exportOrShareBytes(
      fileName: 'SMRT_Parties.csv',
      bytes: bytes,
      mimeType: 'text/csv',
      subject: '${profile.businessName} — Parties Export',
    );
  }

  Future<String> exportDaybookCsv({DateTime? start, DateTime? end}) async {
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
    lockVault(silent: true);
    super.dispose();
  }
}

/// Zero-dependency InheritedNotifier scope exposing [LedgerController] cleanly down the widget tree.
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
