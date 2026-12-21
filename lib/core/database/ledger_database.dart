import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart' as dart_crypto;
import 'package:intl/intl.dart';
import 'package:sqlite3/common.dart';
import 'package:uuid/uuid.dart';

import '../constants/accounting_constants.dart';
import '../constants/indian_states.dart';
import '../models/account.dart';
import '../models/business_profile.dart';
import '../models/invoice.dart';
import '../models/ledger_entry.dart';
import '../models/money.dart';
import '../models/party.dart';
import '../models/payment_account.dart';
import '../models/report_models.dart';
import '../models/vault_entities.dart';
import '../utils/date_helpers.dart';
import 'schema.dart';

/// Thrown when an operation violates financial immutability (e.g. hard-deleting a party with history).
class FinancialIntegrityException implements Exception {
  final String message;
  const FinancialIntegrityException(this.message);
  @override
  String toString() => message;
}

/// Thrown when attempting to create/edit/delete inside a locked accounting period (§3.6).
class PeriodLockedException implements Exception {
  final String message;
  final DateTime lockedUntil;
  const PeriodLockedException(this.message, this.lockedUntil);
  @override
  String toString() => message;
}

/// Core double-entry SQLite repository operating strictly in integer paise (§3.1, §3.2, §3.6, §3.7).
class LedgerDatabase {
  final CommonDatabase db;
  static const Uuid _uuid = Uuid();
  static final Random _rng = Random.secure();

  String? _activeProfileId;
  String _activeProfileName = 'Owner';

  LedgerDatabase(this.db) {
    _hydrateDefaultProfile();
  }

  String? get activeProfileId => _activeProfileId;
  String get activeProfileName => _activeProfileName;

  void setActiveProfile(VaultProfile profile) {
    _activeProfileId = profile.id;
    _activeProfileName = profile.name;
  }

  void _hydrateDefaultProfile() {
    try {
      final rows = db.select(
        "SELECT id, name FROM profiles WHERE is_active = 1 ORDER BY CASE WHEN role = 'owner' THEN 0 ELSE 1 END, created_at ASC LIMIT 1;",
      );
      if (rows.isNotEmpty) {
        _activeProfileId = rows.first['id'] as String;
        _activeProfileName = rows.first['name'] as String;
      }
    } catch (_) {
      // Schema not initialized yet (brand-new vault)
    }
  }

  /// Initializes a fresh Schema v2 vault with zero hardcoded state/FY defaults (§3.5).
  void initializeNewVault({
    required String businessName,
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
    Money openingCashBalance = Money.zero,
    Money openingBankBalance = Money.zero,
    String? ownerPin,
  }) {
    LedgerSchema.initializeV2(db);
    final now = DateTime.now();
    final nowIso = now.toIso8601String();
    final fy = DateHelpers.currentFinancialYear(now: now, startMonth: fyStartMonth);

    LedgerSchema.seedDefaultChartOfAccounts(db, nowIso: nowIso);

    db.execute(
      '''
      INSERT INTO business_profile (
        id, business_name, owner_name, phone, email, address, city, state_code,
        gstin, pan, udyam_no, upi_id, bank_name, bank_account_no, bank_ifsc,
        business_type, accounting_mode, gst_enabled, gst_effective_date,
        fy_start_month, financial_year, created_at, updated_at
      ) VALUES (1, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 'simple', ?, ?, ?, ?, ?, ?);
      ''',
      [
        businessName.trim(),
        ownerName.trim(),
        phone.trim(),
        email.trim(),
        address.trim(),
        city.trim(),
        stateCode.trim(),
        gstin.trim().toUpperCase(),
        pan.trim().toUpperCase(),
        udyamNo.trim().toUpperCase(),
        upiId.trim(),
        bankName.trim(),
        bankAccountNo.trim(),
        bankIfsc.trim().toUpperCase(),
        businessType.value,
        gstEnabled ? 1 : 0,
        gstEnabled ? nowIso : null,
        fyStartMonth.clamp(1, 12),
        fy,
        nowIso,
        nowIso,
      ],
    );

    // Seed Owner profile (always created with the file per §4 Phase 2)
    final ownerId = _uuid.v4();
    final resolvedOwner = ownerName.trim().isNotEmpty ? ownerName.trim() : 'Owner';
    final pinData = (ownerPin != null && ownerPin.isNotEmpty)
        ? _hashPin(ownerPin)
        : ('', '');
    db.execute(
      '''
      INSERT INTO profiles (id, name, role, pin_hash, pin_salt, permissions_json, is_active, created_at)
      VALUES (?, ?, 'owner', ?, ?, ?, 1, ?);
      ''',
      [
        ownerId,
        resolvedOwner,
        pinData.$1,
        pinData.$2,
        jsonEncode(ProfilePermissions.defaultsForRole(ProfileRole.owner).toJson()),
        nowIso,
      ],
    );
    _activeProfileId = ownerId;
    _activeProfileName = resolvedOwner;

    // Seed active Financial Year record
    final fyBounds = DateHelpers.financialYearBounds(fy, startMonth: fyStartMonth);
    db.execute(
      '''
      INSERT INTO financial_years (id, label, start_date, end_date, is_closed)
      VALUES (?, ?, ?, ?, 0);
      ''',
      [_uuid.v4(), fy, fyBounds.$1.toIso8601String(), fyBounds.$2.toIso8601String()],
    );

    db.execute(
      "INSERT OR REPLACE INTO vault_meta(key, value) VALUES ('next_entry_seq', '1');",
    );

    // Seed default Cash & Primary Bank accounts inside Chart of Accounts (with balanced opening journals!)
    savePaymentAccount(
      name: 'Cash Drawer',
      accountType: AccountType.cash,
      openingBalance: openingCashBalance,
      isDefault: true,
      fixedCode: SystemAccountCodes.cashDefault,
    );
    savePaymentAccount(
      name: bankName.trim().isNotEmpty ? bankName.trim() : 'Primary Bank / UPI',
      accountType: AccountType.bank,
      accountNumber: bankAccountNo.trim(),
      ifscCode: bankIfsc.trim().toUpperCase(),
      upiId: upiId.trim(),
      openingBalance: openingBankBalance,
      isDefault: false,
      fixedCode: SystemAccountCodes.bankDefault,
    );

    recordAuditEvent(
      eventType: 'VAULT_CREATED',
      summary: 'Created encrypted v2 ledger vault for ${businessName.trim()} (FY $fy)',
    );
  }

  T _runInTransaction<T>(T Function() action) {
    db.execute('BEGIN IMMEDIATE;');
    try {
      final result = action();
      db.execute('COMMIT;');
      return result;
    } catch (e) {
      try {
        db.execute('ROLLBACK;');
      } catch (_) {}
      rethrow;
    }
  }

  /// Public wrappers enabling modular Phase 2–7 database extension files to share
  /// the exact same atomic transactions, period locks, voucher sequences & balanced posting.
  T runInTransaction<T>(T Function() action) => _runInTransaction(action);
  String newUuid() => _uuid.v4();
  int nextEntrySeq() => _nextEntrySeq();
  String systemAccountId(String code) => _systemAccountId(code);
  String nextVoucherNumber(VoucherType type, DateTime date) =>
      _nextVoucherNumber(type, date);
  void assertDateNotLocked(DateTime date) => _assertDateNotLocked(date);
  String partyControlAccountId(String partyId) => _partyControlAccountId(partyId);
  void postBalancedJournalLines(
    String voucherId,
    List<({String accountId, String? partyId, int debitPaise, int creditPaise, String narration})> lines,
  ) =>
      _postBalancedJournalLines(voucherId, lines);

  int _nextEntrySeq() {
    final rows = db.select("SELECT value FROM vault_meta WHERE key = 'next_entry_seq';");
    final current = rows.isNotEmpty
        ? (int.tryParse(rows.first['value'] as String) ?? 1)
        : 1;
    db.execute(
      "INSERT OR REPLACE INTO vault_meta(key, value) VALUES ('next_entry_seq', ?);",
      ['${current + 1}'],
    );
    return current;
  }

  String _systemAccountId(String code) {
    final rows = db.select('SELECT id FROM accounts WHERE code = ?;', [code]);
    if (rows.isEmpty) {
      LedgerSchema.seedDefaultChartOfAccounts(db);
      return db.select('SELECT id FROM accounts WHERE code = ?;', [code]).first['id']
          as String;
    }
    return rows.first['id'] as String;
  }

  /// Enforces ΣDebit == ΣCredit to the exact paisa before committing any journal posting (§3.7).
  void _postBalancedJournalLines(
    String voucherId,
    List<({String accountId, String? partyId, int debitPaise, int creditPaise, String narration})> lines,
  ) {
    final nonZero = lines.where((l) => l.debitPaise > 0 || l.creditPaise > 0).toList();
    if (nonZero.isEmpty) {
      throw StateError('Cannot post voucher $voucherId with zero journal lines.');
    }
    var sumDr = 0;
    var sumCr = 0;
    for (final l in nonZero) {
      if (l.debitPaise < 0 || l.creditPaise < 0) {
        throw StateError('Journal line amounts cannot be negative.');
      }
      if (l.debitPaise > 0 && l.creditPaise > 0) {
        throw StateError('A single journal line cannot carry both debit and credit.');
      }
      sumDr += l.debitPaise;
      sumCr += l.creditPaise;
    }
    if (sumDr != sumCr || sumDr <= 0) {
      throw StateError(
        'Double-entry invariant violated for voucher $voucherId: ΣDr=$sumDr != ΣCr=$sumCr paise.',
      );
    }

    for (final l in nonZero) {
      db.execute(
        '''
        INSERT INTO journal_lines (id, voucher_id, account_id, party_id, debit_paise, credit_paise, narration)
        VALUES (?, ?, ?, ?, ?, ?, ?);
        ''',
        [_uuid.v4(), voucherId, l.accountId, l.partyId, l.debitPaise, l.creditPaise, l.narration],
      );
    }
  }

  void _assertDateNotLocked(DateTime date) {
    final profile = getBusinessProfile();
    if (profile.isDateLocked(date)) {
      final lock = profile.periodLockedUntil!;
      throw PeriodLockedException(
        'Period is locked up to ${DateHelpers.shortDate.format(lock)}. Post a Credit/Debit Note or reversal dated today instead.',
        lock,
      );
    }
  }

  // ---------------------------------------------------------------------------
  // Gap-Free <=16-Char Financial-Year Voucher Numbering (§3.5)
  // ---------------------------------------------------------------------------

  String _nextVoucherNumber(VoucherType type, DateTime entryDate) {
    final profile = getBusinessProfile();
    final fy = DateHelpers.financialYearForDate(
      entryDate,
      startMonth: profile.fyStartMonth,
    );
    _ensureFinancialYearExists(fy, profile.fyStartMonth);

    final seriesKeyFy = profile.resetSeriesPerFy ? fy : 'ALL';
    final prefix = _prefixForVoucherType(profile, type);
    final fyTag = DateHelpers.shortFyTag(fy);

    final rows = db.select(
      'SELECT id, next_seq FROM voucher_series WHERE voucher_type = ? AND fy_label = ?;',
      [type.value, seriesKeyFy],
    );
    int seq;
    if (rows.isEmpty) {
      seq = 1;
      db.execute(
        '''
        INSERT INTO voucher_series (id, voucher_type, fy_label, prefix, next_seq)
        VALUES (?, ?, ?, ?, 2);
        ''',
        [_uuid.v4(), type.value, seriesKeyFy, prefix],
      );
    } else {
      seq = ((rows.first['next_seq'] as num)).toInt();
      db.execute(
        'UPDATE voucher_series SET next_seq = ? WHERE id = ?;',
        [seq + 1, rows.first['id']],
      );
    }

    // Build <= 16-char GST compliant number: e.g. INV/26-27/0001 (14 chars)
    final seqStr = seq.toString().padLeft(4, '0');
    final safePrefix = prefix.length > 4 ? prefix.substring(0, 4) : prefix;
    var candidate = '$safePrefix/$fyTag/$seqStr';
    if (candidate.length > kMaxGstVoucherNoLength) {
      final compactFy = fyTag.replaceAll('-', '');
      candidate = '$safePrefix/$compactFy/$seqStr';
      if (candidate.length > kMaxGstVoucherNoLength) {
        candidate = candidate.substring(0, kMaxGstVoucherNoLength);
      }
    }
    return candidate;
  }

  String _prefixForVoucherType(BusinessProfile p, VoucherType type) {
    switch (type) {
      case VoucherType.saleInvoice:
        return p.invoicePrefix;
      case VoucherType.purchaseBill:
        return p.purchasePrefix;
      case VoucherType.youGave:
        return p.paymentPrefix;
      case VoucherType.youGot:
        return p.receiptPrefix;
      default:
        return type.prefix;
    }
  }

  void _ensureFinancialYearExists(String fyLabel, int startMonth) {
    final existing = db.select(
      'SELECT id FROM financial_years WHERE label = ?;',
      [fyLabel],
    );
    if (existing.isEmpty) {
      final bounds = DateHelpers.financialYearBounds(fyLabel, startMonth: startMonth);
      db.execute(
        '''
        INSERT OR IGNORE INTO financial_years (id, label, start_date, end_date, is_closed)
        VALUES (?, ?, ?, ?, 0);
        ''',
        [_uuid.v4(), fyLabel, bounds.$1.toIso8601String(), bounds.$2.toIso8601String()],
      );
    }
  }

  // ---------------------------------------------------------------------------
  // Business Profile, Financial Years & Period Lock (§3.5, §3.6)
  // ---------------------------------------------------------------------------

  BusinessProfile getBusinessProfile() {
    final rows = db.select('SELECT * FROM business_profile WHERE id = 1;');
    if (rows.isEmpty) {
      final now = DateTime.now();
      return BusinessProfile(
        businessName: 'SMRT Ledger',
        stateCode: '',
        financialYear: DateHelpers.currentFinancialYear(now: now),
        createdAt: now,
        updatedAt: now,
      );
    }
    return BusinessProfile.fromRow(rows.first);
  }

  void updateBusinessProfile(BusinessProfile profile) {
    final old = getBusinessProfile();
    final now = DateTime.now().toIso8601String();
    // Guard: warn/block changing FY start month if entries already exist
    if (old.fyStartMonth != profile.fyStartMonth) {
      final count = ((db.select(
        "SELECT COUNT(*) AS c FROM vouchers WHERE deleted_at IS NULL AND voucher_type != 'opening';",
      ).first['c'] as num)).toInt();
      if (count > 0) {
        throw const FinancialIntegrityException(
          'Cannot change Financial Year start month after transactions exist. Create a new financial year or migrate books first.',
        );
      }
    }

    db.execute(
      '''
      UPDATE business_profile SET
        business_name = ?, owner_name = ?, phone = ?, email = ?, address = ?,
        city = ?, state_code = ?, gstin = ?, pan = ?, udyam_no = ?, upi_id = ?,
        bank_name = ?, bank_account_no = ?, bank_ifsc = ?,
        logo_base64 = ?, signature_base64 = ?, business_type = ?, accounting_mode = ?,
        gst_enabled = ?, gst_effective_date = ?, composition_scheme = ?,
        currency_symbol = ?, indian_numbering = ?, date_format = ?,
        fy_start_month = ?, financial_year = ?,
        invoice_prefix = ?, purchase_prefix = ?, payment_prefix = ?, receipt_prefix = ?,
        reset_series_per_fy = ?, allow_negative_stock = ?, inventory_enabled = ?,
        payroll_enabled = ?, multi_currency_enabled = ?, terms_and_notes = ?,
        updated_at = ?
      WHERE id = 1;
      ''',
      [
        profile.businessName.trim(),
        profile.ownerName.trim(),
        profile.phone.trim(),
        profile.email.trim(),
        profile.address.trim(),
        profile.city.trim(),
        profile.stateCode.trim(),
        profile.gstin.trim().toUpperCase(),
        profile.pan.trim().toUpperCase(),
        profile.udyamNo.trim().toUpperCase(),
        profile.upiId.trim(),
        profile.bankName.trim(),
        profile.bankAccountNo.trim(),
        profile.bankIfsc.trim().toUpperCase(),
        profile.logoBase64,
        profile.signatureBase64,
        profile.businessType.value,
        profile.accountingMode.value,
        profile.gstEnabled ? 1 : 0,
        profile.gstEffectiveDate?.toIso8601String(),
        profile.compositionScheme ? 1 : 0,
        profile.currencySymbol,
        profile.indianNumbering ? 1 : 0,
        profile.dateFormat,
        profile.fyStartMonth,
        profile.financialYear,
        profile.invoicePrefix.trim().isEmpty ? 'INV' : profile.invoicePrefix.trim(),
        profile.purchasePrefix.trim().isEmpty ? 'PUR' : profile.purchasePrefix.trim(),
        profile.paymentPrefix.trim().isEmpty ? 'PMT' : profile.paymentPrefix.trim(),
        profile.receiptPrefix.trim().isEmpty ? 'RCP' : profile.receiptPrefix.trim(),
        profile.resetSeriesPerFy ? 1 : 0,
        profile.allowNegativeStock ? 1 : 0,
        profile.inventoryEnabled ? 1 : 0,
        profile.payrollEnabled ? 1 : 0,
        profile.multiCurrencyEnabled ? 1 : 0,
        profile.termsAndNotes,
        now,
      ],
    );
    recordAuditEvent(
      eventType: 'PROFILE_UPDATED',
      summary: 'Updated business profile (GST ${profile.gstEnabled ? "ON" : "OFF"}, Mode: ${profile.accountingMode.label})',
      oldValues: {'businessName': old.businessName, 'gstEnabled': old.gstEnabled},
      newValues: {'businessName': profile.businessName, 'gstEnabled': profile.gstEnabled},
    );
  }

  void setGstEnabled(bool enabled, {DateTime? effectiveDate}) {
    final old = getBusinessProfile();
    final now = DateTime.now().toIso8601String();
    final effDate = enabled
        ? (effectiveDate ?? old.gstEffectiveDate ?? DateTime.now()).toIso8601String()
        : old.gstEffectiveDate?.toIso8601String();
    db.execute(
      'UPDATE business_profile SET gst_enabled = ?, gst_effective_date = ?, updated_at = ? WHERE id = 1;',
      [enabled ? 1 : 0, effDate, now],
    );
    recordAuditEvent(
      eventType: 'GST_TOGGLED',
      summary: 'Switched GST mode ${enabled ? "ON" : "OFF"}',
      oldValues: {'gstEnabled': old.gstEnabled},
      newValues: {'gstEnabled': enabled},
    );
  }

  void setAccountingMode(AccountingMode mode) {
    final now = DateTime.now().toIso8601String();
    db.execute(
      'UPDATE business_profile SET accounting_mode = ?, updated_at = ? WHERE id = 1;',
      [mode.value, now],
    );
    recordAuditEvent(
      eventType: 'MODE_CHANGED',
      summary: 'Switched UI mode to ${mode.label}',
    );
  }

  void lockPeriodUntil(DateTime lockDate, {String reason = 'GST/Period filing lock'}) {
    final now = DateTime.now().toIso8601String();
    final lockIso = DateTime(lockDate.year, lockDate.month, lockDate.day).toIso8601String();
    db.execute(
      'UPDATE business_profile SET period_locked_until = ?, updated_at = ? WHERE id = 1;',
      [lockIso, now],
    );
    recordAuditEvent(
      eventType: 'PERIOD_LOCKED',
      summary: 'Locked accounting period up to ${DateHelpers.shortDate.format(lockDate)} ($reason)',
      newValues: {'periodLockedUntil': lockIso, 'reason': reason},
    );
  }

  void unlockPeriod({required String reason, required VaultProfile actor}) {
    if (!actor.isOwner && !actor.permissions.canUnlockPeriods) {
      throw const FinancialIntegrityException(
        'Only the Owner profile can unlock a locked accounting period.',
      );
    }
    if (reason.trim().isEmpty) {
      throw ArgumentError('A reason is required to unlock a locked period.');
    }
    final old = getBusinessProfile().periodLockedUntil?.toIso8601String();
    final now = DateTime.now().toIso8601String();
    db.execute(
      'UPDATE business_profile SET period_locked_until = NULL, updated_at = ? WHERE id = 1;',
      [now],
    );
    recordAuditEvent(
      eventType: 'PERIOD_UNLOCKED',
      summary: 'Unlocked accounting period by ${actor.name}: ${reason.trim()}',
      oldValues: {'periodLockedUntil': old},
      newValues: {'periodLockedUntil': null, 'reason': reason.trim()},
    );
  }

  List<FinancialYearRecord> getFinancialYears() {
    final rows = db.select('SELECT * FROM financial_years ORDER BY start_date DESC;');
    return rows.map(FinancialYearRecord.fromRow).toList();
  }

  /// Closes [fyLabel], locks entries up to its end date, and initializes the next FY (§3.6).
  void closeFinancialYear(String fyLabel, {required VaultProfile actor}) {
    if (!actor.isOwner) {
      throw const FinancialIntegrityException('Only the Owner can close a financial year.');
    }
    _runInTransaction(() {
      final profile = getBusinessProfile();
      final bounds = DateHelpers.financialYearBounds(fyLabel, startMonth: profile.fyStartMonth);
      final nowIso = DateTime.now().toIso8601String();
      _ensureFinancialYearExists(fyLabel, profile.fyStartMonth);
      db.execute(
        '''
        UPDATE financial_years SET is_closed = 1, closed_at = ?, closed_by_profile_id = ?
        WHERE label = ?;
        ''',
        [nowIso, actor.id, fyLabel],
      );
      final nextDay = bounds.$2.add(const Duration(days: 1));
      final nextFy = DateHelpers.financialYearForDate(nextDay, startMonth: profile.fyStartMonth);
      _ensureFinancialYearExists(nextFy, profile.fyStartMonth);
      db.execute(
        '''
        UPDATE business_profile SET financial_year = ?, period_locked_until = ?, updated_at = ?
        WHERE id = 1;
        ''',
        [nextFy, bounds.$2.toIso8601String(), nowIso],
      );
      recordAuditEvent(
        eventType: 'FY_CLOSED',
        summary: 'Closed FY $fyLabel (carried balances forward into FY $nextFy)',
      );
    });
  }

  // ---------------------------------------------------------------------------
  // Profiles & PIN Authentication (Shared Device Local Profiles)
  // ---------------------------------------------------------------------------

  static (String hash, String salt) _hashPin(String pin) {
    final saltBytes = List<int>.generate(16, (_) => _rng.nextInt(256));
    final saltHex = saltBytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    final digest = dart_crypto.sha256.convert(utf8.encode('$saltHex:$pin')).toString();
    return (digest, saltHex);
  }

  List<VaultProfile> getProfiles() {
    final rows = db.select(
      "SELECT * FROM profiles WHERE is_active = 1 ORDER BY CASE WHEN role = 'owner' THEN 0 ELSE 1 END, created_at ASC;",
    );
    return rows.map(VaultProfile.fromRow).toList();
  }

  String saveProfile({
    String? id,
    required String name,
    required ProfileRole role,
    String? pin,
    ProfilePermissions? permissions,
  }) {
    final now = DateTime.now().toIso8601String();
    final perms = permissions ?? ProfilePermissions.defaultsForRole(role);
    return _runInTransaction(() {
      if (id == null) {
        final newId = _uuid.v4();
        final pinData = (pin != null && pin.isNotEmpty) ? _hashPin(pin) : ('', '');
        db.execute(
          '''
          INSERT INTO profiles (id, name, role, pin_hash, pin_salt, permissions_json, is_active, created_at)
          VALUES (?, ?, ?, ?, ?, ?, 1, ?);
          ''',
          [newId, name.trim(), role.value, pinData.$1, pinData.$2, jsonEncode(perms.toJson()), now],
        );
        recordAuditEvent(
          eventType: 'PROFILE_CREATED',
          summary: 'Added local profile ${name.trim()} (${role.label})',
          entityType: 'profile',
          entityId: newId,
        );
        return newId;
      } else {
        if (pin != null && pin.isNotEmpty) {
          final pinData = _hashPin(pin);
          db.execute(
            '''
            UPDATE profiles SET name = ?, role = ?, pin_hash = ?, pin_salt = ?, permissions_json = ?
            WHERE id = ?;
            ''',
            [name.trim(), role.value, pinData.$1, pinData.$2, jsonEncode(perms.toJson()), id],
          );
        } else {
          db.execute(
            'UPDATE profiles SET name = ?, role = ?, permissions_json = ? WHERE id = ?;',
            [name.trim(), role.value, jsonEncode(perms.toJson()), id],
          );
        }
        return id;
      }
    });
  }

  bool verifyProfilePin(String profileId, String pin) {
    final rows = db.select(
      'SELECT pin_hash, pin_salt FROM profiles WHERE id = ?;',
      [profileId],
    );
    if (rows.isEmpty) return false;
    final storedHash = (rows.first['pin_hash'] as String?) ?? '';
    final salt = (rows.first['pin_salt'] as String?) ?? '';
    if (storedHash.isEmpty) return true;
    final candidate = dart_crypto.sha256.convert(utf8.encode('$salt:$pin')).toString();
    return candidate == storedHash;
  }

  // ---------------------------------------------------------------------------
  // Chart of Accounts & Payment Accounts (§3.7)
  // ---------------------------------------------------------------------------

  List<LedgerAccount> getChartOfAccounts({bool includeArchived = false}) {
    final where = includeArchived ? '' : 'WHERE a.is_archived = 0';
    final rows = db.select('''
      SELECT
        a.*,
        COALESCE(SUM(CASE
          WHEN v.deleted_at IS NULL AND v.status != 'cancelled' THEN j.debit_paise ELSE 0
        END), 0) AS sum_dr,
        COALESCE(SUM(CASE
          WHEN v.deleted_at IS NULL AND v.status != 'cancelled' THEN j.credit_paise ELSE 0
        END), 0) AS sum_cr
      FROM accounts a
      LEFT JOIN journal_lines j ON j.account_id = a.id
      LEFT JOIN vouchers v ON v.id = j.voucher_id
      $where
      GROUP BY a.id
      ORDER BY a.code ASC;
    ''');

    return rows.map((row) {
      final dr = ((row['sum_dr'] as num?) ?? 0).toInt();
      final cr = ((row['sum_cr'] as num?) ?? 0).toInt();
      final normal = (row['normal_side'] as String?) ?? 'debit';
      final bal = normal == 'debit' ? dr - cr : cr - dr;
      return LedgerAccount.fromRow(row, computedBalance: Money.paise(bal));
    }).toList();
  }

  List<PaymentAccount> getPaymentAccounts({bool includeArchived = false}) {
    return getChartOfAccounts(includeArchived: includeArchived)
        .where((a) => a.isPaymentAccount)
        .map(PaymentAccount.fromLedgerAccount)
        .toList();
  }

  String saveLedgerAccount({
    String? id,
    required String code,
    required String name,
    required AccountGroup group,
    String subGroup = '',
    AccountType? paymentAccountType,
    String accountNumber = '',
    String ifscCode = '',
    String upiId = '',
    Money overdraftLimit = Money.zero,
    Money openingBalance = Money.zero,
    bool isDefault = false,
  }) {
    final now = DateTime.now().toIso8601String();
    return _runInTransaction(() {
      if (isDefault && paymentAccountType != null) {
        db.execute('UPDATE accounts SET is_default = 0 WHERE payment_account_type IS NOT NULL;');
      }
      if (id == null) {
        final newId = _uuid.v4();
        db.execute(
          '''
          INSERT INTO accounts (
            id, code, name, account_group, sub_group, normal_side, is_system,
            payment_account_type, account_number, ifsc_code, upi_id,
            overdraft_limit_paise, opening_balance_paise, is_default, is_archived, created_at
          ) VALUES (?, ?, ?, ?, ?, ?, 0, ?, ?, ?, ?, ?, ?, ?, 0, ?);
          ''',
          [
            newId,
            code.trim(),
            name.trim(),
            group.label,
            subGroup.trim().isEmpty ? group.label : subGroup.trim(),
            group.normalSide,
            paymentAccountType?.value,
            accountNumber.trim(),
            ifscCode.trim().toUpperCase(),
            upiId.trim(),
            overdraftLimit.paise,
            openingBalance.paise,
            isDefault ? 1 : 0,
            now,
          ],
        );
        if (!openingBalance.isZero) {
          _postOpeningBalanceForAccount(newId, openingBalance, group.normalSide);
        }
        recordAuditEvent(
          eventType: 'ACCOUNT_ADDED',
          summary: 'Added account ${name.trim()} (${group.label})',
          entityType: 'account',
          entityId: newId,
        );
        return newId;
      } else {
        db.execute(
          '''
          UPDATE accounts SET
            name = ?, account_group = ?, sub_group = ?, payment_account_type = ?,
            account_number = ?, ifsc_code = ?, upi_id = ?, overdraft_limit_paise = ?,
            opening_balance_paise = ?, is_default = ?
          WHERE id = ?;
          ''',
          [
            name.trim(),
            group.label,
            subGroup.trim().isEmpty ? group.label : subGroup.trim(),
            paymentAccountType?.value,
            accountNumber.trim(),
            ifscCode.trim().toUpperCase(),
            upiId.trim(),
            overdraftLimit.paise,
            openingBalance.paise,
            isDefault ? 1 : 0,
            id,
          ],
        );
        _upsertOpeningBalanceForAccount(id, openingBalance, group.normalSide);
        return id;
      }
    });
  }

  String savePaymentAccount({
    String? id,
    required String name,
    required AccountType accountType,
    String accountNumber = '',
    String ifscCode = '',
    String upiId = '',
    Money overdraftLimit = Money.zero,
    Money openingBalance = Money.zero,
    bool isDefault = false,
    String? fixedCode,
  }) {
    String code = fixedCode ?? '';
    if (code.isEmpty && id == null) {
      final count = ((db.select(
        "SELECT COUNT(*) AS c FROM accounts WHERE payment_account_type IS NOT NULL;",
      ).first['c'] as num)).toInt();
      code = '10${(count + 11).toString().padLeft(2, '0')}';
      while (db.select('SELECT id FROM accounts WHERE code = ?;', [code]).isNotEmpty) {
        code = '${int.parse(code) + 1}';
      }
    } else if (id != null) {
      final existing = db.select('SELECT code FROM accounts WHERE id = ?;', [id]);
      code = existing.isNotEmpty ? (existing.first['code'] as String) : '1099';
    }
    return saveLedgerAccount(
      id: id,
      code: code,
      name: name,
      group: AccountGroup.assets,
      subGroup: 'Cash & Bank',
      paymentAccountType: accountType,
      accountNumber: accountNumber,
      ifscCode: ifscCode,
      upiId: upiId,
      overdraftLimit: overdraftLimit,
      openingBalance: openingBalance,
      isDefault: isDefault,
    );
  }

  void _postOpeningBalanceForAccount(
    String accountId,
    Money opening,
    String normalSide,
  ) {
    final now = DateTime.now();
    final nowIso = now.toIso8601String();
    final fy = getBusinessProfile().financialYear;
    final vid = _uuid.v4();
    final seq = _nextEntrySeq();
    final absP = opening.paise.abs();
    final isDr = normalSide == 'debit' ? opening.isPositive : opening.isNegative;

    db.execute(
      '''
      INSERT INTO vouchers (
        id, entry_seq, voucher_no, voucher_type, fy_label, entry_date,
        account_id, debit_paise, credit_paise, amount_paise,
        narration, created_by_profile_id, created_at, updated_at
      ) VALUES (?, ?, ?, 'opening', ?, ?, ?, ?, ?, ?, 'Opening balance', ?, ?, ?);
      ''',
      [
        vid, seq, 'OPN/A/$seq', fy, nowIso, accountId,
        isDr ? absP : 0, isDr ? 0 : absP, absP,
        _activeProfileId, nowIso, nowIso,
      ],
    );
    final openEq = _systemAccountId(SystemAccountCodes.openingBalanceEquity);
    _postBalancedJournalLines(vid, [
      (accountId: accountId, partyId: null, debitPaise: isDr ? absP : 0, creditPaise: isDr ? 0 : absP, narration: 'Opening balance'),
      (accountId: openEq, partyId: null, debitPaise: isDr ? 0 : absP, creditPaise: isDr ? absP : 0, narration: 'Opening balance equity'),
    ]);
  }

  void _upsertOpeningBalanceForAccount(
    String accountId,
    Money opening,
    String normalSide,
  ) {
    final existing = db.select(
      "SELECT id FROM vouchers WHERE voucher_type = 'opening' AND account_id = ? AND party_id IS NULL AND deleted_at IS NULL;",
      [accountId],
    );
    for (final r in existing) {
      db.execute('DELETE FROM journal_lines WHERE voucher_id = ?;', [r['id']]);
      db.execute('DELETE FROM vouchers WHERE id = ?;', [r['id']]);
    }
    if (!opening.isZero) {
      _postOpeningBalanceForAccount(accountId, opening, normalSide);
    }
  }

  // ---------------------------------------------------------------------------
  // Parties (Balances strictly derived from `journal_lines`, Archive not Delete)
  // ---------------------------------------------------------------------------

  List<PartySummary> getPartySummaries({bool includeArchived = false}) {
    final where = includeArchived ? '' : 'WHERE p.is_archived = 0';
    final rows = db.select('''
      SELECT
        p.*,
        COALESCE(jl.sum_dr, 0) AS total_debit_paise,
        COALESCE(jl.sum_cr, 0) AS total_credit_paise,
        COALESCE(vc.entry_count, 0) AS entry_count,
        vc.last_entry_date AS last_entry_date,
        vc.earliest_due_date AS earliest_due_date
      FROM parties p
      LEFT JOIN (
        SELECT
          j.party_id,
          SUM(j.debit_paise) AS sum_dr,
          SUM(j.credit_paise) AS sum_cr
        FROM journal_lines j
        INNER JOIN vouchers v ON v.id = j.voucher_id
        WHERE j.party_id IS NOT NULL AND v.deleted_at IS NULL AND v.status != 'cancelled'
        GROUP BY j.party_id
      ) jl ON jl.party_id = p.id
      LEFT JOIN (
        SELECT
          party_id,
          COUNT(id) AS entry_count,
          MAX(entry_date) AS last_entry_date,
          MIN(CASE WHEN due_date IS NOT NULL AND due_date != '' THEN due_date ELSE NULL END) AS earliest_due_date
        FROM vouchers
        WHERE party_id IS NOT NULL AND deleted_at IS NULL AND status != 'cancelled' AND voucher_type != 'opening'
        GROUP BY party_id
      ) vc ON vc.party_id = p.id
      $where
      ORDER BY COALESCE(vc.last_entry_date, p.updated_at) DESC;
    ''');

    return rows.map((row) {
      final party = Party.fromRow(row);
      final totalDr = Money.paise(((row['total_debit_paise'] as num?) ?? 0).toInt());
      final totalCr = Money.paise(((row['total_credit_paise'] as num?) ?? 0).toInt());
      final net = totalDr - totalCr;
      final lastDateStr = row['last_entry_date'] as String?;
      final dueStr = row['earliest_due_date'] as String?;
      return PartySummary(
        party: party,
        totalDebit: totalDr,
        totalCredit: totalCr,
        netBalance: net,
        entryCount: ((row['entry_count'] as num?) ?? 0).toInt(),
        lastEntryDate: lastDateStr != null ? DateTime.tryParse(lastDateStr) : null,
        earliestOverdueDate: dueStr != null ? DateTime.tryParse(dueStr) : null,
      );
    }).toList();
  }

  PartySummary? getPartySummary(String partyId) {
    final all = getPartySummaries(includeArchived: true);
    for (final s in all) {
      if (s.party.id == partyId) return s;
    }
    return null;
  }

  String saveParty({
    String? id,
    required String name,
    PartyType partyType = PartyType.customer,
    String phone = '',
    String secondaryPhones = '',
    String email = '',
    String address = '',
    String shippingAddress = '',
    String city = '',
    String stateCode = '',
    String gstin = '',
    String pan = '',
    String udyamNo = '',
    bool isMsme = false,
    Money openingBalance = Money.zero,
    DateTime? openingBalanceDate,
    Money creditLimit = Money.zero,
    String creditLimitAction = 'warn',
    int creditDays = 30,
    RateBps discountRate = RateBps.zero,
    String partyGroup = '',
    String tags = '',
    String areaRoute = '',
    String category = 'General',
    String notes = '',
    String photoBase64 = '',
    bool doNotRemind = false,
  }) {
    final now = DateTime.now().toIso8601String();
    final resolvedState = stateCode.trim().isNotEmpty
        ? stateCode.trim()
        : getBusinessProfile().stateCode;

    return _runInTransaction(() {
      if (id == null) {
        final newId = _uuid.v4();
        db.execute(
          '''
          INSERT INTO parties (
            id, name, party_type, phone, secondary_phones, email,
            billing_address, shipping_address, city, state_code, gstin, pan,
            udyam_no, is_msme, opening_balance_paise, opening_balance_date,
            credit_limit_paise, credit_limit_action, credit_days, discount_bps,
            party_group, tags, area_route, category, notes, photo_base64,
            do_not_remind, is_archived, created_at, updated_at
          ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 0, ?, ?);
          ''',
          [
            newId,
            name.trim(),
            partyType.value,
            phone.trim(),
            secondaryPhones.trim(),
            email.trim(),
            address.trim(),
            shippingAddress.trim(),
            city.trim(),
            resolvedState,
            gstin.trim().toUpperCase(),
            pan.trim().toUpperCase(),
            udyamNo.trim().toUpperCase(),
            isMsme || udyamNo.trim().isNotEmpty ? 1 : 0,
            openingBalance.paise,
            openingBalanceDate?.toIso8601String(),
            creditLimit.paise,
            creditLimitAction,
            creditDays,
            discountRate.bps,
            partyGroup.trim(),
            tags.trim(),
            areaRoute.trim(),
            category.trim().isEmpty ? 'General' : category.trim(),
            notes.trim(),
            photoBase64,
            doNotRemind ? 1 : 0,
            now,
            now,
          ],
        );
        if (!openingBalance.isZero) {
          _upsertPartyOpeningVoucher(
            partyId: newId,
            partyType: partyType,
            openingBalance: openingBalance,
            asOfDate: openingBalanceDate ?? DateTime.now(),
          );
        }
        recordAuditEvent(
          eventType: 'PARTY_ADDED',
          summary: 'Added ${partyType.label}: ${name.trim()}',
          entityType: 'party',
          entityId: newId,
        );
        return newId;
      } else {
        db.execute(
          '''
          UPDATE parties SET
            name = ?, party_type = ?, phone = ?, secondary_phones = ?, email = ?,
            billing_address = ?, shipping_address = ?, city = ?, state_code = ?,
            gstin = ?, pan = ?, udyam_no = ?, is_msme = ?,
            opening_balance_paise = ?, opening_balance_date = ?,
            credit_limit_paise = ?, credit_limit_action = ?, credit_days = ?,
            discount_bps = ?, party_group = ?, tags = ?, area_route = ?,
            category = ?, notes = ?, photo_base64 = ?, do_not_remind = ?, updated_at = ?
          WHERE id = ?;
          ''',
          [
            name.trim(),
            partyType.value,
            phone.trim(),
            secondaryPhones.trim(),
            email.trim(),
            address.trim(),
            shippingAddress.trim(),
            city.trim(),
            resolvedState,
            gstin.trim().toUpperCase(),
            pan.trim().toUpperCase(),
            udyamNo.trim().toUpperCase(),
            isMsme || udyamNo.trim().isNotEmpty ? 1 : 0,
            openingBalance.paise,
            openingBalanceDate?.toIso8601String(),
            creditLimit.paise,
            creditLimitAction,
            creditDays,
            discountRate.bps,
            partyGroup.trim(),
            tags.trim(),
            areaRoute.trim(),
            category.trim().isEmpty ? 'General' : category.trim(),
            notes.trim(),
            photoBase64,
            doNotRemind ? 1 : 0,
            now,
            id,
          ],
        );
        _upsertPartyOpeningVoucher(
          partyId: id,
          partyType: partyType,
          openingBalance: openingBalance,
          asOfDate: openingBalanceDate ?? DateTime.now(),
        );
        recordAuditEvent(
          eventType: 'PARTY_UPDATED',
          summary: 'Updated party details for ${name.trim()}',
          entityType: 'party',
          entityId: id,
        );
        return id;
      }
    });
  }

  void _upsertPartyOpeningVoucher({
    required String partyId,
    required PartyType partyType,
    required Money openingBalance,
    required DateTime asOfDate,
  }) {
    final existing = db.select(
      "SELECT id FROM vouchers WHERE voucher_type = 'opening' AND party_id = ? AND deleted_at IS NULL;",
      [partyId],
    );
    for (final r in existing) {
      db.execute('DELETE FROM journal_lines WHERE voucher_id = ?;', [r['id']]);
      db.execute('DELETE FROM vouchers WHERE id = ?;', [r['id']]);
    }
    if (openingBalance.isZero) return;

    final nowIso = DateTime.now().toIso8601String();
    final fy = DateHelpers.financialYearForDate(
      asOfDate,
      startMonth: getBusinessProfile().fyStartMonth,
    );
    final vid = _uuid.v4();
    final seq = _nextEntrySeq();
    final absP = openingBalance.paise.abs();
    final isDr = openingBalance.isPositive;
    final ctrlAcct = _systemAccountId(
      partyType == PartyType.supplier
          ? SystemAccountCodes.sundryCreditors
          : SystemAccountCodes.sundryDebtors,
    );
    final openEq = _systemAccountId(SystemAccountCodes.openingBalanceEquity);

    db.execute(
      '''
      INSERT INTO vouchers (
        id, entry_seq, voucher_no, voucher_type, fy_label, entry_date,
        party_id, debit_paise, credit_paise, amount_paise,
        narration, created_by_profile_id, created_at, updated_at
      ) VALUES (?, ?, ?, 'opening', ?, ?, ?, ?, ?, ?, 'Opening balance b/f', ?, ?, ?);
      ''',
      [
        vid, seq, 'OPN/P/$seq', fy, asOfDate.toIso8601String(),
        partyId, isDr ? absP : 0, isDr ? 0 : absP, absP,
        _activeProfileId, nowIso, nowIso,
      ],
    );
    _postBalancedJournalLines(vid, [
      (accountId: ctrlAcct, partyId: partyId, debitPaise: isDr ? absP : 0, creditPaise: isDr ? 0 : absP, narration: 'Party opening balance'),
      (accountId: openEq, partyId: null, debitPaise: isDr ? 0 : absP, creditPaise: isDr ? absP : 0, narration: 'Opening balance equity'),
    ]);
  }

  /// Archives a party (hides from active lists while keeping 100% of history & reports §3.2).
  void archiveParty(String partyId, {bool archived = true}) {
    _runInTransaction(() {
      final rows = db.select('SELECT name FROM parties WHERE id = ?;', [partyId]);
      if (rows.isEmpty) return;
      final name = rows.first['name'] as String;
      db.execute(
        'UPDATE parties SET is_archived = ?, updated_at = ? WHERE id = ?;',
        [archived ? 1 : 0, DateTime.now().toIso8601String(), partyId],
      );
      recordAuditEvent(
        eventType: archived ? 'PARTY_ARCHIVED' : 'PARTY_UNARCHIVED',
        summary: '${archived ? "Archived" : "Restored"} party $name',
        entityType: 'party',
        entityId: partyId,
      );
    });
  }

  /// Refuses hard deletion whenever a party has ANY entry, invoice, or non-zero balance (§3.2).
  void deleteParty(String partyId) {
    _runInTransaction(() {
      final existing = db.select('SELECT name FROM parties WHERE id = ?;', [partyId]);
      if (existing.isEmpty) return;
      final name = existing.first['name'] as String;

      final vCount = ((db.select(
        'SELECT COUNT(*) AS c FROM vouchers WHERE party_id = ?;',
        [partyId],
      ).first['c'] as num)).toInt();
      final iCount = ((db.select(
        'SELECT COUNT(*) AS c FROM invoices WHERE party_id = ?;',
        [partyId],
      ).first['c'] as num)).toInt();
      final jCount = ((db.select(
        'SELECT COUNT(*) AS c FROM journal_lines WHERE party_id = ?;',
        [partyId],
      ).first['c'] as num)).toInt();

      if (vCount > 0 || iCount > 0 || jCount > 0) {
        throw FinancialIntegrityException(
          'Cannot delete "$name" because they have accounting history ($vCount vouchers, $iCount invoices). Archive the party instead to preserve ledger integrity.',
        );
      }

      db.execute('DELETE FROM party_followups WHERE party_id = ?;', [partyId]);
      db.execute('DELETE FROM recurring_khata WHERE party_id = ?;', [partyId]);
      db.execute('DELETE FROM parties WHERE id = ?;', [partyId]);
      recordAuditEvent(
        eventType: 'PARTY_DELETED',
        summary: 'Deleted unused party $name (zero history)',
        entityType: 'party',
        entityId: partyId,
      );
    });
  }

  /// Merges [sourcePartyId] into [targetPartyId], moving all vouchers, invoices, journal lines,
  /// follow-ups, recurring rules, and preserving distinct phone numbers (§4 Phase 2 & §5 #6).
  void mergeParties({
    required String sourcePartyId,
    required String targetPartyId,
  }) {
    if (sourcePartyId == targetPartyId) {
      throw ArgumentError('Cannot merge a party with itself.');
    }
    _runInTransaction(() {
      final src = db.select(
        'SELECT name, phone, secondary_phones FROM parties WHERE id = ?;',
        [sourcePartyId],
      );
      final tgt = db.select(
        'SELECT name, phone, secondary_phones FROM parties WHERE id = ?;',
        [targetPartyId],
      );
      if (src.isEmpty || tgt.isEmpty) {
        throw ArgumentError('Both source and target parties must exist.');
      }
      final srcName = src.first['name'] as String;
      final tgtName = tgt.first['name'] as String;

      final srcPhone = ((src.first['phone'] as String?) ?? '').trim();
      final tgtPhone = ((tgt.first['phone'] as String?) ?? '').trim();
      final mergedSecondaries = <String>{
        ...((tgt.first['secondary_phones'] as String?) ?? '')
            .split(',')
            .map((s) => s.trim())
            .where((s) => s.isNotEmpty),
        ...((src.first['secondary_phones'] as String?) ?? '')
            .split(',')
            .map((s) => s.trim())
            .where((s) => s.isNotEmpty),
      };
      if (srcPhone.isNotEmpty && srcPhone != tgtPhone) {
        mergedSecondaries.add(srcPhone);
      }
      db.execute(
        'UPDATE parties SET secondary_phones = ?, updated_at = ? WHERE id = ?;',
        [
          mergedSecondaries.join(', '),
          DateTime.now().toIso8601String(),
          targetPartyId,
        ],
      );

      db.execute('UPDATE vouchers SET party_id = ? WHERE party_id = ?;', [targetPartyId, sourcePartyId]);
      db.execute('UPDATE invoices SET party_id = ? WHERE party_id = ?;', [targetPartyId, sourcePartyId]);
      db.execute('UPDATE journal_lines SET party_id = ? WHERE party_id = ?;', [targetPartyId, sourcePartyId]);
      db.execute('UPDATE party_followups SET party_id = ? WHERE party_id = ?;', [targetPartyId, sourcePartyId]);
      db.execute('UPDATE recurring_khata SET party_id = ? WHERE party_id = ?;', [targetPartyId, sourcePartyId]);
      db.execute('UPDATE parties SET is_archived = 1, updated_at = ? WHERE id = ?;', [
        DateTime.now().toIso8601String(),
        sourcePartyId,
      ]);
      recordAuditEvent(
        eventType: 'PARTY_MERGED',
        summary: 'Merged party "$srcName" into "$tgtName" (all history moved & source archived)',
        entityType: 'party',
        entityId: targetPartyId,
      );
    });
  }

  // ---------------------------------------------------------------------------
  // Vouchers & Double-Entry Posting (§3.2, §3.6, §3.7, §5 #11/#12)
  // ---------------------------------------------------------------------------

  String addLedgerEntry({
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
    String? customVoucherNo,
    String? invoiceId,
    String? idempotencyKey,
    bool bypassCreditLimitBlock = false,
    List<({String accountId, String? partyId, Money debit, Money credit, String narration})>? customJournalLines,
  }) {
    final cleanAmt = amount.abs();
    if (!cleanAmt.isPositive) {
      throw ArgumentError('Entry amount must be greater than zero.');
    }

    // Idempotent commit check (§5 #11): double-tapping Save returns existing ID instead of duplicating!
    if (idempotencyKey != null && idempotencyKey.isNotEmpty) {
      final dup = db.select(
        'SELECT id FROM vouchers WHERE idempotency_key = ?;',
        [idempotencyKey],
      );
      if (dup.isNotEmpty) {
        return dup.first['id'] as String;
      }
    }

    final effectiveDate = entryDate ?? DateTime.now();
    _assertDateNotLocked(effectiveDate);

    final isDebit = isDebitOverride ?? voucherType.defaultIsDebitOnParty;

    // Enforce configurable Party Credit Limit block (§4 Phase 2)
    if (!bypassCreditLimitBlock &&
        partyId != null &&
        partyId.isNotEmpty &&
        isDebit &&
        (voucherType == VoucherType.youGave ||
            voucherType == VoucherType.saleInvoice)) {
      final pSum = getPartySummary(partyId);
      if (pSum != null &&
          pSum.party.creditLimit.isPositive &&
          pSum.party.creditLimitAction == 'block') {
        final projected = pSum.netBalance + cleanAmt;
        if (projected > pSum.party.creditLimit) {
          throw FinancialIntegrityException(
            'Credit limit exceeded for "${pSum.party.name}" (projected ${projected.format()} > limit ${pSum.party.creditLimit.format()}).',
          );
        }
      }
    }

    return _runInTransaction(() {
      final profile = getBusinessProfile();
      final now = DateTime.now();
      final nowIso = now.toIso8601String();
      final dateIso = effectiveDate.toIso8601String();
      final fy = DateHelpers.financialYearForDate(
        effectiveDate,
        startMonth: profile.fyStartMonth,
      );
      final id = _uuid.v4();
      final seq = _nextEntrySeq();
      final voucherNo =
          (customVoucherNo != null && customVoucherNo.trim().isNotEmpty)
              ? customVoucherNo.trim()
              : _nextVoucherNumber(voucherType, effectiveDate);

      Money taxable = cleanAmt;
      Money cgst = Money.zero;
      Money sgst = Money.zero;
      Money igst = Money.zero;
      Money gross = cleanAmt;

      if (gstApplied && gstRate.bps > 0) {
        if (isTaxInclusive) {
          taxable = cleanAmt.extractTaxableFromInclusive(gstRate.bps);
          final split = taxable.calculateGst(
            gstRateBps: gstRate.bps,
            isInterstate: isInterstate,
          );
          cgst = split.cgst;
          sgst = split.sgst;
          igst = split.igst;
          gross = cleanAmt;
          // Ensure taxable + tax == gross exactly to the paisa
          taxable = gross - split.totalTax;
        } else {
          taxable = cleanAmt;
          final split = taxable.calculateGst(
            gstRateBps: gstRate.bps,
            isInterstate: isInterstate,
          );
          cgst = split.cgst;
          sgst = split.sgst;
          igst = split.igst;
          gross = taxable + split.totalTax;
        }
      }

      // Resolve payment account for cash/bank moving entries
      String? resolvedAccountId = accountId;
      if (resolvedAccountId == null &&
          paymentMode != PaymentMode.credit &&
          (voucherType == VoucherType.youGave ||
              voucherType == VoucherType.youGot ||
              voucherType == VoucherType.cashIn ||
              voucherType == VoucherType.cashOut)) {
        final accts = getPaymentAccounts();
        if (accts.isNotEmpty) {
          resolvedAccountId = accts
              .firstWhere(
                (a) => paymentMode == PaymentMode.cash
                    ? a.accountType == AccountType.cash
                    : a.accountType != AccountType.cash,
                orElse: () => accts.first,
              )
              .id;
        }
      }

      final finalDr = isDebit ? gross.paise : 0;
      final finalCr = isDebit ? 0 : gross.paise;

      db.execute(
        '''
        INSERT INTO vouchers (
          id, entry_seq, idempotency_key, voucher_no, voucher_type, fy_label,
          entry_date, due_date, party_id, account_id, to_account_id, branch_id,
          qty_milli, unit, rate_paise,
          debit_paise, credit_paise, amount_paise,
          taxable_paise, cgst_paise, sgst_paise, igst_paise, cess_paise,
          gst_rate_bps, is_interstate, gst_applied,
          payment_mode, reference_no, category, narration, invoice_id,
          status, version, created_by_profile_id, created_at, updated_at
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 0, ?, ?, ?, ?, ?, ?, ?, ?, 'active', 1, ?, ?, ?);
        ''',
        [
          id, seq, idempotencyKey, voucherNo, voucherType.value, fy,
          dateIso, dueDate?.toIso8601String(), partyId, resolvedAccountId, toAccountId, branchId,
          quantity?.milli, unit.trim(), unitRate?.paise,
          finalDr, finalCr, gross.paise,
          taxable.paise, cgst.paise, sgst.paise, igst.paise,
          gstApplied ? gstRate.bps : 0, isInterstate ? 1 : 0, gstApplied ? 1 : 0,
          paymentMode.value, referenceNo.trim(),
          category.trim().isEmpty ? 'General' : category.trim(),
          narration.trim(), invoiceId, _activeProfileId, nowIso, nowIso,
        ],
      );

      // Post balanced double-entry journal_lines!
      if (customJournalLines != null && customJournalLines.isNotEmpty) {
        _postBalancedJournalLines(
          id,
          customJournalLines
              .map((l) => (
                    accountId: l.accountId,
                    partyId: l.partyId,
                    debitPaise: l.debit.paise,
                    creditPaise: l.credit.paise,
                    narration: l.narration,
                  ))
              .toList(),
        );
      } else {
        _postStandardVoucherJournal(
          voucherId: id,
          voucherType: voucherType,
          partyId: partyId,
          accountId: resolvedAccountId,
          toAccountId: toAccountId,
          gross: gross,
          taxable: taxable,
          cgst: cgst,
          sgst: sgst,
          igst: igst,
          cess: Money.zero,
          roundOff: Money.zero,
          category: category,
          isDebit: isDebit,
        );
      }

      // Record initial version 1 snapshot in entity_versions
      _recordEntityVersion(
        entityType: 'voucher',
        entityId: id,
        version: 1,
        snapshot: {
          'voucherNo': voucherNo,
          'voucherType': voucherType.value,
          'entryDate': dateIso,
          'amountPaise': gross.paise,
          'partyId': partyId,
          'accountId': resolvedAccountId,
          'paymentMode': paymentMode.value,
          'category': category,
          'narration': narration.trim(),
        },
        reason: 'Initial entry',
      );

      recordAuditEvent(
        eventType: 'ENTRY_POSTED',
        summary: '${voucherType.label} ($voucherNo) · ${gross.format(symbol: profile.currencySymbol)}',
        entityType: 'voucher',
        entityId: id,
        newValues: {'amountPaise': gross.paise, 'voucherNo': voucherNo},
      );
      return id;
    });
  }

  String _partyControlAccountId(String? partyId) {
    if (partyId == null) return _systemAccountId(SystemAccountCodes.sundryDebtors);
    final rows = db.select('SELECT party_type FROM parties WHERE id = ?;', [partyId]);
    final pType = rows.isNotEmpty ? (rows.first['party_type'] as String?) : 'customer';
    return _systemAccountId(
      pType == 'supplier'
          ? SystemAccountCodes.sundryCreditors
          : SystemAccountCodes.sundryDebtors,
    );
  }

  String _expenseAccountForCategory(String category) {
    final lower = category.toLowerCase();
    if (lower.contains('rent') || lower.contains('utilit')) {
      return _systemAccountId(SystemAccountCodes.rentAndUtilities);
    }
    if (lower.contains('salary') || lower.contains('wage')) {
      return _systemAccountId(SystemAccountCodes.salariesAndWages);
    }
    if (lower.contains('transport') || lower.contains('freight')) {
      return _systemAccountId(SystemAccountCodes.transportAndFreight);
    }
    if (lower.contains('bank')) {
      return _systemAccountId(SystemAccountCodes.bankCharges);
    }
    return _systemAccountId(SystemAccountCodes.operatingExpenses);
  }

  void _postStandardVoucherJournal({
    required String voucherId,
    required VoucherType voucherType,
    required String? partyId,
    required String? accountId,
    required String? toAccountId,
    required Money gross,
    required Money taxable,
    required Money cgst,
    required Money sgst,
    required Money igst,
    required Money cess,
    required Money roundOff,
    required String category,
    required bool isDebit,
  }) {
    final lines = <({String accountId, String? partyId, int debitPaise, int creditPaise, String narration})>[];
    final fallbackAcct = accountId ?? _systemAccountId(SystemAccountCodes.suspense);
    final partyCtrl = _partyControlAccountId(partyId);

    void add(String acct, int dr, int cr, {String? pId, String note = ''}) {
      if (dr == 0 && cr == 0) return;
      lines.add((accountId: acct, partyId: pId, debitPaise: dr, creditPaise: cr, narration: note));
    }

    switch (voucherType) {
      case VoucherType.youGave:
        add(partyCtrl, gross.paise, 0, pId: partyId, note: 'You Gave (Dr)');
        add(fallbackAcct, 0, gross.paise, note: 'Payment out');
      case VoucherType.youGot:
        add(fallbackAcct, gross.paise, 0, note: 'Receipt in');
        add(partyCtrl, 0, gross.paise, pId: partyId, note: 'You Got (Cr)');
      case VoucherType.cashIn:
        add(fallbackAcct, gross.paise, 0, note: 'Cash in');
        add(_systemAccountId(SystemAccountCodes.directIncome), 0, gross.paise, note: category);
      case VoucherType.cashOut:
        add(_expenseAccountForCategory(category), gross.paise, 0, note: category);
        add(fallbackAcct, 0, gross.paise, note: 'Cash out');
      case VoucherType.contra:
        add(toAccountId ?? fallbackAcct, gross.paise, 0, note: 'Contra transfer in');
        add(fallbackAcct, 0, gross.paise, note: 'Contra transfer out');
      case VoucherType.saleInvoice:
        add(partyCtrl, gross.paise, 0, pId: partyId, note: 'Sale Invoice');
        add(_systemAccountId(SystemAccountCodes.sales), 0, taxable.paise, note: 'Sales');
        add(_systemAccountId(SystemAccountCodes.outputCgst), 0, cgst.paise, note: 'Output CGST');
        add(_systemAccountId(SystemAccountCodes.outputSgst), 0, sgst.paise, note: 'Output SGST');
        add(_systemAccountId(SystemAccountCodes.outputIgst), 0, igst.paise, note: 'Output IGST');
        add(_systemAccountId(SystemAccountCodes.outputCess), 0, cess.paise, note: 'Output Cess');
        if (roundOff.isPositive) {
          add(_systemAccountId(SystemAccountCodes.roundOffIncome), 0, roundOff.paise, note: 'Round-off');
        } else if (roundOff.isNegative) {
          add(_systemAccountId(SystemAccountCodes.roundOffExpense), roundOff.abs().paise, 0, note: 'Round-off');
        }
      case VoucherType.purchaseBill:
        add(_systemAccountId(SystemAccountCodes.purchases), taxable.paise, 0, note: 'Purchases');
        add(_systemAccountId(SystemAccountCodes.inputCgst), cgst.paise, 0, note: 'Input CGST');
        add(_systemAccountId(SystemAccountCodes.inputSgst), sgst.paise, 0, note: 'Input SGST');
        add(_systemAccountId(SystemAccountCodes.inputIgst), igst.paise, 0, note: 'Input IGST');
        add(_systemAccountId(SystemAccountCodes.inputCess), cess.paise, 0, note: 'Input Cess');
        if (roundOff.isPositive) {
          add(_systemAccountId(SystemAccountCodes.roundOffExpense), roundOff.paise, 0, note: 'Round-off');
        } else if (roundOff.isNegative) {
          add(_systemAccountId(SystemAccountCodes.roundOffIncome), 0, roundOff.abs().paise, note: 'Round-off');
        }
        add(partyCtrl, 0, gross.paise, pId: partyId, note: 'Purchase Bill');
      case VoucherType.debitNote:
      case VoucherType.purchaseReturn:
        add(partyCtrl, gross.paise, 0, pId: partyId, note: voucherType.label);
        add(_systemAccountId(SystemAccountCodes.purchaseReturn), 0, gross.paise);
      case VoucherType.creditNote:
      case VoucherType.salesReturn:
        add(_systemAccountId(SystemAccountCodes.salesReturn), gross.paise, 0);
        add(partyCtrl, 0, gross.paise, pId: partyId, note: voucherType.label);
      case VoucherType.interest:
        add(partyCtrl, gross.paise, 0, pId: partyId, note: 'Overdue Interest');
        add(_systemAccountId(SystemAccountCodes.interestIncome), 0, gross.paise);
      case VoucherType.badDebt:
        add(_systemAccountId(SystemAccountCodes.badDebtsExpense), gross.paise, 0, note: 'Bad debt write-off');
        add(partyCtrl, 0, gross.paise, pId: partyId, note: 'Write-off');
      default:
        if (isDebit) {
          add(partyId != null ? partyCtrl : _expenseAccountForCategory(category), gross.paise, 0, pId: partyId);
          add(fallbackAcct, 0, gross.paise);
        } else {
          add(fallbackAcct, gross.paise, 0);
          add(partyId != null ? partyCtrl : _systemAccountId(SystemAccountCodes.directIncome), 0, gross.paise, pId: partyId);
        }
    }

    _postBalancedJournalLines(voucherId, lines);
  }

  /// Edits a voucher immutably: creates a new version in `entity_versions`, re-posts
  /// balanced `journal_lines`, and logs old → new values in `audit_logs` (§3.2).
  void updateLedgerEntry({
    required String id,
    required Money amount,
    required DateTime entryDate,
    DateTime? dueDate,
    String? accountId,
    required PaymentMode paymentMode,
    required String referenceNo,
    required String category,
    required String narration,
    String reason = 'Edited entry',
  }) {
    final cleanAmt = amount.abs();
    if (!cleanAmt.isPositive) {
      throw ArgumentError('Amount must be positive.');
    }
    _runInTransaction(() {
      final rows = db.select('SELECT * FROM vouchers WHERE id = ? AND deleted_at IS NULL;', [id]);
      if (rows.isEmpty) return;
      final existing = LedgerEntry.fromRow(rows.first);
      _assertDateNotLocked(existing.entryDate);
      _assertDateNotLocked(entryDate);

      final nextVersion = existing.version + 1;
      final nowIso = DateTime.now().toIso8601String();
      final resolvedAcct = accountId ?? existing.accountId;

      db.execute(
        '''
        UPDATE vouchers SET
          entry_date = ?, due_date = ?, account_id = ?,
          debit_paise = ?, credit_paise = ?, amount_paise = ?,
          taxable_paise = ?, payment_mode = ?, reference_no = ?,
          category = ?, narration = ?, version = ?, updated_at = ?
        WHERE id = ?;
        ''',
        [
          entryDate.toIso8601String(),
          dueDate?.toIso8601String(),
          resolvedAcct,
          existing.isDebit ? cleanAmt.paise : 0,
          existing.isDebit ? 0 : cleanAmt.paise,
          cleanAmt.paise,
          cleanAmt.paise,
          paymentMode.value,
          referenceNo.trim(),
          category.trim().isEmpty ? 'General' : category.trim(),
          narration.trim(),
          nextVersion,
          nowIso,
          id,
        ],
      );

      // Replace journal lines cleanly with new balanced lines
      db.execute('DELETE FROM journal_lines WHERE voucher_id = ?;', [id]);
      _postStandardVoucherJournal(
        voucherId: id,
        voucherType: existing.voucherType,
        partyId: existing.partyId,
        accountId: resolvedAcct,
        toAccountId: existing.toAccountId,
        gross: cleanAmt,
        taxable: cleanAmt,
        cgst: Money.zero,
        sgst: Money.zero,
        igst: Money.zero,
        cess: Money.zero,
        roundOff: Money.zero,
        category: category,
        isDebit: existing.isDebit,
      );

      _recordEntityVersion(
        entityType: 'voucher',
        entityId: id,
        version: nextVersion,
        snapshot: {
          'voucherNo': existing.voucherNo,
          'entryDate': entryDate.toIso8601String(),
          'amountPaise': cleanAmt.paise,
          'paymentMode': paymentMode.value,
          'category': category,
          'narration': narration.trim(),
        },
        reason: reason,
      );

      recordAuditEvent(
        eventType: 'ENTRY_UPDATED',
        summary: 'Edited ${existing.voucherNo} (v$nextVersion): ${existing.amount.format()} → ${cleanAmt.format()}',
        entityType: 'voucher',
        entityId: id,
        oldValues: {'amountPaise': existing.amount.paise, 'narration': existing.narration},
        newValues: {'amountPaise': cleanAmt.paise, 'narration': narration.trim()},
      );
    });
  }

  /// Soft-deletes a voucher (and linked invoice if any) into the Recycle Bin (§3.2).
  void deleteLedgerEntry(String id, {String reason = 'Moved to Recycle Bin'}) {
    _runInTransaction(() {
      final rows = db.select(
        'SELECT * FROM vouchers WHERE id = ? AND deleted_at IS NULL;',
        [id],
      );
      if (rows.isEmpty) return;
      final existing = LedgerEntry.fromRow(rows.first);
      _assertDateNotLocked(existing.entryDate);

      final nowIso = DateTime.now().toIso8601String();
      if (existing.invoiceId != null && existing.invoiceId!.isNotEmpty) {
        db.execute(
          '''
          UPDATE invoices SET deleted_at = ?, deleted_by = ?, delete_reason = ?, updated_at = ?
          WHERE id = ?;
          ''',
          [nowIso, _activeProfileName, reason, nowIso, existing.invoiceId],
        );
        db.execute(
          '''
          UPDATE vouchers SET deleted_at = ?, deleted_by = ?, delete_reason = ?, updated_at = ?
          WHERE invoice_id = ?;
          ''',
          [nowIso, _activeProfileName, reason, nowIso, existing.invoiceId],
        );
      } else {
        db.execute(
          '''
          UPDATE vouchers SET deleted_at = ?, deleted_by = ?, delete_reason = ?, updated_at = ?
          WHERE id = ?;
          ''',
          [nowIso, _activeProfileName, reason, nowIso, id],
        );
      }

      recordAuditEvent(
        eventType: 'ENTRY_SOFT_DELETED',
        summary: 'Moved ${existing.voucherNo} (${existing.amount.format()}) to Recycle Bin: $reason',
        entityType: 'voucher',
        entityId: id,
        oldValues: {'amountPaise': existing.amount.paise, 'deletedAt': null},
        newValues: {'deletedAt': nowIso, 'reason': reason},
      );
    });
  }

  /// Restores a soft-deleted voucher (and linked invoice) from the Recycle Bin (§3.2).
  void restoreLedgerEntry(String id) {
    _runInTransaction(() {
      final rows = db.select(
        'SELECT * FROM vouchers WHERE id = ? AND deleted_at IS NOT NULL;',
        [id],
      );
      if (rows.isEmpty) return;
      final existing = LedgerEntry.fromRow(rows.first);
      _assertDateNotLocked(existing.entryDate);

      final nowIso = DateTime.now().toIso8601String();
      if (existing.invoiceId != null && existing.invoiceId!.isNotEmpty) {
        db.execute(
          'UPDATE invoices SET deleted_at = NULL, deleted_by = NULL, delete_reason = NULL, updated_at = ? WHERE id = ?;',
          [nowIso, existing.invoiceId],
        );
        db.execute(
          'UPDATE vouchers SET deleted_at = NULL, deleted_by = NULL, delete_reason = NULL, updated_at = ? WHERE invoice_id = ?;',
          [nowIso, existing.invoiceId],
        );
      } else {
        db.execute(
          'UPDATE vouchers SET deleted_at = NULL, deleted_by = NULL, delete_reason = NULL, updated_at = ? WHERE id = ?;',
          [nowIso, id],
        );
      }

      recordAuditEvent(
        eventType: 'ENTRY_RESTORED',
        summary: 'Restored ${existing.voucherNo} (${existing.amount.format()}) from Recycle Bin',
        entityType: 'voucher',
        entityId: id,
      );
    });
  }

  /// Hard-purges an already soft-deleted voucher from the Recycle Bin, leaving a permanent audit row (§3.2).
  void purgeFromRecycleBin(String id) {
    _runInTransaction(() {
      final rows = db.select(
        'SELECT * FROM vouchers WHERE id = ? AND deleted_at IS NOT NULL;',
        [id],
      );
      if (rows.isEmpty) {
        throw const FinancialIntegrityException(
          'Only soft-deleted entries in the Recycle Bin can be permanently purged.',
        );
      }
      final existing = LedgerEntry.fromRow(rows.first);
      if (existing.invoiceId != null && existing.invoiceId!.isNotEmpty) {
        final linked = db.select(
          'SELECT id FROM vouchers WHERE invoice_id = ?;',
          [existing.invoiceId],
        );
        for (final r in linked) {
          db.execute('DELETE FROM journal_lines WHERE voucher_id = ?;', [r['id']]);
        }
        db.execute('DELETE FROM vouchers WHERE invoice_id = ?;', [existing.invoiceId]);
        db.execute('DELETE FROM invoice_items WHERE invoice_id = ?;', [existing.invoiceId]);
        db.execute('DELETE FROM invoices WHERE id = ?;', [existing.invoiceId]);
      } else {
        db.execute('DELETE FROM journal_lines WHERE voucher_id = ?;', [id]);
        db.execute('DELETE FROM vouchers WHERE id = ?;', [id]);
      }

      recordAuditEvent(
        eventType: 'ENTRY_PURGED',
        summary: 'Permanently purged ${existing.voucherNo} (${existing.amount.format()}) from Recycle Bin',
        entityType: 'voucher',
        entityId: id,
      );
    });
  }

  List<LedgerEntry> getRecycleBinEntries() {
    final rows = db.select('''
      SELECT
        v.*,
        p.name AS party_name,
        a.name AS account_name,
        ta.name AS to_account_name
      FROM vouchers v
      LEFT JOIN parties p ON p.id = v.party_id
      LEFT JOIN accounts a ON a.id = v.account_id
      LEFT JOIN accounts ta ON ta.id = v.to_account_id
      WHERE v.deleted_at IS NOT NULL
      ORDER BY v.deleted_at DESC;
    ''');
    return rows.map(LedgerEntry.fromRow).toList();
  }

  List<EntityVersion> getEntityVersions(String entityType, String entityId) {
    final rows = db.select(
      '''
      SELECT * FROM entity_versions
      WHERE entity_type = ? AND entity_id = ?
      ORDER BY version DESC;
      ''',
      [entityType, entityId],
    );
    return rows.map(EntityVersion.fromRow).toList();
  }

  void _recordEntityVersion({
    required String entityType,
    required String entityId,
    required int version,
    required Map<String, dynamic> snapshot,
    required String reason,
  }) {
    db.execute(
      '''
      INSERT INTO entity_versions (
        id, entity_type, entity_id, version, snapshot_json,
        changed_at, changed_by_profile_id, changed_by_name, reason
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?);
      ''',
      [
        _uuid.v4(),
        entityType,
        entityId,
        version,
        jsonEncode(snapshot),
        DateTime.now().toIso8601String(),
        _activeProfileId,
        _activeProfileName,
        reason,
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Party Khata Running Ledger & Queries (Ordered by entry_date + entry_seq §5 #12)
  // ---------------------------------------------------------------------------

  List<RunningLedgerRow> getPartyLedgerRows(String partyId) {
    final rows = db.select(
      '''
      SELECT
        v.*,
        p.name AS party_name,
        a.name AS account_name,
        ta.name AS to_account_name,
        COALESCE(jl.party_dr, 0) AS party_dr,
        COALESCE(jl.party_cr, 0) AS party_cr,
        (SELECT COUNT(*) FROM entry_attachments ea WHERE ea.voucher_id = v.id) AS attachment_count
      FROM vouchers v
      LEFT JOIN parties p ON p.id = v.party_id
      LEFT JOIN accounts a ON a.id = v.account_id
      LEFT JOIN accounts ta ON ta.id = v.to_account_id
      LEFT JOIN (
        SELECT voucher_id, SUM(debit_paise) AS party_dr, SUM(credit_paise) AS party_cr
        FROM journal_lines
        WHERE party_id = ?
        GROUP BY voucher_id
      ) jl ON jl.voucher_id = v.id
      WHERE v.party_id = ? AND v.deleted_at IS NULL AND v.status != 'cancelled'
      ORDER BY v.entry_date ASC, v.entry_seq ASC;
      ''',
      [partyId, partyId],
    );

    var runningPaise = 0;
    final chronological = <RunningLedgerRow>[];
    for (final row in rows) {
      final entry = LedgerEntry.fromRow(row);
      final dr = ((row['party_dr'] as num?) ?? 0).toInt();
      final cr = ((row['party_cr'] as num?) ?? 0).toInt();
      runningPaise += dr - cr;
      if (entry.voucherType == VoucherType.opening) {
        // Opening balance is already reflected in PartyDetailScreen opening banner & running start
        continue;
      }
      chronological.add(
        RunningLedgerRow(entry: entry, runningBalance: Money.paise(runningPaise)),
      );
    }
    return chronological.reversed.toList();
  }

  List<LedgerEntry> getEntries({
    DateTime? startDate,
    DateTime? endDate,
    VoucherType? voucherType,
    String? accountId,
    String? partyId,
    String? branchId,
    String? searchQuery,
    bool includeDeleted = false,
    bool includeCancelled = false,
    bool includeOpening = false,
    int? limit,
  }) {
    final clauses = <String>[];
    final args = <Object?>[];

    if (!includeDeleted) clauses.add('v.deleted_at IS NULL');
    if (!includeCancelled) clauses.add("v.status != 'cancelled'");
    if (!includeOpening) clauses.add("v.voucher_type != 'opening'");

    if (startDate != null) {
      clauses.add('v.entry_date >= ?');
      args.add(DateTime(startDate.year, startDate.month, startDate.day).toIso8601String());
    }
    if (endDate != null) {
      clauses.add('v.entry_date <= ?');
      args.add(DateTime(endDate.year, endDate.month, endDate.day, 23, 59, 59).toIso8601String());
    }
    if (voucherType != null) {
      clauses.add('v.voucher_type = ?');
      args.add(voucherType.value);
    }
    if (accountId != null && accountId.isNotEmpty) {
      clauses.add('(v.account_id = ? OR v.to_account_id = ?)');
      args.addAll([accountId, accountId]);
    }
    if (partyId != null && partyId.isNotEmpty) {
      clauses.add('v.party_id = ?');
      args.add(partyId);
    }
    if (branchId != null && branchId.isNotEmpty) {
      clauses.add('v.branch_id = ?');
      args.add(branchId);
    }
    if (searchQuery != null && searchQuery.trim().isNotEmpty) {
      final raw = searchQuery.trim();
      final q = '%${raw.toLowerCase()}%';
      final numericMoney = Money.tryParse(raw);
      if (numericMoney != null && numericMoney.paise > 0) {
        clauses.add(
          '(LOWER(v.voucher_no) LIKE ? OR LOWER(v.narration) LIKE ? OR LOWER(v.category) LIKE ? OR LOWER(v.reference_no) LIKE ? OR LOWER(COALESCE(p.name, \'\')) LIKE ? OR v.amount_paise = ?)',
        );
        args.addAll([q, q, q, q, q, numericMoney.paise]);
      } else {
        clauses.add(
          '(LOWER(v.voucher_no) LIKE ? OR LOWER(v.narration) LIKE ? OR LOWER(v.category) LIKE ? OR LOWER(v.reference_no) LIKE ? OR LOWER(COALESCE(p.name, \'\')) LIKE ?)',
        );
        args.addAll([q, q, q, q, q]);
      }
    }

    final where = clauses.isEmpty ? '' : 'WHERE ${clauses.join(' AND ')}';
    final limitSql = limit != null ? 'LIMIT $limit' : '';

    final rows = db.select(
      '''
      SELECT
        v.*,
        p.name AS party_name,
        a.name AS account_name,
        ta.name AS to_account_name,
        (SELECT COUNT(*) FROM entry_attachments ea WHERE ea.voucher_id = v.id) AS attachment_count
      FROM vouchers v
      LEFT JOIN parties p ON p.id = v.party_id
      LEFT JOIN accounts a ON a.id = v.account_id
      LEFT JOIN accounts ta ON ta.id = v.to_account_id
      $where
      ORDER BY v.entry_date DESC, v.entry_seq DESC
      $limitSql;
      ''',
      args,
    );
    return rows.map(LedgerEntry.fromRow).toList();
  }

  List<JournalLine> getJournalLinesForVoucher(String voucherId) {
    final rows = db.select(
      '''
      SELECT j.*, a.name AS account_name, a.code AS account_code
      FROM journal_lines j
      LEFT JOIN accounts a ON a.id = j.account_id
      WHERE j.voucher_id = ?;
      ''',
      [voucherId],
    );
    return rows.map(JournalLine.fromRow).toList();
  }

  // ---------------------------------------------------------------------------
  // Itemized Invoices & Cancellation (Retains Number Forever §3.5)
  // ---------------------------------------------------------------------------

  String createInvoice({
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
    String einvoiceQr = '',
    String vehicleNo = '',
    String lrNo = '',
    String transporterName = '',
    String notes = '',
    String? customInvoiceNo,
    String? sourceDocId,
    String? idempotencyKey,
  }) {
    if (items.isEmpty) {
      throw ArgumentError('Invoice must have at least one line item.');
    }
    _assertDateNotLocked(invoiceDate);

    return _runInTransaction(() {
      final profile = getBusinessProfile();
      final nowIso = DateTime.now().toIso8601String();
      final invoiceId = _uuid.v4();
      final fy = DateHelpers.financialYearForDate(
        invoiceDate,
        startMonth: profile.fyStartMonth,
      );
      final invoiceNo =
          (customInvoiceNo != null && customInvoiceNo.trim().isNotEmpty)
              ? customInvoiceNo.trim()
              : _nextVoucherNumber(invoiceType, invoiceDate);

      // Sum exact integer paise across lines (§3.1: per-line GST summed!)
      var subtotalPaise = 0;
      var lineTaxablePaise = 0;
      var cgstPaise = 0;
      var sgstPaise = 0;
      var igstPaise = 0;
      var cessPaise = 0;
      for (final it in items) {
        subtotalPaise += it.unitPrice.multiplyMilliUnits(it.quantity.milli).paise;
        lineTaxablePaise += it.taxableValue.paise;
        cgstPaise += it.cgstAmount.paise;
        sgstPaise += it.sgstAmount.paise;
        igstPaise += it.igstAmount.paise;
        cessPaise += it.cessAmount.paise;
      }

      final taxablePaise =
          (lineTaxablePaise - extraDiscount.paise + extraCharges.paise).clamp(0, 1 << 62);
      if (extraChargesTax.isPositive) {
        if (isInterstate) {
          igstPaise += extraChargesTax.paise;
        } else {
          final cHalf = (extraChargesTax.paise + 1) ~/ 2;
          cgstPaise += cHalf;
          sgstPaise += extraChargesTax.paise - cHalf;
        }
      }

      final rawGrand = Money.paise(
        taxablePaise + cgstPaise + sgstPaise + igstPaise + cessPaise,
      );
      final roundedGrand = autoRoundOff ? rawGrand.roundToRupee() : rawGrand;
      final roundOff = roundedGrand - rawGrand;
      final effectivePaid = Money.paise(
        paidAmount.paise.clamp(0, roundedGrand.paise),
      );
      final status = invoiceType.isNonPostingDoc
          ? InvoiceStatus.sent
          : (effectivePaid.paise >= roundedGrand.paise && roundedGrand.isPositive
              ? InvoiceStatus.paid
              : (effectivePaid.isPositive
                  ? InvoiceStatus.partlyPaid
                  : InvoiceStatus.sent));

      final posState = findIndianStateByCode(placeOfSupplyCode);
      final isUt = posState?.usesUtgst ?? false;
      final ledgerEntryId = invoiceType.isNonPostingDoc ? null : _uuid.v4();

      db.execute(
        '''
        INSERT INTO invoices (
          id, invoice_no, doc_type, status, source_doc_id, party_id,
          invoice_date, due_date, fy_label, place_of_supply_code,
          gst_applied, is_interstate, is_union_territory, is_reverse_charge,
          is_composition, is_export_lut, is_tax_inclusive,
          subtotal_paise, discount_paise, extra_charges_paise, extra_charges_tax_paise,
          taxable_paise, cgst_paise, sgst_paise, igst_paise, cess_paise,
          round_off_paise, grand_total_paise, paid_paise, payment_mode, account_id,
          irn, ack_no, eway_bill_no, einvoice_qr, vehicle_no, lr_no, transporter_name,
          notes, ledger_entry_id, version, created_at, updated_at
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 1, ?, ?);
        ''',
        [
          invoiceId, invoiceNo, invoiceType.value, status.value, sourceDocId, partyId,
          invoiceDate.toIso8601String(), dueDate?.toIso8601String(), fy, placeOfSupplyCode,
          gstApplied ? 1 : 0, isInterstate ? 1 : 0, isUt ? 1 : 0, isReverseCharge ? 1 : 0,
          isComposition ? 1 : 0, isExportLut ? 1 : 0, isTaxInclusive ? 1 : 0,
          subtotalPaise, extraDiscount.paise, extraCharges.paise, extraChargesTax.paise,
          taxablePaise, cgstPaise, sgstPaise, igstPaise, cessPaise,
          roundOff.paise, roundedGrand.paise, effectivePaid.paise, paymentMode.value, accountId,
          irn.trim(), ackNo.trim(), ewayBillNo.trim(), einvoiceQr.trim(),
          vehicleNo.trim(), lrNo.trim(), transporterName.trim(),
          notes.trim(), ledgerEntryId, nowIso, nowIso,
        ],
      );

      for (var i = 0; i < items.length; i++) {
        final it = items[i];
        db.execute(
          '''
          INSERT INTO invoice_items (
            id, invoice_id, sort_order, item_id, item_name, hsn_sac,
            quantity_milli, unit, unit_price_paise, discount_bps, discount_flat_paise,
            gst_rate_bps, cess_rate_bps, taxable_paise, cgst_paise, sgst_paise,
            igst_paise, cess_paise, line_total_paise
          ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
          ''',
          [
            it.id.isEmpty ? _uuid.v4() : it.id,
            invoiceId, i, it.itemId, it.itemName.trim(), it.hsnSac.trim(),
            it.quantity.milli, it.unit, it.unitPrice.paise,
            it.discountRate.bps, it.discountFlat.paise,
            it.gstRate.bps, it.cessRate.bps,
            it.taxableValue.paise, it.cgstAmount.paise, it.sgstAmount.paise,
            it.igstAmount.paise, it.cessAmount.paise, it.lineTotal.paise,
          ],
        );
      }

      if (!invoiceType.isNonPostingDoc && ledgerEntryId != null) {
        final isSaleSide = invoiceType == VoucherType.saleInvoice ||
            invoiceType == VoucherType.purchaseReturn;
        final itemSummary = items.length == 1
            ? items.first.itemName
            : '${items.first.itemName} + ${items.length - 1} more';
        final seq = _nextEntrySeq();

        db.execute(
          '''
          INSERT INTO vouchers (
            id, entry_seq, idempotency_key, voucher_no, voucher_type, fy_label,
            entry_date, due_date, party_id, account_id,
            debit_paise, credit_paise, amount_paise,
            taxable_paise, cgst_paise, sgst_paise, igst_paise, cess_paise,
            is_interstate, gst_applied, payment_mode, reference_no,
            category, narration, invoice_id, status, version,
            created_by_profile_id, created_at, updated_at
          ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, NULL, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 'active', 1, ?, ?, ?);
          ''',
          [
            ledgerEntryId, seq, idempotencyKey, invoiceNo, invoiceType.value, fy,
            invoiceDate.toIso8601String(), dueDate?.toIso8601String(), partyId,
            isSaleSide ? roundedGrand.paise : 0,
            isSaleSide ? 0 : roundedGrand.paise,
            roundedGrand.paise,
            taxablePaise, cgstPaise, sgstPaise, igstPaise, cessPaise,
            isInterstate ? 1 : 0, gstApplied ? 1 : 0,
            PaymentMode.credit.value, invoiceNo,
            isSaleSide ? 'Sales & Services' : 'Goods & Inventory',
            notes.trim().isNotEmpty ? notes.trim() : itemSummary,
            invoiceId, _activeProfileId, nowIso, nowIso,
          ],
        );

        _postStandardVoucherJournal(
          voucherId: ledgerEntryId,
          voucherType: invoiceType,
          partyId: partyId,
          accountId: null,
          toAccountId: null,
          gross: roundedGrand,
          taxable: Money.paise(taxablePaise),
          cgst: Money.paise(cgstPaise),
          sgst: Money.paise(sgstPaise),
          igst: Money.paise(igstPaise),
          cess: Money.paise(cessPaise),
          roundOff: roundOff,
          category: isSaleSide ? 'Sales & Services' : 'Goods & Inventory',
          isDebit: isSaleSide,
        );

        if (effectivePaid.isPositive) {
          final payType = isSaleSide ? VoucherType.youGot : VoucherType.youGave;
          final payNo = _nextVoucherNumber(payType, invoiceDate);
          final resolvedMode =
              paymentMode == PaymentMode.credit ? PaymentMode.cash : paymentMode;
          String? payAcctId = accountId;
          if (payAcctId == null) {
            final accts = getPaymentAccounts();
            if (accts.isNotEmpty) {
              payAcctId = accts
                  .firstWhere(
                    (a) => resolvedMode == PaymentMode.cash
                        ? a.accountType == AccountType.cash
                        : a.accountType != AccountType.cash,
                    orElse: () => accts.first,
                  )
                  .id;
            }
          }
          final payVid = _uuid.v4();
          final paySeq = _nextEntrySeq();
          db.execute(
            '''
            INSERT INTO vouchers (
              id, entry_seq, voucher_no, voucher_type, fy_label, entry_date,
              party_id, account_id, debit_paise, credit_paise, amount_paise,
              payment_mode, reference_no, category, narration, invoice_id,
              status, version, created_by_profile_id, created_at, updated_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 'active', 1, ?, ?, ?);
            ''',
            [
              payVid, paySeq, payNo, payType.value, fy, invoiceDate.toIso8601String(),
              partyId, payAcctId,
              isSaleSide ? 0 : effectivePaid.paise,
              isSaleSide ? effectivePaid.paise : 0,
              effectivePaid.paise,
              resolvedMode.value, invoiceNo,
              isSaleSide ? 'Customer Settlement' : 'Supplier Payment',
              'Payment against $invoiceNo',
              invoiceId, _activeProfileId, nowIso, nowIso,
            ],
          );
          _postStandardVoucherJournal(
            voucherId: payVid,
            voucherType: payType,
            partyId: partyId,
            accountId: payAcctId,
            toAccountId: null,
            gross: effectivePaid,
            taxable: effectivePaid,
            cgst: Money.zero,
            sgst: Money.zero,
            igst: Money.zero,
            cess: Money.zero,
            roundOff: Money.zero,
            category: isSaleSide ? 'Customer Settlement' : 'Supplier Payment',
            isDebit: !isSaleSide,
          );
        }
      }

      recordAuditEvent(
        eventType: 'INVOICE_CREATED',
        summary: '${invoiceType.label} $invoiceNo · ${roundedGrand.format(symbol: profile.currencySymbol)} (${gstApplied ? "GST" : "Non-GST"})',
        entityType: 'invoice',
        entityId: invoiceId,
      );
      return invoiceId;
    });
  }

  /// Cancels an invoice while PERMANENTLY retaining its invoice number (§3.5).
  void cancelInvoice(String invoiceId, {required String reason}) {
    _runInTransaction(() {
      final inv = getInvoiceById(invoiceId);
      if (inv == null) return;
      _assertDateNotLocked(inv.invoiceDate);
      final nowIso = DateTime.now().toIso8601String();
      db.execute(
        '''
        UPDATE invoices SET status = 'cancelled', cancel_reason = ?, updated_at = ?
        WHERE id = ?;
        ''',
        [reason.trim(), nowIso, invoiceId],
      );
      db.execute(
        '''
        UPDATE vouchers SET status = 'cancelled', updated_at = ?
        WHERE invoice_id = ?;
        ''',
        [nowIso, invoiceId],
      );
      recordAuditEvent(
        eventType: 'INVOICE_CANCELLED',
        summary: 'Cancelled ${inv.invoiceNo} (number retained): ${reason.trim()}',
        entityType: 'invoice',
        entityId: invoiceId,
      );
    });
  }

  Invoice? getInvoiceById(String invoiceId) {
    final rows = db.select(
      '''
      SELECT i.*, p.name AS party_name, p.gstin AS party_gstin
      FROM invoices i
      LEFT JOIN parties p ON p.id = i.party_id
      WHERE i.id = ?;
      ''',
      [invoiceId],
    );
    if (rows.isEmpty) return null;
    final itemRows = db.select(
      'SELECT * FROM invoice_items WHERE invoice_id = ? ORDER BY sort_order ASC;',
      [invoiceId],
    );
    return Invoice.fromRow(
      rows.first,
      items: itemRows.map(InvoiceLineItem.fromRow).toList(),
    );
  }

  List<Invoice> getInvoices({String? partyId, int? limit}) {
    final where = partyId != null
        ? 'WHERE i.party_id = ? AND i.deleted_at IS NULL'
        : 'WHERE i.deleted_at IS NULL';
    final limitSql = limit != null ? 'LIMIT $limit' : '';
    final rows = db.select(
      '''
      SELECT i.*, p.name AS party_name, p.gstin AS party_gstin
      FROM invoices i
      LEFT JOIN parties p ON p.id = i.party_id
      $where
      ORDER BY i.invoice_date DESC, i.created_at DESC
      $limitSql;
      ''',
      partyId != null ? [partyId] : [],
    );
    return rows.map((r) {
      final invId = r['id'] as String;
      final itemRows = db.select(
        'SELECT * FROM invoice_items WHERE invoice_id = ? ORDER BY sort_order ASC;',
        [invId],
      );
      return Invoice.fromRow(
        r,
        items: itemRows.map(InvoiceLineItem.fromRow).toList(),
      );
    }).toList();
  }

  // ---------------------------------------------------------------------------
  // Financial Statements & Analytics (Derived Strictly from `journal_lines`)
  // ---------------------------------------------------------------------------

  DashboardStats getDashboardStats() {
    final parties = getPartySummaries();
    var totalRec = 0;
    var totalPay = 0;
    var recCount = 0;
    var payCount = 0;
    final overdue = <PartySummary>[];

    for (final p in parties) {
      if (p.isReceivable) {
        totalRec += p.netBalance.paise;
        recCount++;
        if (p.hasOverdue || p.isOverCreditLimit) overdue.add(p);
      } else if (p.isPayable) {
        totalPay += p.netBalance.abs().paise;
        payCount++;
      }
    }

    final accounts = getPaymentAccounts();
    final totalCashAndBank = accounts.fold<int>(0, (s, a) => s + a.currentBalance.paise);

    final now = DateTime.now();
    final todayStart = DateTime(now.year, now.month, now.day).toIso8601String();
    final todayEnd = DateTime(now.year, now.month, now.day, 23, 59, 59).toIso8601String();
    final monthStart = DateTime(now.year, now.month, 1).toIso8601String();
    final monthEnd = DateTime(now.year, now.month + 1, 0, 23, 59, 59).toIso8601String();

    final monthRow = db.select(
      '''
      SELECT
        COALESCE(SUM(CASE WHEN voucher_type IN ('you_got', 'cash_in') THEN amount_paise ELSE 0 END), 0) AS inflow,
        COALESCE(SUM(CASE WHEN voucher_type IN ('you_gave', 'cash_out') THEN amount_paise ELSE 0 END), 0) AS outflow,
        COALESCE(SUM(CASE WHEN voucher_type = 'sale_invoice' THEN amount_paise ELSE 0 END), 0) AS sales,
        COALESCE(SUM(CASE WHEN voucher_type = 'purchase_bill' THEN amount_paise ELSE 0 END), 0) AS purchases,
        COALESCE(SUM(CASE WHEN voucher_type = 'sale_invoice' AND gst_applied = 1 THEN cgst_paise + sgst_paise + igst_paise + cess_paise ELSE 0 END), 0) AS out_gst,
        COALESCE(SUM(CASE WHEN voucher_type = 'purchase_bill' AND gst_applied = 1 THEN cgst_paise + sgst_paise + igst_paise + cess_paise ELSE 0 END), 0) AS in_gst
      FROM vouchers
      WHERE deleted_at IS NULL AND status != 'cancelled' AND entry_date >= ? AND entry_date <= ?;
      ''',
      [monthStart, monthEnd],
    ).first;

    final todayRow = db.select(
      '''
      SELECT
        COALESCE(SUM(CASE WHEN voucher_type = 'sale_invoice' THEN amount_paise ELSE 0 END), 0) AS sales,
        COALESCE(SUM(CASE WHEN voucher_type IN ('you_got', 'cash_in') THEN amount_paise ELSE 0 END), 0) AS collections,
        COALESCE(SUM(CASE WHEN voucher_type = 'cash_out' THEN amount_paise ELSE 0 END), 0) AS expenses
      FROM vouchers
      WHERE deleted_at IS NULL AND status != 'cancelled' AND entry_date >= ? AND entry_date <= ?;
      ''',
      [todayStart, todayEnd],
    ).first;

    final history = <MonthlyCashflowPoint>[];
    final monthFmt = DateFormat('MMM');
    for (var i = 5; i >= 0; i--) {
      final mDate = DateTime(now.year, now.month - i, 1);
      final mStart = DateTime(mDate.year, mDate.month, 1).toIso8601String();
      final mEnd = DateTime(mDate.year, mDate.month + 1, 0, 23, 59, 59).toIso8601String();
      final r = db.select(
        '''
        SELECT
          COALESCE(SUM(CASE WHEN voucher_type IN ('you_got', 'cash_in') THEN amount_paise ELSE 0 END), 0) AS inflow,
          COALESCE(SUM(CASE WHEN voucher_type IN ('you_gave', 'cash_out') THEN amount_paise ELSE 0 END), 0) AS outflow
        FROM vouchers
        WHERE deleted_at IS NULL AND status != 'cancelled' AND entry_date >= ? AND entry_date <= ?;
        ''',
        [mStart, mEnd],
      ).first;
      history.add(
        MonthlyCashflowPoint(
          monthLabel: monthFmt.format(mDate),
          year: mDate.year,
          month: mDate.month,
          inflow: Money.paise(((r['inflow'] as num?) ?? 0).toInt()),
          outflow: Money.paise(((r['outflow'] as num?) ?? 0).toInt()),
        ),
      );
    }

    overdue.sort((a, b) => b.netBalance.compareTo(a.netBalance));

    return DashboardStats(
      totalReceivable: Money.paise(totalRec),
      totalPayable: Money.paise(totalPay),
      receivablePartyCount: recCount,
      payablePartyCount: payCount,
      totalPartyCount: parties.length,
      totalCashAndBank: Money.paise(totalCashAndBank),
      monthInflow: Money.paise(((monthRow['inflow'] as num?) ?? 0).toInt()),
      monthOutflow: Money.paise(((monthRow['outflow'] as num?) ?? 0).toInt()),
      monthSales: Money.paise(((monthRow['sales'] as num?) ?? 0).toInt()),
      monthPurchases: Money.paise(((monthRow['purchases'] as num?) ?? 0).toInt()),
      todaySales: Money.paise(((todayRow['sales'] as num?) ?? 0).toInt()),
      todayCollections: Money.paise(((todayRow['collections'] as num?) ?? 0).toInt()),
      todayExpenses: Money.paise(((todayRow['expenses'] as num?) ?? 0).toInt()),
      outputGstThisMonth: Money.paise(((monthRow['out_gst'] as num?) ?? 0).toInt()),
      inputGstThisMonth: Money.paise(((monthRow['in_gst'] as num?) ?? 0).toInt()),
      cashflowHistory: history,
      overdueParties: overdue.take(6).toList(),
    );
  }

  /// Aging Report with 0–30 / 31–60 / 61–90 / 90+ buckets (§4 Phase 5).
  List<AgingRow> getAgingReport({required bool receivables}) {
    final summaries = getPartySummaries().where(
      (s) => receivables ? s.isReceivable : s.isPayable,
    );
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final rows = <AgingRow>[];

    for (final s in summaries) {
      var remaining = s.netBalance.abs().paise;
      final entries = getEntries(partyId: s.party.id);
      var current = 0;
      var d1To30 = 0;
      var d31To60 = 0;
      var d61To90 = 0;
      var d90Plus = 0;
      var maxOverdue = 0;

      for (final e in entries) {
        if (remaining <= 0) break;
        final matchesSide = receivables ? e.isDebit : e.isCredit;
        if (!matchesSide) continue;
        final chunk = e.amount.paise > remaining ? remaining : e.amount.paise;
        remaining -= chunk;
        final refDate = e.dueDate ?? e.entryDate;
        final age = today
            .difference(DateTime(refDate.year, refDate.month, refDate.day))
            .inDays;
        if (age > maxOverdue) maxOverdue = age;
        if (age <= 0) {
          current += chunk;
        } else if (age <= 30) {
          d1To30 += chunk;
        } else if (age <= 60) {
          d31To60 += chunk;
        } else if (age <= 90) {
          d61To90 += chunk;
        } else {
          d90Plus += chunk;
        }
      }
      if (remaining > 0) current += remaining;

      rows.add(
        AgingRow(
          partySummary: s,
          currentAmount: Money.paise(current),
          days1To30: Money.paise(d1To30),
          days31To60: Money.paise(d31To60),
          days61To90: Money.paise(d61To90),
          days90Plus: Money.paise(d90Plus),
          maxOverdueDays: maxOverdue,
        ),
      );
    }

    rows.sort((a, b) => b.partySummary.netBalance.abs().compareTo(
          a.partySummary.netBalance.abs(),
        ));
    return rows;
  }

  /// Pure Double-Entry Trial Balance derived STRICTLY from `journal_lines` (ZERO synthetic plugs §3.7!).
  TrialBalanceReport getTrialBalance({DateTime? asOfDate}) {
    final dateClause = asOfDate != null ? 'AND v.entry_date <= ?' : '';
    final args = asOfDate != null
        ? [DateTime(asOfDate.year, asOfDate.month, asOfDate.day, 23, 59, 59).toIso8601String()]
        : <Object?>[];

    final sqlRows = db.select(
      '''
      SELECT
        a.code,
        a.name,
        a.account_group,
        a.sub_group,
        COALESCE(SUM(j.debit_paise), 0) AS sum_dr,
        COALESCE(SUM(j.credit_paise), 0) AS sum_cr
      FROM accounts a
      INNER JOIN journal_lines j ON j.account_id = a.id
      INNER JOIN vouchers v ON v.id = j.voucher_id
      WHERE v.deleted_at IS NULL AND v.status != 'cancelled' $dateClause
      GROUP BY a.id
      ORDER BY a.code ASC;
      ''',
      args,
    );

    final rows = <TrialBalanceRow>[];
    var totalDr = 0;
    var totalCr = 0;

    for (final r in sqlRows) {
      final dr = ((r['sum_dr'] as num?) ?? 0).toInt();
      final cr = ((r['sum_cr'] as num?) ?? 0).toInt();
      final net = dr - cr;
      if (net == 0) continue;
      final dVal = net > 0 ? net : 0;
      final cVal = net < 0 ? -net : 0;
      totalDr += dVal;
      totalCr += cVal;
      rows.add(
        TrialBalanceRow(
          accountCode: (r['code'] as String?) ?? '',
          accountName: r['name'] as String,
          groupName: (r['sub_group'] as String?)?.isNotEmpty == true
              ? r['sub_group'] as String
              : r['account_group'] as String,
          debit: Money.paise(dVal),
          credit: Money.paise(cVal),
        ),
      );
    }

    return TrialBalanceReport(
      rows: rows,
      totalDebit: Money.paise(totalDr),
      totalCredit: Money.paise(totalCr),
    );
  }

  /// Profit & Loss derived directly from Income & Expense accounts in `journal_lines`.
  ProfitAndLossReport getProfitAndLoss({DateTime? startDate, DateTime? endDate}) {
    final clauses = <String>["v.deleted_at IS NULL", "v.status != 'cancelled'"];
    final args = <Object?>[];
    if (startDate != null) {
      clauses.add('v.entry_date >= ?');
      args.add(DateTime(startDate.year, startDate.month, startDate.day).toIso8601String());
    }
    if (endDate != null) {
      clauses.add('v.entry_date <= ?');
      args.add(DateTime(endDate.year, endDate.month, endDate.day, 23, 59, 59).toIso8601String());
    }

    final rows = db.select(
      '''
      SELECT
        a.code,
        a.name,
        a.account_group,
        COALESCE(SUM(j.debit_paise), 0) AS dr,
        COALESCE(SUM(j.credit_paise), 0) AS cr
      FROM journal_lines j
      INNER JOIN accounts a ON a.id = j.account_id
      INNER JOIN vouchers v ON v.id = j.voucher_id
      WHERE ${clauses.join(' AND ')} AND a.account_group IN ('Income', 'Expenses')
      GROUP BY a.id;
      ''',
      args,
    );

    var sales = 0;
    var otherIncome = 0;
    var purchases = 0;
    var opExpenses = 0;
    final expCat = <String, Money>{};
    final incCat = <String, Money>{};

    for (final r in rows) {
      final code = r['code'] as String;
      final name = r['name'] as String;
      final group = r['account_group'] as String;
      final dr = ((r['dr'] as num?) ?? 0).toInt();
      final cr = ((r['cr'] as num?) ?? 0).toInt();

      if (group == 'Income') {
        final net = cr - dr;
        if (code == SystemAccountCodes.sales || code == SystemAccountCodes.salesReturn) {
          sales += net;
        } else {
          otherIncome += net;
        }
        if (net != 0) incCat[name] = Money.paise(net);
      } else {
        final net = dr - cr;
        if (code == SystemAccountCodes.purchases || code == SystemAccountCodes.purchaseReturn) {
          purchases += net;
        } else {
          opExpenses += net;
        }
        if (net != 0) expCat[name] = Money.paise(net);
      }
    }

    return ProfitAndLossReport(
      totalSales: Money.paise(sales),
      otherIncome: Money.paise(otherIncome),
      totalPurchases: Money.paise(purchases),
      operatingExpenses: Money.paise(opExpenses),
      expenseByCategory: expCat,
      incomeByCategory: incCat,
    );
  }

  /// Real Balance Sheet derived strictly from Assets, Liabilities, Equity + Net Profit (§3.7).
  BalanceSheetReport getBalanceSheet({DateTime? asOfDate}) {
    final tb = getTrialBalance(asOfDate: asOfDate);
    final pnl = getProfitAndLoss(endDate: asOfDate);

    final acctMeta = <String, (String group, String sub)>{};
    for (final r in db.select('SELECT code, account_group, sub_group FROM accounts;')) {
      acctMeta[r['code'] as String] = (r['account_group'] as String, r['sub_group'] as String);
    }

    final assets = <BalanceSheetRow>[];
    final liabilities = <BalanceSheetRow>[];
    final equity = <BalanceSheetRow>[];
    var totalAssets = 0;
    var totalLiabEq = 0;

    for (final row in tb.rows) {
      final meta = acctMeta[row.accountCode];
      if (meta == null) continue;
      final group = meta.$1;
      if (group == 'Assets') {
        final net = row.debit.paise - row.credit.paise;
        totalAssets += net;
        assets.add(BalanceSheetRow(name: row.accountName, subGroup: meta.$2, amount: Money.paise(net)));
      } else if (group == 'Liabilities') {
        final net = row.credit.paise - row.debit.paise;
        totalLiabEq += net;
        liabilities.add(BalanceSheetRow(name: row.accountName, subGroup: meta.$2, amount: Money.paise(net)));
      } else if (group == 'Equity') {
        final net = row.credit.paise - row.debit.paise;
        totalLiabEq += net;
        equity.add(BalanceSheetRow(name: row.accountName, subGroup: meta.$2, amount: Money.paise(net)));
      }
    }

    totalLiabEq += pnl.netProfit.paise;

    return BalanceSheetReport(
      assets: assets,
      liabilities: liabilities,
      equity: equity,
      netProfitOrLoss: pnl.netProfit,
      totalAssets: Money.paise(totalAssets),
      totalLiabilitiesAndEquity: Money.paise(totalLiabEq),
    );
  }

  GstSummaryReport getGstSummary({DateTime? startDate, DateTime? endDate}) {
    final clauses = <String>[
      'i.gst_applied = 1',
      'i.deleted_at IS NULL',
      "i.status != 'cancelled'",
    ];
    final args = <Object?>[];
    if (startDate != null) {
      clauses.add('i.invoice_date >= ?');
      args.add(DateTime(startDate.year, startDate.month, startDate.day).toIso8601String());
    }
    if (endDate != null) {
      clauses.add('i.invoice_date <= ?');
      args.add(DateTime(endDate.year, endDate.month, endDate.day, 23, 59, 59).toIso8601String());
    }
    final where = 'WHERE ${clauses.join(' AND ')}';

    final invRows = db.select(
      '''
      SELECT i.*, COALESCE(p.gstin, '') AS party_gstin
      FROM invoices i
      LEFT JOIN parties p ON p.id = i.party_id
      $where;
      ''',
      args,
    );

    var outTax = 0, outC = 0, outS = 0, outI = 0, outCess = 0;
    var b2bTax = 0, b2cTax = 0, outCount = 0;
    var inTax = 0, inC = 0, inS = 0, inI = 0, inCess = 0, inCount = 0;

    for (final r in invRows) {
      final type = r['doc_type'] as String;
      final taxable = ((r['taxable_paise'] as num?) ?? 0).toInt();
      final cgst = ((r['cgst_paise'] as num?) ?? 0).toInt();
      final sgst = ((r['sgst_paise'] as num?) ?? 0).toInt();
      final igst = ((r['igst_paise'] as num?) ?? 0).toInt();
      final cess = ((r['cess_paise'] as num?) ?? 0).toInt();
      final gstin = ((r['party_gstin'] as String?) ?? '').trim();

      if (type == VoucherType.saleInvoice.value) {
        outCount++;
        outTax += taxable;
        outC += cgst;
        outS += sgst;
        outI += igst;
        outCess += cess;
        if (gstin.isNotEmpty) {
          b2bTax += taxable;
        } else {
          b2cTax += taxable;
        }
      } else if (type == VoucherType.purchaseBill.value) {
        inCount++;
        inTax += taxable;
        inC += cgst;
        inS += sgst;
        inI += igst;
        inCess += cess;
      }
    }

    final itemRows = db.select(
      '''
      SELECT it.*, i.doc_type
      FROM invoice_items it
      INNER JOIN invoices i ON i.id = it.invoice_id
      $where;
      ''',
      args,
    );

    final outBuckets = <int, List<int>>{};
    final inBuckets = <int, List<int>>{};
    final hsnMap = <String, List<dynamic>>{};

    for (final r in itemRows) {
      final type = r['doc_type'] as String;
      final rateBps = ((r['gst_rate_bps'] as num?) ?? 0).toInt();
      final taxVal = ((r['taxable_paise'] as num?) ?? 0).toInt();
      final cgst = ((r['cgst_paise'] as num?) ?? 0).toInt();
      final sgst = ((r['sgst_paise'] as num?) ?? 0).toInt();
      final igst = ((r['igst_paise'] as num?) ?? 0).toInt();
      final cess = ((r['cess_paise'] as num?) ?? 0).toInt();

      final target = type == VoucherType.saleInvoice.value ? outBuckets : inBuckets;
      final acc = target.putIfAbsent(rateBps, () => [0, 0, 0, 0, 0, 0]);
      acc[0] += taxVal;
      acc[1] += cgst;
      acc[2] += sgst;
      acc[3] += igst;
      acc[4] += cess;
      acc[5] += 1;

      if (type == VoucherType.saleInvoice.value) {
        final hsn = ((r['hsn_sac'] as String?) ?? '').trim();
        final key = hsn.isEmpty ? 'UNSPECIFIED' : hsn;
        final unit = (r['unit'] as String?) ?? 'PCS';
        final qtyMilli = ((r['quantity_milli'] as num?) ?? 0).toInt();
        final h = hsnMap.putIfAbsent(key, () => [0, unit, 0, 0, 0, 0, 0]);
        h[0] = (h[0] as int) + qtyMilli;
        h[2] = (h[2] as int) + taxVal;
        h[3] = (h[3] as int) + cgst;
        h[4] = (h[4] as int) + sgst;
        h[5] = (h[5] as int) + igst;
        h[6] = (h[6] as int) + cess;
      }
    }

    List<GstRateBucket> mapBuckets(Map<int, List<int>> m) {
      final keys = m.keys.toList()..sort();
      return keys.map((bps) {
        final v = m[bps]!;
        return GstRateBucket(
          rate: RateBps(bps),
          taxableValue: Money.paise(v[0]),
          cgst: Money.paise(v[1]),
          sgst: Money.paise(v[2]),
          igst: Money.paise(v[3]),
          cess: Money.paise(v[4]),
          invoiceCount: v[5],
        );
      }).toList();
    }

    final hsnRows = hsnMap.entries.map((e) {
      final v = e.value;
      return HsnSummaryRow(
        hsnSac: e.key,
        quantity: QtyMilli(v[0] as int),
        unit: v[1] as String,
        taxableValue: Money.paise(v[2] as int),
        cgst: Money.paise(v[3] as int),
        sgst: Money.paise(v[4] as int),
        igst: Money.paise(v[5] as int),
        cess: Money.paise(v[6] as int),
      );
    }).toList()
      ..sort((a, b) => b.taxableValue.compareTo(a.taxableValue));

    return GstSummaryReport(
      outwardTaxable: Money.paise(outTax),
      outwardCgst: Money.paise(outC),
      outwardSgst: Money.paise(outS),
      outwardIgst: Money.paise(outI),
      outwardCess: Money.paise(outCess),
      b2bTaxable: Money.paise(b2bTax),
      b2cTaxable: Money.paise(b2cTax),
      outwardInvoiceCount: outCount,
      inwardTaxable: Money.paise(inTax),
      inwardCgst: Money.paise(inC),
      inwardSgst: Money.paise(inS),
      inwardIgst: Money.paise(inI),
      inwardCess: Money.paise(inCess),
      inwardInvoiceCount: inCount,
      outwardRateBuckets: mapBuckets(outBuckets),
      inwardRateBuckets: mapBuckets(inBuckets),
      hsnRows: hsnRows,
    );
  }

  // ---------------------------------------------------------------------------
  // Counts & Full Audit Trail
  // ---------------------------------------------------------------------------

  Map<String, int> getVaultCounts() {
    final p = ((db.select('SELECT COUNT(*) AS c FROM parties WHERE is_archived = 0;').first['c'] as num)).toInt();
    final e = ((db.select("SELECT COUNT(*) AS c FROM vouchers WHERE deleted_at IS NULL AND voucher_type != 'opening';").first['c'] as num)).toInt();
    final i = ((db.select('SELECT COUNT(*) AS c FROM invoices WHERE deleted_at IS NULL;').first['c'] as num)).toInt();
    final a = ((db.select('SELECT COUNT(*) AS c FROM accounts WHERE payment_account_type IS NOT NULL AND is_archived = 0;').first['c'] as num)).toInt();
    final bin = ((db.select('SELECT COUNT(*) AS c FROM vouchers WHERE deleted_at IS NOT NULL;').first['c'] as num)).toInt();
    return {'parties': p, 'entries': e, 'invoices': i, 'accounts': a, 'recycleBin': bin};
  }

  void recordAuditEvent({
    required String eventType,
    required String summary,
    String? entityType,
    String? entityId,
    Map<String, dynamic>? oldValues,
    Map<String, dynamic>? newValues,
  }) {
    db.execute(
      '''
      INSERT INTO audit_logs (
        id, event_type, summary, entity_type, entity_id,
        profile_id, profile_name, old_values_json, new_values_json, created_at
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
      ''',
      [
        _uuid.v4(),
        eventType,
        summary,
        entityType,
        entityId,
        _activeProfileId,
        _activeProfileName,
        oldValues != null ? jsonEncode(oldValues) : null,
        newValues != null ? jsonEncode(newValues) : null,
        DateTime.now().toIso8601String(),
      ],
    );
  }

  List<AuditLogEntry> getAuditLogs({int limit = 100}) {
    final rows = db.select(
      'SELECT * FROM audit_logs ORDER BY created_at DESC LIMIT ?;',
      [limit],
    );
    return rows.map(AuditLogEntry.fromRow).toList();
  }
}
