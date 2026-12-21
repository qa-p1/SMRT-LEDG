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
import 'access_control.dart';
import 'schema.dart';

/// Thrown when an operation violates financial immutability (e.g. hard-deleting a party with history).
class FinancialIntegrityException implements Exception {
  final String message;
  const FinancialIntegrityException(this.message);
  @override
  String toString() => message;
}

/// Thrown when the profile in use may not do or see something.
class PermissionDeniedException extends FinancialIntegrityException {
  const PermissionDeniedException(super.message);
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

  void clearActiveProfile() {
    _activeProfileId = null;
    _activeProfileName = 'Nobody chosen yet';
  }

  /// Signs in the only owner of a file that has no PIN and no other profiles. Anything else means
  /// someone has to say who they are first, so nobody is signed in.
  void _hydrateDefaultProfile() {
    final List<VaultProfile> profiles;
    try {
      profiles = getProfiles();
    } catch (_) {
      return; // Schema not initialized yet (brand-new vault)
    }
    if (profiles.isEmpty) return;
    if (profiles.length == 1 && profiles.single.isOwner && !profiles.single.hasPin) {
      setActiveProfile(profiles.single);
    } else {
      _activeProfileName = 'Nobody chosen yet';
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
    LedgerSchema.createLatest(db);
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
  ///
  /// [tenders] (same length as [lines]) records how each cash/bank leg of a split payment was paid,
  /// so the split can be shown and edited later.
  void _postBalancedJournalLines(
    String voucherId,
    List<({String accountId, String? partyId, int debitPaise, int creditPaise, String narration})> lines, {
    List<({PaymentMode mode, String referenceNo})?>? tenders,
  }) {
    assert(tenders == null || tenders.length == lines.length);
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
      final tender = tenders?[lines.indexOf(l)];
      db.execute(
        '''
        INSERT INTO journal_lines (
          id, voucher_id, account_id, party_id, debit_paise, credit_paise, narration,
          payment_mode, reference_no
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?);
        ''',
        [
          _uuid.v4(), voucherId, l.accountId, l.partyId, l.debitPaise, l.creditPaise, l.narration,
          tender?.mode.value, tender?.referenceNo ?? '',
        ],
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
    var seq = rows.isEmpty ? 1 : (rows.first['next_seq'] as num).toInt();

    // A number typed by hand, or carried over from another file, may already hold the next slot.
    String number;
    while (true) {
      number = _formatVoucherNumber(prefix, fyTag, seq);
      final taken = db.select(
        'SELECT 1 FROM vouchers WHERE voucher_type = ?1 AND voucher_no = ?2 '
        'UNION ALL SELECT 1 FROM invoices WHERE doc_type = ?1 AND invoice_no = ?2 LIMIT 1;',
        [type.value, number],
      );
      if (taken.isEmpty) break;
      seq++;
    }

    if (rows.isEmpty) {
      db.execute(
        '''
        INSERT INTO voucher_series (id, voucher_type, fy_label, prefix, next_seq)
        VALUES (?, ?, ?, ?, ?);
        ''',
        [_uuid.v4(), type.value, seriesKeyFy, prefix, seq + 1],
      );
    } else {
      db.execute(
        'UPDATE voucher_series SET next_seq = ? WHERE id = ?;',
        [seq + 1, rows.first['id']],
      );
    }
    return number;
  }

  /// Builds a number of at most 16 characters (GST rule), e.g. INV/26-27/0001.
  static String _formatVoucherNumber(String prefix, String fyTag, int seq) {
    final seqStr = seq.toString().padLeft(4, '0');
    final safePrefix = prefix.length > 4 ? prefix.substring(0, 4) : prefix;
    final full = '$safePrefix/$fyTag/$seqStr';
    if (full.length <= kMaxGstVoucherNoLength) return full;
    final compact = '$safePrefix/${fyTag.replaceAll('-', '')}/$seqStr';
    if (compact.length <= kMaxGstVoucherNoLength) return compact;
    // Drop the prefix before ever cutting digits off the number itself.
    return '${fyTag.replaceAll('-', '')}/$seqStr';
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

  /// Locks the books up to and including [lockDate]. The lock only ever moves forward here, because
  /// moving it back would open a filed period without the owner or a reason.
  void lockPeriodUntil(DateTime lockDate, {String reason = 'GST/Period filing lock'}) {
    final day = DateTime(lockDate.year, lockDate.month, lockDate.day);
    final current = getBusinessProfile().periodLockedUntil;
    if (current != null && day.isBefore(DateTime(current.year, current.month, current.day))) {
      throw FinancialIntegrityException(
        'Books are already locked up to ${DateHelpers.shortDate.format(current)}. An owner must unlock them first to open an earlier date.',
      );
    }
    db.execute(
      'UPDATE business_profile SET period_locked_until = ?, updated_at = ? WHERE id = 1;',
      [day.toIso8601String(), DateTime.now().toIso8601String()],
    );
    recordAuditEvent(
      eventType: 'PERIOD_LOCKED',
      summary: 'Locked accounting period up to ${DateHelpers.shortDate.format(day)} ($reason)',
      oldValues: {'periodLockedUntil': current?.toIso8601String()},
      newValues: {'periodLockedUntil': day.toIso8601String(), 'reason': reason},
    );
  }

  void unlockPeriod({required String reason, required VaultProfile actor}) {
    if (!actor.isOwner) {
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
      final lockedUntil = profile.periodLockedUntil;
      final currentFyStart = DateHelpers.financialYearBounds(
        profile.financialYear,
        startMonth: profile.fyStartMonth,
      ).$1;
      db.execute(
        '''
        UPDATE business_profile SET financial_year = ?, period_locked_until = ?, updated_at = ?
        WHERE id = 1;
        ''',
        [
          // Closing an old year late must not move the books back to it, nor loosen a later lock.
          nextDay.isAfter(currentFyStart) ? nextFy : profile.financialYear,
          (lockedUntil != null && lockedUntil.isAfter(bounds.$2) ? lockedUntil : bounds.$2)
              .toIso8601String(),
          nowIso,
        ],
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

  static const _kPinPattern = r'^\d{4,8}$';

  static void _checkPin(String pin) {
    if (!RegExp(_kPinPattern).hasMatch(pin)) {
      throw const FinancialIntegrityException('A PIN must be 4 to 8 digits.');
    }
  }

  /// Rules that must hold after any change to profiles.
  void _assertProfileRules() {
    final all = getProfiles();
    final owners = all.where((p) => p.isOwner).toList();
    if (owners.isEmpty) {
      throw const FinancialIntegrityException(
        'The file must keep at least one owner. Make someone else an owner first.',
      );
    }
    if (all.length > 1 && owners.any((o) => !o.hasPin)) {
      throw const FinancialIntegrityException(
        'Set a PIN for the owner first. Without one, anyone could pick the owner profile.',
      );
    }
  }

  /// Adds or edits a profile. Only an owner may do this, so nobody can raise their own role.
  /// A null [pin] keeps the stored one.
  String saveProfile({
    String? id,
    required String name,
    required ProfileRole role,
    String? pin,
    ProfilePermissions? permissions,
  }) {
    authorize(const Access(owner: true));
    final cleanName = name.trim();
    if (cleanName.isEmpty) {
      throw const FinancialIntegrityException('Give the profile a name.');
    }
    final newPin = (pin ?? '').isEmpty ? null : pin;
    if (newPin != null) _checkPin(newPin);
    return _runInTransaction(() {
      final String savedId;
      Map<String, dynamic>? before;
      if (id == null) {
        savedId = _uuid.v4();
        db.execute(
          '''
          INSERT INTO profiles (id, name, role, permissions_json, is_active, created_at)
          VALUES (?, ?, ?, '{}', 1, ?);
          ''',
          [savedId, cleanName, role.value, DateTime.now().toIso8601String()],
        );
      } else {
        savedId = id;
        final old = VaultProfile.fromRow(_requireRow('profiles', id, 'profile'));
        before = {'name': old.name, 'role': old.role.value, ...old.permissions.toJson()};
        // Keep the permissions the owner chose earlier unless the role itself changes.
        if (role == old.role) permissions ??= old.permissions;
      }
      final perms = permissions ?? ProfilePermissions.defaultsForRole(role);
      db.execute(
        'UPDATE profiles SET name = ?, role = ?, permissions_json = ? WHERE id = ?;',
        [cleanName, role.value, jsonEncode(perms.toJson()), savedId],
      );
      if (newPin != null) _storePin(savedId, newPin);
      _assertProfileRules();
      final after = {'name': cleanName, 'role': role.value, ...perms.toJson()};
      recordAuditEvent(
        eventType: before == null ? 'PROFILE_CREATED' : 'PROFILE_CHANGED',
        summary: before == null
            ? 'Added profile $cleanName (${role.label})'
            : 'Changed profile $cleanName (${role.label})${newPin != null ? ", PIN reset" : ""}',
        entityType: 'profile',
        entityId: savedId,
        oldValues: before == null
            ? null
            : {for (final e in before.entries) if ('${e.value}' != '${after[e.key]}') e.key: e.value},
        newValues: before == null
            ? after
            : {for (final e in after.entries) if ('${e.value}' != '${before[e.key]}') e.key: e.value},
      );
      if (savedId == _activeProfileId) _activeProfileName = cleanName;
      return savedId;
    });
  }

  void _storePin(String profileId, String pin) {
    final (hash, salt) = pin.isEmpty ? ('', '') : _hashPin(pin);
    db.execute(
      'UPDATE profiles SET pin_hash = ?, pin_salt = ? WHERE id = ?;',
      [hash, salt, profileId],
    );
  }

  /// Lets the profile in use set, change or (with an empty [newPin]) remove its own PIN.
  void changeOwnPin({required String currentPin, required String newPin}) {
    final me = getActiveProfileRecord();
    if (me == null) throw const PermissionDeniedException('Choose who is using this file first.');
    if (!verifyProfilePin(me.id, currentPin)) {
      throw const FinancialIntegrityException('The current PIN is not right.');
    }
    if (newPin.isNotEmpty) _checkPin(newPin);
    _runInTransaction(() {
      _storePin(me.id, newPin);
      _assertProfileRules();
      recordAuditEvent(
        eventType: 'PIN_CHANGED',
        summary: '${me.name} ${newPin.isEmpty ? "removed" : "changed"} their PIN',
        entityType: 'profile',
        entityId: me.id,
      );
    });
  }

  /// Sets a new PIN on the first owner and signs them in. The caller must already have proved, with
  /// the recovery key, that this is the owner.
  void resetOwnerPin(String newPin) {
    _checkPin(newPin);
    _runInTransaction(() {
      final owner = getProfiles().firstWhere((p) => p.isOwner);
      _storePin(owner.id, newPin);
      setActiveProfile(owner);
      recordAuditEvent(
        eventType: 'OWNER_PIN_RESET',
        summary: 'Owner PIN reset with the recovery key',
        entityType: 'profile',
        entityId: owner.id,
      );
    });
  }

  /// Takes a profile out of use. Its row stays, because old entries point to it.
  void removeProfile(String id) {
    authorize(const Access(owner: true));
    _runInTransaction(() {
      final old = VaultProfile.fromRow(_requireRow('profiles', id, 'profile'));
      db.execute('UPDATE profiles SET is_active = 0 WHERE id = ?;', [id]);
      _assertProfileRules();
      recordAuditEvent(
        eventType: 'PROFILE_REMOVED',
        summary: 'Removed profile ${old.name} (${old.role.label})',
        entityType: 'profile',
        entityId: id,
      );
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

  /// Creates an account, or edits one when [id] is given. On an edit, any argument left out keeps
  /// its stored value. [openingBalance] is in the account's own normal side (a loan's opening
  /// balance is positive when you owe it).
  String saveLedgerAccount({
    String? id,
    required String code,
    required String name,
    required AccountGroup group,
    String? subGroup,
    AccountType? paymentAccountType,
    String? accountNumber,
    String? ifscCode,
    String? upiId,
    Money? overdraftLimit,
    Money? openingBalance,
    DateTime? openingBalanceDate,
    bool? isDefault,
  }) {
    final now = DateTime.now().toIso8601String();
    final opening = openingBalance ?? Money.zero;
    final resolvedSubGroup =
        (subGroup ?? '').trim().isEmpty ? group.label : subGroup!.trim();
    return _runInTransaction(() {
      if (isDefault == true && paymentAccountType != null) {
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
            resolvedSubGroup,
            group.normalSide,
            paymentAccountType?.value,
            (accountNumber ?? '').trim(),
            (ifscCode ?? '').trim().toUpperCase(),
            (upiId ?? '').trim(),
            (overdraftLimit ?? Money.zero).paise,
            opening.paise,
            isDefault == true ? 1 : 0,
            now,
          ],
        );
        _syncOpeningVoucher(
          accountId: newId,
          postingAccountId: newId,
          signedPaise: group.normalSide == 'debit' ? opening.paise : -opening.paise,
          newDate: openingBalanceDate,
          reason: 'Opening balance',
        );
        _recordRowVersion('account', 'accounts', newId, 'Account added');
        recordAuditEvent(
          eventType: 'ACCOUNT_ADDED',
          summary: 'Added account ${name.trim()} (${group.label})',
          entityType: 'account',
          entityId: newId,
        );
        return newId;
      } else {
        final before = _requireRow('accounts', id, 'account');
        _ensureBaselineRowVersion('account', 'accounts', id);
        final isSystem = ((before['is_system'] as num?) ?? 0) == 1;
        // The posting engine relies on where its own accounts sit, so their group never changes.
        final groupLabel = isSystem ? before['account_group'] as String : group.label;
        final normalSide = isSystem ? before['normal_side'] as String : group.normalSide;
        db.execute(
          '''
          UPDATE accounts SET
            name = ?, account_group = ?, normal_side = ?, sub_group = COALESCE(?, sub_group),
            payment_account_type = COALESCE(?, payment_account_type),
            account_number = COALESCE(?, account_number), ifsc_code = COALESCE(?, ifsc_code),
            upi_id = COALESCE(?, upi_id),
            overdraft_limit_paise = COALESCE(?, overdraft_limit_paise),
            opening_balance_paise = COALESCE(?, opening_balance_paise),
            is_default = COALESCE(?, is_default)
          WHERE id = ?;
          ''',
          [
            name.trim(),
            groupLabel,
            normalSide,
            subGroup == null ? null : resolvedSubGroup,
            paymentAccountType?.value,
            accountNumber?.trim(),
            ifscCode?.trim().toUpperCase(),
            upiId?.trim(),
            overdraftLimit?.paise,
            openingBalance?.paise,
            isDefault == null ? null : (isDefault ? 1 : 0),
            id,
          ],
        );
        if (openingBalance != null || openingBalanceDate != null || normalSide != before['normal_side']) {
          final stored = ((_requireRow('accounts', id, 'account')['opening_balance_paise'] as num?) ?? 0).toInt();
          _syncOpeningVoucher(
            accountId: id,
            postingAccountId: id,
            signedPaise: normalSide == 'debit' ? stored : -stored,
            newDate: openingBalanceDate,
            reason: 'Opening balance changed',
          );
        }
        _recordRowChange(
          entityType: 'account',
          table: 'accounts',
          id: id,
          before: before,
          eventType: 'ACCOUNT_UPDATED',
          summary: 'Updated account ${name.trim()}',
        );
        return id;
      }
    });
  }

  String savePaymentAccount({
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
      openingBalanceDate: openingBalanceDate,
      isDefault: isDefault,
    );
  }

  /// Makes the posted opening vouchers of one party or one account add up to [signedPaise]
  /// (positive = debit side) and nothing more.
  ///
  /// - Nothing is touched when the amount is unchanged and no new date is given, so editing a
  ///   phone number can never move or rewrite an opening balance.
  /// - A real change updates the first opening voucher in place as a new version. Any extra
  ///   opening vouchers (left by a merge) are marked cancelled, never deleted.
  /// - Every voucher that would change, and the new date, must be outside the locked period.
  void _syncOpeningVoucher({
    String? partyId,
    String? accountId,
    required String postingAccountId,
    required int signedPaise,
    required DateTime? newDate,
    required String reason,
  }) {
    assert((partyId == null) != (accountId == null));
    final existing = db
        .select(
          "SELECT * FROM vouchers WHERE voucher_type = 'opening' AND deleted_at IS NULL "
          "AND status != 'cancelled' AND ${partyId != null ? 'party_id = ?' : 'party_id IS NULL AND account_id = ?'} "
          'ORDER BY entry_seq ASC;',
          [partyId ?? accountId],
        )
        .map(LedgerEntry.fromRow)
        .toList();
    final current =
        existing.fold<int>(0, (s, v) => s + v.debitAmount.paise - v.creditAmount.paise);
    if (current == signedPaise && (newDate == null || existing.isEmpty)) return;

    for (final v in existing) {
      _assertDateNotLocked(v.entryDate);
    }

    if (signedPaise == 0) {
      for (final v in existing) {
        _cancelVoucher(v, reason: reason);
      }
      return;
    }

    final asOf = newDate ?? (existing.isNotEmpty ? existing.first.entryDate : DateTime.now());
    _assertDateNotLocked(asOf);
    final nowIso = DateTime.now().toIso8601String();
    final fy = DateHelpers.financialYearForDate(
      asOf,
      startMonth: getBusinessProfile().fyStartMonth,
    );
    final dr = signedPaise > 0 ? signedPaise : 0;
    final cr = signedPaise < 0 ? -signedPaise : 0;
    final String vid;
    final int version;
    if (existing.isEmpty) {
      vid = _uuid.v4();
      version = 1;
      final seq = _nextEntrySeq();
      db.execute(
        '''
        INSERT INTO vouchers (
          id, entry_seq, voucher_no, voucher_type, fy_label, entry_date,
          party_id, account_id, debit_paise, credit_paise, amount_paise,
          narration, created_by_profile_id, created_at, updated_at
        ) VALUES (?, ?, ?, 'opening', ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
        ''',
        [
          vid, seq, partyId != null ? 'OPN/P/$seq' : 'OPN/A/$seq', fy, asOf.toIso8601String(),
          partyId, accountId, dr, cr, dr + cr,
          partyId != null ? 'Opening balance b/f' : 'Opening balance',
          _activeProfileId, nowIso, nowIso,
        ],
      );
    } else {
      final primary = existing.first;
      for (final extra in existing.skip(1)) {
        _cancelVoucher(extra, reason: 'Combined into ${primary.voucherNo}');
      }
      _ensureBaselineVoucherVersion(primary);
      vid = primary.id;
      version = primary.version + 1;
      db.execute(
        '''
        UPDATE vouchers SET entry_date = ?, fy_label = ?, debit_paise = ?, credit_paise = ?,
          amount_paise = ?, version = ?, updated_at = ?
        WHERE id = ?;
        ''',
        [asOf.toIso8601String(), fy, dr, cr, dr + cr, version, nowIso, vid],
      );
      db.execute('DELETE FROM journal_lines WHERE voucher_id = ?;', [vid]);
      recordAuditEvent(
        eventType: 'OPENING_BALANCE_CHANGED',
        summary:
            'Opening balance ${primary.voucherNo}: ${Money.paise(current).format()} → ${Money.paise(signedPaise).format()}',
        entityType: 'voucher',
        entityId: vid,
        oldValues: {'signedPaise': current, 'date': primary.entryDate.toIso8601String()},
        newValues: {'signedPaise': signedPaise, 'date': asOf.toIso8601String()},
      );
    }
    _postBalancedJournalLines(vid, [
      (accountId: postingAccountId, partyId: partyId, debitPaise: dr, creditPaise: cr, narration: 'Opening balance'),
      (accountId: _systemAccountId(SystemAccountCodes.openingBalanceEquity), partyId: null, debitPaise: cr, creditPaise: dr, narration: 'Opening balance equity'),
    ]);
    _recordVoucherVersion(vid, version, reason);
  }

  /// Takes a voucher out of every balance while keeping its row, lines, number and history.
  void _cancelVoucher(LedgerEntry v, {required String reason}) {
    _ensureBaselineVoucherVersion(v);
    db.execute(
      "UPDATE vouchers SET status = 'cancelled', version = ?, updated_at = ? WHERE id = ?;",
      [v.version + 1, DateTime.now().toIso8601String(), v.id],
    );
    _recordVoucherVersion(v.id, v.version + 1, reason);
    recordAuditEvent(
      eventType: 'ENTRY_CANCELLED',
      summary: 'Cancelled ${v.voucherNo} (${v.amount.format()}): $reason',
      entityType: 'voucher',
      entityId: v.id,
      oldValues: {'status': v.status, 'amountPaise': v.amount.paise},
      newValues: {'status': 'cancelled'},
    );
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

  /// Creates a party, or edits one when [id] is given.
  ///
  /// On an edit, any argument left out (null) keeps its stored value. Pass an empty string or
  /// [Money.zero] to clear a field.
  String saveParty({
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
  }) {
    if (name.trim().isEmpty) {
      throw ArgumentError('Party name is required.');
    }
    final now = DateTime.now().toIso8601String();
    return _runInTransaction(() {
      if (id == null) {
        final newId = _uuid.v4();
        final type = partyType ?? PartyType.customer;
        final opening = openingBalance ?? Money.zero;
        final openingDate = openingBalanceDate ?? DateTime.now();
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
            type.value,
            (phone ?? '').trim(),
            (secondaryPhones ?? '').trim(),
            (email ?? '').trim(),
            (address ?? '').trim(),
            (shippingAddress ?? '').trim(),
            (city ?? '').trim(),
            (stateCode ?? '').trim().isNotEmpty ? stateCode!.trim() : getBusinessProfile().stateCode,
            (gstin ?? '').trim().toUpperCase(),
            (pan ?? '').trim().toUpperCase(),
            (udyamNo ?? '').trim().toUpperCase(),
            (isMsme ?? false) || (udyamNo ?? '').trim().isNotEmpty ? 1 : 0,
            opening.paise,
            opening.isZero ? null : openingDate.toIso8601String(),
            (creditLimit ?? Money.zero).paise,
            creditLimitAction ?? 'warn',
            creditDays ?? 30,
            (discountRate ?? RateBps.zero).bps,
            (partyGroup ?? '').trim(),
            (tags ?? '').trim(),
            (areaRoute ?? '').trim(),
            (category ?? '').trim().isEmpty ? 'General' : category!.trim(),
            (notes ?? '').trim(),
            photoBase64 ?? '',
            doNotRemind == true ? 1 : 0,
            now,
            now,
          ],
        );
        if (!opening.isZero) {
          _syncOpeningVoucher(
            partyId: newId,
            postingAccountId: _partyControlAccountId(newId),
            signedPaise: opening.paise,
            newDate: openingDate,
            reason: 'Opening balance',
          );
        }
        _recordRowVersion('party', 'parties', newId, 'Party added');
        recordAuditEvent(
          eventType: 'PARTY_ADDED',
          summary: 'Added ${type.label}: ${name.trim()}',
          entityType: 'party',
          entityId: newId,
        );
        return newId;
      } else {
        final before = _requireRow('parties', id, 'party');
        final old = Party.fromRow(before);
        _ensureBaselineRowVersion('party', 'parties', id);

        final type = partyType ?? old.partyType;
        final opening = openingBalance ?? old.openingBalance;
        final storedDate = old.openingBalanceDate;
        final dateChanged = openingBalanceDate != null &&
            (storedDate == null || !DateHelpers.isSameDay(openingBalanceDate, storedDate));
        final udyam = (udyamNo ?? old.udyamNo).trim().toUpperCase();
        final resolvedState = (stateCode ?? old.stateCode).trim();

        db.execute(
          '''
          UPDATE parties SET
            name = ?, party_type = ?, phone = ?, secondary_phones = ?, email = ?,
            billing_address = ?, shipping_address = ?, city = ?, state_code = ?,
            gstin = ?, pan = ?, udyam_no = ?, is_msme = ?, opening_balance_paise = ?,
            credit_limit_paise = ?, credit_limit_action = ?, credit_days = ?,
            discount_bps = ?, party_group = ?, tags = ?, area_route = ?,
            category = ?, notes = ?, photo_base64 = ?, do_not_remind = ?, updated_at = ?
          WHERE id = ?;
          ''',
          [
            name.trim(),
            type.value,
            (phone ?? old.phone).trim(),
            (secondaryPhones ?? old.secondaryPhones).trim(),
            (email ?? old.email).trim(),
            (address ?? old.address).trim(),
            (shippingAddress ?? old.shippingAddress).trim(),
            (city ?? old.city).trim(),
            resolvedState.isNotEmpty ? resolvedState : getBusinessProfile().stateCode,
            (gstin ?? old.gstin).trim().toUpperCase(),
            (pan ?? old.pan).trim().toUpperCase(),
            udyam,
            (isMsme ?? old.isMsme) || udyam.isNotEmpty ? 1 : 0,
            opening.paise,
            (creditLimit ?? old.creditLimit).paise,
            creditLimitAction ?? old.creditLimitAction,
            creditDays ?? old.creditDays,
            (discountRate ?? old.discountRate).bps,
            (partyGroup ?? old.partyGroup).trim(),
            (tags ?? old.tags).trim(),
            (areaRoute ?? old.areaRoute).trim(),
            (category ?? old.category).trim().isEmpty ? 'General' : (category ?? old.category).trim(),
            (notes ?? old.notes).trim(),
            photoBase64 ?? old.photoBase64,
            (doNotRemind ?? old.doNotRemind) ? 1 : 0,
            now,
            id,
          ],
        );
        _moveToControlAccount(id);
        _syncOpeningVoucher(
          partyId: id,
          postingAccountId: _partyControlAccountId(id),
          signedPaise: opening.paise,
          newDate: dateChanged ? openingBalanceDate : null,
          reason: 'Opening balance changed',
        );
        _syncPartyOpeningDate(id);
        _recordRowChange(
          entityType: 'party',
          table: 'parties',
          id: id,
          before: before,
          eventType: 'PARTY_UPDATED',
          summary: 'Updated party details for ${name.trim()}',
        );
        return id;
      }
    });
  }

  /// Keeps `opening_balance_date` equal to the date the opening balance is really posted on.
  void _syncPartyOpeningDate(String partyId) {
    db.execute(
      """
      UPDATE parties SET opening_balance_date = (
        SELECT v.entry_date FROM vouchers v
        WHERE v.party_id = parties.id AND v.voucher_type = 'opening'
          AND v.deleted_at IS NULL AND v.status != 'cancelled'
        ORDER BY v.entry_seq ASC LIMIT 1
      ) WHERE id = ?;
      """,
      [partyId],
    );
  }

  /// Rule for a party that changes type (or absorbs a party of another type): a party lives in
  /// exactly one control account, Sundry Creditors for a supplier and Sundry Debtors otherwise.
  ///
  /// - Lines dated outside the locked period are moved to the new control account.
  /// - Locked lines are left exactly as filed. Their net balance is carried over by one transfer
  ///   journal dated today, so the party still ends up wholly in the new control account.
  ///
  /// The party's own balance never changes, because both sides carry the same party.
  void _moveToControlAccount(String partyId) {
    final target = _partyControlAccountId(partyId);
    final debtors = _systemAccountId(SystemAccountCodes.sundryDebtors);
    final creditors = _systemAccountId(SystemAccountCodes.sundryCreditors);
    final source = target == debtors ? creditors : debtors;
    final lines = db.select(
      '''
      SELECT j.id, j.debit_paise - j.credit_paise AS net, v.entry_date,
             (v.deleted_at IS NULL AND v.status != 'cancelled') AS is_live
      FROM journal_lines j JOIN vouchers v ON v.id = j.voucher_id
      WHERE j.party_id = ? AND j.account_id = ?;
      ''',
      [partyId, source],
    );
    if (lines.isEmpty) return;

    final profile = getBusinessProfile();
    var lockedNet = 0;
    var moved = 0;
    for (final l in lines) {
      final isLive = (l['is_live'] as num) == 1;
      if (isLive && profile.isDateLocked(DateTime.parse(l['entry_date'] as String))) {
        lockedNet += (l['net'] as num).toInt();
        continue;
      }
      db.execute('UPDATE journal_lines SET account_id = ? WHERE id = ?;', [target, l['id']]);
      moved++;
    }

    if (lockedNet != 0) {
      final today = DateTime.now();
      _assertDateNotLocked(today);
      final vid = _uuid.v4();
      final nowIso = today.toIso8601String();
      final note = target == creditors
          ? 'Balance moved from Sundry Debtors to Sundry Creditors (party type changed)'
          : 'Balance moved from Sundry Creditors to Sundry Debtors (party type changed)';
      db.execute(
        '''
        INSERT INTO vouchers (
          id, entry_seq, voucher_no, voucher_type, fy_label, entry_date, party_id,
          amount_paise, payment_mode, category, narration, created_by_profile_id, created_at, updated_at
        ) VALUES (?, ?, ?, 'journal', ?, ?, ?, ?, 'credit', 'Transfer', ?, ?, ?, ?);
        ''',
        [
          vid, _nextEntrySeq(), _nextVoucherNumber(VoucherType.journal, today),
          DateHelpers.financialYearForDate(today, startMonth: profile.fyStartMonth),
          nowIso, partyId, lockedNet.abs(), note, _activeProfileId, nowIso, nowIso,
        ],
      );
      final dr = lockedNet > 0 ? lockedNet : 0;
      final cr = lockedNet < 0 ? -lockedNet : 0;
      _postBalancedJournalLines(vid, [
        (accountId: target, partyId: partyId, debitPaise: dr, creditPaise: cr, narration: note),
        (accountId: source, partyId: partyId, debitPaise: cr, creditPaise: dr, narration: note),
      ]);
      _recordVoucherVersion(vid, 1, note);
    }
    recordAuditEvent(
      eventType: 'PARTY_CONTROL_ACCOUNT_MOVED',
      summary:
          'Moved $moved ledger lines to ${target == creditors ? "Sundry Creditors" : "Sundry Debtors"}'
          '${lockedNet != 0 ? " and carried ${Money.paise(lockedNet.abs()).format()} from the locked period with a journal dated today" : ""}',
      entityType: 'party',
      entityId: partyId,
    );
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
      final srcRow = _requireRow('parties', sourcePartyId, 'party');
      final tgtRow = _requireRow('parties', targetPartyId, 'party');
      final src = Party.fromRow(srcRow);
      final tgt = Party.fromRow(tgtRow);
      if (src.gstin.isNotEmpty && tgt.gstin.isNotEmpty && src.gstin != tgt.gstin) {
        throw FinancialIntegrityException(
          'Cannot merge "${src.name}" into "${tgt.name}": they have different GSTINs (${src.gstin} and ${tgt.gstin}), so their bills belong to different registrations.',
        );
      }
      _ensureBaselineRowVersion('party', 'parties', sourcePartyId);
      _ensureBaselineRowVersion('party', 'parties', targetPartyId);

      List<String> split(String raw) =>
          raw.split(',').map((s) => s.trim()).where((s) => s.isNotEmpty).toList();
      final phones = <String>{
        ...split(tgt.phone),
        ...split(tgt.secondaryPhones),
        ...split(src.phone),
        ...split(src.secondaryPhones),
      }.toList();
      final nowIso = DateTime.now().toIso8601String();
      db.execute(
        '''
        UPDATE parties SET phone = ?, secondary_phones = ?, opening_balance_paise = ?,
          gstin = ?, pan = ?, email = ?, billing_address = ?, updated_at = ?
        WHERE id = ?;
        ''',
        [
          phones.isEmpty ? '' : phones.first,
          phones.skip(1).join(', '),
          (tgt.openingBalance + src.openingBalance).paise,
          tgt.gstin.isNotEmpty ? tgt.gstin : src.gstin,
          tgt.pan.isNotEmpty ? tgt.pan : src.pan,
          tgt.email.isNotEmpty ? tgt.email : src.email,
          tgt.address.isNotEmpty ? tgt.address : src.address,
          nowIso,
          targetPartyId,
        ],
      );

      for (final table in ['vouchers', 'invoices', 'journal_lines', 'party_followups', 'recurring_khata']) {
        db.execute(
          'UPDATE $table SET party_id = ? WHERE party_id = ?;',
          [targetPartyId, sourcePartyId],
        );
      }
      db.execute(
        'UPDATE parties SET is_archived = 1, merged_into_id = ?, opening_balance_paise = 0, opening_balance_date = NULL, updated_at = ? WHERE id = ?;',
        [targetPartyId, nowIso, sourcePartyId],
      );
      _moveToControlAccount(targetPartyId);
      _syncPartyOpeningDate(targetPartyId);

      _recordRowChange(
        entityType: 'party',
        table: 'parties',
        id: sourcePartyId,
        before: srcRow,
        eventType: 'PARTY_MERGED_AWAY',
        summary: 'Party "${src.name}" merged into "${tgt.name}" and archived',
      );
      _recordRowChange(
        entityType: 'party',
        table: 'parties',
        id: targetPartyId,
        before: tgtRow,
        eventType: 'PARTY_MERGED',
        summary: 'Merged party "${src.name}" into "${tgt.name}" (all history moved, source archived)',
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
    List<SplitPaymentPart>? splitParts,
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

    if (!bypassCreditLimitBlock && isDebit) {
      _assertWithinCreditLimit(partyId, voucherType, cleanAmt);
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

      final tax = _computeQuickGst(
        cleanAmt,
        rate: gstApplied ? gstRate : RateBps.zero,
        isInterstate: isInterstate,
        amountIncludesTax: isTaxInclusive,
      );
      final gross = tax.gross;

      final resolvedAccountId = accountId ?? _defaultPaymentAccountId(voucherType, paymentMode);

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
          tax.taxable.paise, tax.cgst.paise, tax.sgst.paise, tax.igst.paise,
          gstApplied ? gstRate.bps : 0, isInterstate ? 1 : 0, gstApplied ? 1 : 0,
          paymentMode.value, referenceNo.trim(),
          category.trim().isEmpty ? 'General' : category.trim(),
          narration.trim(), invoiceId, _activeProfileId, nowIso, nowIso,
        ],
      );

      // Post balanced double-entry journal_lines!
      if (splitParts != null) {
        _postSplitJournal(id, voucherType, partyId!, splitParts, gross);
      } else if (customJournalLines != null && customJournalLines.isNotEmpty) {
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
          taxable: tax.taxable,
          cgst: tax.cgst,
          sgst: tax.sgst,
          igst: tax.igst,
          cess: Money.zero,
          roundOff: Money.zero,
          category: category,
          isDebit: isDebit,
        );
      }

      _recordVoucherVersion(id, 1, 'Initial entry');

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

  /// Refuses a debit that would take a party past a credit limit set to "block" (§4 Phase 2).
  void _assertWithinCreditLimit(String? partyId, VoucherType type, Money extraDebit) {
    if (partyId == null || partyId.isEmpty || !extraDebit.isPositive) return;
    if (type != VoucherType.youGave && type != VoucherType.saleInvoice) return;
    final pSum = getPartySummary(partyId);
    if (pSum == null ||
        !pSum.party.creditLimit.isPositive ||
        pSum.party.creditLimitAction != 'block') {
      return;
    }
    final projected = pSum.netBalance + extraDebit;
    if (projected > pSum.party.creditLimit) {
      if (getActiveProfileRecord()?.permissions.canViewBalances == false) {
        throw FinancialIntegrityException('Credit limit exceeded for "${pSum.party.name}".');
      }
      throw FinancialIntegrityException(
        'Credit limit exceeded for "${pSum.party.name}" (projected ${projected.format()} > limit ${pSum.party.creditLimit.format()}).',
      );
    }
  }

  /// Splits a quick-entry amount into taxable value and tax. `taxable + tax == gross` to the paisa.
  ({Money gross, Money taxable, Money cgst, Money sgst, Money igst}) _computeQuickGst(
    Money amount, {
    required RateBps rate,
    required bool isInterstate,
    required bool amountIncludesTax,
  }) {
    if (rate.bps <= 0) {
      return (gross: amount, taxable: amount, cgst: Money.zero, sgst: Money.zero, igst: Money.zero);
    }
    final base = amountIncludesTax ? amount.extractTaxableFromInclusive(rate.bps) : amount;
    final split = base.calculateGst(gstRateBps: rate.bps, isInterstate: isInterstate);
    final gross = amountIncludesTax ? amount : amount + split.totalTax;
    return (
      gross: gross,
      taxable: gross - split.totalTax,
      cgst: split.cgst,
      sgst: split.sgst,
      igst: split.igst,
    );
  }

  /// The cash or bank account a money-moving entry falls back to when none was chosen.
  String? _defaultPaymentAccountId(VoucherType type, PaymentMode mode) {
    if (mode == PaymentMode.credit || !_movesMoney(type)) return null;
    final accts = getPaymentAccounts();
    if (accts.isEmpty) return null;
    return accts
        .firstWhere(
          (a) => mode == PaymentMode.cash
              ? a.accountType == AccountType.cash
              : a.accountType != AccountType.cash,
          orElse: () => accts.first,
        )
        .id;
  }

  static bool _movesMoney(VoucherType type) =>
      type == VoucherType.youGave ||
      type == VoucherType.youGot ||
      type == VoucherType.cashIn ||
      type == VoucherType.cashOut;

  /// Posts one party line against several cash/bank legs that add up to [gross].
  void _postSplitJournal(
    String voucherId,
    VoucherType type,
    String partyId,
    List<SplitPaymentPart> parts,
    Money gross, {
    String? controlAccountId,
  }) {
    if (type != VoucherType.youGave && type != VoucherType.youGot) {
      throw ArgumentError('Only You Gave and You Got entries can be split.');
    }
    if (parts.isEmpty || parts.any((p) => !p.amount.isPositive)) {
      throw ArgumentError('Every part of a split payment needs an amount greater than zero.');
    }
    final total = parts.fold(Money.zero, (s, p) => s + p.amount);
    if (total != gross) {
      throw FinancialIntegrityException(
        'The split adds up to ${total.format()} but the entry is ${gross.format()}.',
      );
    }
    final moneyIn = type == VoucherType.youGot;
    _postBalancedJournalLines(
      voucherId,
      [
        for (final part in parts)
          (
            accountId: part.accountId,
            partyId: null,
            debitPaise: moneyIn ? part.amount.paise : 0,
            creditPaise: moneyIn ? 0 : part.amount.paise,
            narration: part.referenceNo.trim().isEmpty
                ? part.mode.label
                : '${part.mode.label} (${part.referenceNo.trim()})',
          ),
        (
          accountId: controlAccountId ?? _partyControlAccountId(partyId),
          partyId: partyId,
          debitPaise: moneyIn ? 0 : gross.paise,
          creditPaise: moneyIn ? gross.paise : 0,
          narration: 'Split payment',
        ),
      ],
      tenders: [
        for (final part in parts) (mode: part.mode, referenceNo: part.referenceNo.trim()),
        null,
      ],
    );
  }

  /// The cash/bank legs of a You Gave / You Got entry, or an empty list when it was not split.
  List<SplitPaymentPart> getSplitPaymentParts(String voucherId) {
    final rows = db.select(
      '''
      SELECT j.account_id, j.debit_paise + j.credit_paise AS amount_paise, j.reference_no,
             COALESCE(j.payment_mode, v.payment_mode) AS mode
      FROM journal_lines j
      JOIN accounts a ON a.id = j.account_id
      JOIN vouchers v ON v.id = j.voucher_id
      WHERE j.voucher_id = ? AND j.party_id IS NULL AND a.payment_account_type IS NOT NULL
        AND v.voucher_type IN ('you_gave', 'you_got')
      ORDER BY j.rowid ASC;
      ''',
      [voucherId],
    );
    if (rows.length < 2) return const [];
    return rows
        .map((r) => SplitPaymentPart(
              accountId: r['account_id'] as String,
              amount: Money.paise((r['amount_paise'] as num).toInt()),
              mode: PaymentMode.fromValue(r['mode'] as String?),
              referenceNo: (r['reference_no'] as String?) ?? '',
            ))
        .toList();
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
    String? controlAccountId,
  }) {
    final lines = <({String accountId, String? partyId, int debitPaise, int creditPaise, String narration})>[];
    final fallbackAcct = accountId ?? _systemAccountId(SystemAccountCodes.suspense);
    final partyCtrl = controlAccountId ?? _partyControlAccountId(partyId);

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

  /// Edits a voucher: stores a new version in `entity_versions`, re-posts balanced
  /// `journal_lines`, and logs old and new values in `audit_logs` (§3.2).
  ///
  /// [amount] is the new total of the entry, tax included, unless [amountIncludesTax] is false.
  ///
  /// - **GST**: the entry's own rate and place-of-supply are kept unless [gstApplied], [gstRate] or
  ///   [isInterstate] say otherwise. If nothing that affects tax changed, the stored tax is kept to
  ///   the paisa.
  /// - **Split payments**: the legs are kept. Changing the total needs new [splitParts]; the app
  ///   never guesses how the difference was paid. A single part turns it into a normal entry.
  /// - **Party control account**: an entry stays in the control account it was posted to.
  void updateLedgerEntry({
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
  }) {
    final cleanAmt = amount.abs();
    if (!cleanAmt.isPositive) {
      throw ArgumentError('Amount must be positive.');
    }
    _runInTransaction(() {
      final rows = db.select('SELECT * FROM vouchers WHERE id = ? AND deleted_at IS NULL;', [id]);
      if (rows.isEmpty) {
        throw const FinancialIntegrityException('This entry no longer exists or is in the Recycle Bin.');
      }
      final existing = LedgerEntry.fromRow(rows.first);
      if (existing.isCancelled) {
        throw FinancialIntegrityException('${existing.voucherNo} is cancelled and cannot be edited.');
      }
      if (existing.voucherType == VoucherType.opening) {
        throw const FinancialIntegrityException(
          'Change an opening balance from the party or account it belongs to.',
        );
      }
      if (existing.invoiceId != null && existing.invoiceId!.isNotEmpty) {
        throw FinancialIntegrityException(
          '${existing.voucherNo} belongs to a bill, so it cannot be edited on its own.',
        );
      }
      _assertDateNotLocked(existing.entryDate);
      _assertDateNotLocked(entryDate);

      // Tax
      final taxOn = gstApplied ?? existing.gstApplied;
      final rate = taxOn ? (gstRate ?? existing.gstRate) : RateBps.zero;
      final interstate = isInterstate ?? existing.isInterstate;
      final taxUnchanged = amountIncludesTax &&
          cleanAmt == existing.amount &&
          taxOn == existing.gstApplied &&
          rate.bps == existing.gstRate.bps &&
          interstate == existing.isInterstate;
      final tax = taxUnchanged
          ? (
              gross: existing.amount,
              taxable: existing.taxableAmount,
              cgst: existing.cgstAmount,
              sgst: existing.sgstAmount,
              igst: existing.igstAmount,
            )
          : _computeQuickGst(
              cleanAmt,
              rate: rate,
              isInterstate: interstate,
              amountIncludesTax: amountIncludesTax,
            );
      final gross = tax.gross;
      if (existing.isDebit && gross > existing.amount) {
        _assertWithinCreditLimit(existing.partyId, existing.voucherType, gross - existing.amount);
      }

      // How it was paid
      final oldLines = getJournalLinesForVoucher(id);
      final oldParts = getSplitPaymentParts(id);
      final isManualJournal =
          existing.voucherType == VoucherType.journal && oldLines.length > 2;
      final keepLines = splitParts == null &&
          (oldParts.isNotEmpty || isManualJournal);
      if (keepLines && gross != existing.amount) {
        throw FinancialIntegrityException(
          isManualJournal
              ? '${existing.voucherNo} is a journal with several lines, so its total cannot be changed on its own.'
              : '${existing.voucherNo} was paid in ${oldParts.length} parts. Enter the new amount for each part.',
        );
      }
      final singlePart = splitParts != null && splitParts.length == 1 ? splitParts.single : null;
      final newMode = keepLines
          ? existing.paymentMode
          : (singlePart?.mode ?? splitParts?.first.mode ?? paymentMode);
      final resolvedAcct = keepLines
          ? existing.accountId
          : (singlePart?.accountId ??
              splitParts?.first.accountId ??
              (newMode == PaymentMode.credit
                  ? null
                  : accountId ??
                      existing.accountId ??
                      _defaultPaymentAccountId(existing.voucherType, newMode)));
      final resolvedTo = toAccountId ?? existing.toAccountId;

      // Quantity × rate describes the old amount only, so it goes when the amount moves away from it.
      final amountMoved = gross != existing.amount;
      final newQty = quantity ?? (amountMoved ? null : existing.quantity);
      final newUnitRate = unitRate ?? (amountMoved ? null : existing.unitRate);

      _ensureBaselineVoucherVersion(existing);
      final nextVersion = existing.version + 1;
      final nowIso = DateTime.now().toIso8601String();
      db.execute(
        '''
        UPDATE vouchers SET
          entry_date = ?, due_date = ?, fy_label = ?, account_id = ?, to_account_id = ?,
          debit_paise = ?, credit_paise = ?, amount_paise = ?,
          taxable_paise = ?, cgst_paise = ?, sgst_paise = ?, igst_paise = ?,
          gst_rate_bps = ?, is_interstate = ?, gst_applied = ?,
          qty_milli = ?, unit = ?, rate_paise = ?,
          payment_mode = ?, reference_no = ?,
          category = ?, narration = ?, version = ?, updated_at = ?
        WHERE id = ?;
        ''',
        [
          entryDate.toIso8601String(),
          dueDate?.toIso8601String(),
          DateHelpers.financialYearForDate(
            entryDate,
            startMonth: getBusinessProfile().fyStartMonth,
          ),
          resolvedAcct,
          resolvedTo,
          existing.isDebit ? gross.paise : 0,
          existing.isCredit ? gross.paise : 0,
          gross.paise,
          tax.taxable.paise,
          tax.cgst.paise,
          tax.sgst.paise,
          tax.igst.paise,
          rate.bps,
          interstate ? 1 : 0,
          taxOn ? 1 : 0,
          newQty?.milli,
          (unit ?? existing.unit).trim(),
          newUnitRate?.paise,
          newMode.value,
          referenceNo.trim(),
          category.trim().isEmpty ? 'General' : category.trim(),
          narration.trim(),
          nextVersion,
          nowIso,
          id,
        ],
      );

      if (!keepLines) {
        String? controlAccountId;
        for (final l in oldLines) {
          if (l.partyId != null) controlAccountId = l.accountId;
        }
        db.execute('DELETE FROM journal_lines WHERE voucher_id = ?;', [id]);
        if (splitParts != null && splitParts.length > 1) {
          _postSplitJournal(
            id,
            existing.voucherType,
            existing.partyId!,
            splitParts,
            gross,
            controlAccountId: controlAccountId,
          );
        } else {
          if (singlePart != null && singlePart.amount != gross) {
            throw FinancialIntegrityException(
              'The payment is ${singlePart.amount.format()} but the entry is ${gross.format()}.',
            );
          }
          _postStandardVoucherJournal(
            voucherId: id,
            voucherType: existing.voucherType,
            partyId: existing.partyId,
            accountId: resolvedAcct,
            toAccountId: resolvedTo,
            gross: gross,
            taxable: tax.taxable,
            cgst: tax.cgst,
            sgst: tax.sgst,
            igst: tax.igst,
            cess: Money.zero,
            roundOff: Money.zero,
            category: category,
            isDebit: existing.isDebit,
            controlAccountId: controlAccountId,
          );
        }
      }

      _recordVoucherVersion(id, nextVersion, reason);
      recordAuditEvent(
        eventType: 'ENTRY_UPDATED',
        summary: 'Edited ${existing.voucherNo} (v$nextVersion): ${existing.amount.format()} → ${gross.format()}',
        entityType: 'voucher',
        entityId: id,
        oldValues: {
          'amountPaise': existing.amount.paise,
          'entryDate': existing.entryDate.toIso8601String(),
          'narration': existing.narration,
        },
        newValues: {
          'amountPaise': gross.paise,
          'entryDate': entryDate.toIso8601String(),
          'narration': narration.trim(),
          'reason': reason,
        },
      );
    });
  }

  /// The entries that move together with [v]: for a bill, the bill and its payments. For anything
  /// else, including a payment recorded on a bill, only the entry itself.
  ({bool isBill, List<LedgerEntry> entries}) _unitOf(LedgerEntry v) {
    final invoiceId = v.invoiceId ?? '';
    if (invoiceId.isEmpty) return (isBill: false, entries: [v]);
    final inv = db.select('SELECT doc_type FROM invoices WHERE id = ?;', [invoiceId]);
    if (inv.isEmpty || inv.first['doc_type'] != v.voucherType.value) {
      return (isBill: false, entries: [v]);
    }
    final rows = db.select('SELECT * FROM vouchers WHERE invoice_id = ?;', [invoiceId]);
    return (isBill: true, entries: rows.map(LedgerEntry.fromRow).toList());
  }

  /// Keeps a bill's paid amount and status in step with the payments that still count.
  void _refreshInvoicePaid(String invoiceId) {
    final inv = getInvoiceById(invoiceId);
    if (inv == null || inv.isCancelled) return;
    final paid = ((db.select(
      '''
      SELECT COALESCE(SUM(v.amount_paise), 0) AS paid
      FROM vouchers v JOIN invoices i ON i.id = v.invoice_id
      WHERE i.id = ? AND v.voucher_type != i.doc_type
        AND v.deleted_at IS NULL AND v.status != 'cancelled';
      ''',
      [invoiceId],
    ).first['paid'] as num)).toInt();
    final status = paid >= inv.grandTotal.paise && inv.grandTotal.isPositive
        ? InvoiceStatus.paid
        : (paid > 0 ? InvoiceStatus.partlyPaid : InvoiceStatus.sent);
    db.execute(
      'UPDATE invoices SET paid_paise = ?, status = ?, updated_at = ? WHERE id = ?;',
      [paid, status.value, DateTime.now().toIso8601String(), invoiceId],
    );
  }

  LedgerEntry _binnedEntry(String id) {
    final v = LedgerEntry.fromRow(_requireRow('vouchers', id, 'entry'));
    if (!v.isDeleted) {
      throw FinancialIntegrityException('${v.voucherNo} is not in the Recycle Bin.');
    }
    return v;
  }

  /// Moves an entry to the Recycle Bin (§3.2). A bill takes its payments with it. A payment on a
  /// bill goes alone, and the bill becomes unpaid by that much.
  void deleteLedgerEntry(String id, {String reason = 'Moved to Recycle Bin'}) {
    _runInTransaction(() {
      final existing = LedgerEntry.fromRow(_requireRow('vouchers', id, 'entry'));
      if (existing.isDeleted) return;
      if (existing.voucherType == VoucherType.opening) {
        throw const FinancialIntegrityException(
          'Change an opening balance from the party or account it belongs to.',
        );
      }
      final unit = _unitOf(existing);
      final affected = unit.entries.where((v) => !v.isDeleted).toList();
      for (final v in affected) {
        _assertDateNotLocked(v.entryDate);
      }

      final nowIso = DateTime.now().toIso8601String();
      for (final v in affected) {
        db.execute(
          'UPDATE vouchers SET deleted_at = ?, deleted_by = ?, delete_reason = ?, updated_at = ? WHERE id = ?;',
          [nowIso, _activeProfileName, reason, nowIso, v.id],
        );
      }
      if (unit.isBill) {
        db.execute(
          'UPDATE invoices SET deleted_at = ?, deleted_by = ?, delete_reason = ?, updated_at = ? WHERE id = ?;',
          [nowIso, _activeProfileName, reason, nowIso, existing.invoiceId],
        );
      } else if ((existing.invoiceId ?? '').isNotEmpty) {
        _refreshInvoicePaid(existing.invoiceId!);
      }

      recordAuditEvent(
        eventType: 'ENTRY_SOFT_DELETED',
        summary: 'Moved ${existing.voucherNo} (${existing.amount.format()}) to Recycle Bin: $reason',
        entityType: 'voucher',
        entityId: id,
        oldValues: {'amountPaise': existing.amount.paise, 'deletedAt': null},
        newValues: {
          'deletedAt': nowIso,
          'reason': reason,
          if (affected.length > 1) 'withEntries': [for (final v in affected) v.voucherNo],
        },
      );
    });
  }

  /// Brings an entry back from the Recycle Bin (§3.2). A bill brings back the payments that were
  /// deleted with it, not ones deleted separately.
  void restoreLedgerEntry(String id) {
    _runInTransaction(() {
      final existing = _binnedEntry(id);
      final unit = _unitOf(existing);
      if (!unit.isBill && (existing.invoiceId ?? '').isNotEmpty) {
        final bill = db.select(
          'SELECT invoice_no FROM invoices WHERE id = ? AND deleted_at IS NOT NULL;',
          [existing.invoiceId],
        );
        if (bill.isNotEmpty) {
          throw FinancialIntegrityException(
            'This payment belongs to ${bill.first['invoice_no']}, which is also in the Recycle Bin. Restore the bill first.',
          );
        }
      }
      final affected = unit.entries.where((v) => v.deletedAt == existing.deletedAt).toList();
      for (final v in affected) {
        _assertDateNotLocked(v.entryDate);
      }

      final nowIso = DateTime.now().toIso8601String();
      for (final v in affected) {
        db.execute(
          'UPDATE vouchers SET deleted_at = NULL, deleted_by = NULL, delete_reason = NULL, updated_at = ? WHERE id = ?;',
          [nowIso, v.id],
        );
      }
      if (unit.isBill) {
        db.execute(
          'UPDATE invoices SET deleted_at = NULL, deleted_by = NULL, delete_reason = NULL, updated_at = ? WHERE id = ?;',
          [nowIso, existing.invoiceId],
        );
      }
      if ((existing.invoiceId ?? '').isNotEmpty) _refreshInvoicePaid(existing.invoiceId!);

      recordAuditEvent(
        eventType: 'ENTRY_RESTORED',
        summary: 'Restored ${existing.voucherNo} (${existing.amount.format()}) from Recycle Bin',
        entityType: 'voucher',
        entityId: id,
        oldValues: {'deletedAt': existing.deletedAt?.toIso8601String()},
        newValues: {
          'deletedAt': null,
          if (affected.length > 1) 'withEntries': [for (final v in affected) v.voucherNo],
        },
      );
    });
  }

  /// Removes an entry in the Recycle Bin for good, with its lines and photos. Its history and an
  /// audit row stay (§3.2). Refused while the entry's date is locked.
  void purgeFromRecycleBin(String id) {
    _runInTransaction(() {
      final existing = _binnedEntry(id);
      final unit = _unitOf(existing);
      for (final v in unit.entries) {
        _assertDateNotLocked(v.entryDate);
      }
      for (final v in unit.entries) {
        _ensureBaselineVoucherVersion(v);
        db.execute('DELETE FROM entry_attachments WHERE voucher_id = ?;', [v.id]);
        db.execute('DELETE FROM journal_lines WHERE voucher_id = ?;', [v.id]);
        db.execute('DELETE FROM vouchers WHERE id = ?;', [v.id]);
      }
      if (unit.isBill) {
        db.execute('DELETE FROM invoice_items WHERE invoice_id = ?;', [existing.invoiceId]);
        db.execute('DELETE FROM invoices WHERE id = ?;', [existing.invoiceId]);
      }

      recordAuditEvent(
        eventType: 'ENTRY_PURGED',
        summary: 'Permanently purged ${existing.voucherNo} (${existing.amount.format()}) from Recycle Bin',
        entityType: 'voucher',
        entityId: id,
        oldValues: {
          for (final v in unit.entries) v.voucherNo: v.amount.paise,
        },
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

  /// Stores everything needed to show, or rebuild, the voucher as it stands now, lines included.
  void _recordVoucherVersion(String id, int version, String reason) {
    final v = LedgerEntry.fromRow(_requireRow('vouchers', id, 'entry'));
    _recordEntityVersion(
      entityType: 'voucher',
      entityId: id,
      version: version,
      reason: reason,
      snapshot: {
        'voucherNo': v.voucherNo,
        'voucherType': v.voucherType.value,
        'status': v.status,
        'entryDate': v.entryDate.toIso8601String(),
        'dueDate': v.dueDate?.toIso8601String(),
        'amountPaise': v.amount.paise,
        'debitPaise': v.debitAmount.paise,
        'creditPaise': v.creditAmount.paise,
        'taxablePaise': v.taxableAmount.paise,
        'cgstPaise': v.cgstAmount.paise,
        'sgstPaise': v.sgstAmount.paise,
        'igstPaise': v.igstAmount.paise,
        'cessPaise': v.cessAmount.paise,
        'gstRateBps': v.gstRate.bps,
        'gstApplied': v.gstApplied,
        'isInterstate': v.isInterstate,
        'partyId': v.partyId,
        'accountId': v.accountId,
        'toAccountId': v.toAccountId,
        'branchId': v.branchId,
        'qtyMilli': v.quantity?.milli,
        'unit': v.unit,
        'ratePaise': v.unitRate?.paise,
        'paymentMode': v.paymentMode.value,
        'referenceNo': v.referenceNo,
        'category': v.category,
        'narration': v.narration,
        'lines': [
          for (final l in getJournalLinesForVoucher(id))
            {
              'accountId': l.accountId,
              'account': l.accountName,
              'partyId': l.partyId,
              'debitPaise': l.debit.paise,
              'creditPaise': l.credit.paise,
            },
        ],
      },
    );
  }

  /// Entries that came from an older file have no stored first version. Save the state they are in
  /// before the first change overwrites it.
  void _ensureBaselineVoucherVersion(LedgerEntry v) {
    final has = db.select(
      "SELECT 1 FROM entity_versions WHERE entity_type = 'voucher' AND entity_id = ? AND version = ? LIMIT 1;",
      [v.id, v.version],
    );
    if (has.isEmpty) _recordVoucherVersion(v.id, v.version, 'Before first tracked change');
  }

  Map<String, Object?> _requireRow(String table, String id, String what) {
    final rows = db.select('SELECT * FROM $table WHERE id = ?;', [id]);
    if (rows.isEmpty) {
      throw FinancialIntegrityException('That $what no longer exists.');
    }
    return Map<String, Object?>.of(rows.first);
  }

  /// Large pictures are noted, not copied, so history does not grow the file.
  static Map<String, Object?> _snapshotOfRow(Map<String, Object?> row) => {
        for (final e in row.entries)
          e.key: e.key.endsWith('_base64') && ((e.value as String?) ?? '').isNotEmpty
              ? 'picture:${dart_crypto.sha256.convert(utf8.encode(e.value! as String)).toString().substring(0, 12)}'
              : e.value,
      };

  int _latestVersion(String entityType, String id) => ((db.select(
        'SELECT COALESCE(MAX(version), 0) AS v FROM entity_versions WHERE entity_type = ? AND entity_id = ?;',
        [entityType, id],
      ).first['v'] as num))
          .toInt();

  void _recordRowVersion(String entityType, String table, String id, String reason) {
    _recordEntityVersion(
      entityType: entityType,
      entityId: id,
      version: _latestVersion(entityType, id) + 1,
      snapshot: _snapshotOfRow(_requireRow(table, id, entityType)),
      reason: reason,
    );
  }

  void _ensureBaselineRowVersion(String entityType, String table, String id) {
    if (_latestVersion(entityType, id) == 0) {
      _recordRowVersion(entityType, table, id, 'Before first tracked change');
    }
  }

  /// Records a new version and an audit row holding only the fields that really changed.
  void _recordRowChange({
    required String entityType,
    required String table,
    required String id,
    required Map<String, Object?> before,
    required String eventType,
    required String summary,
  }) {
    final oldSnap = _snapshotOfRow(before);
    final newSnap = _snapshotOfRow(_requireRow(table, id, entityType));
    final changed = [
      for (final k in newSnap.keys)
        if (k != 'updated_at' && newSnap[k] != oldSnap[k]) k,
    ];
    if (changed.isEmpty) return;
    _recordRowVersion(entityType, table, id, summary);
    recordAuditEvent(
      eventType: eventType,
      summary: summary,
      entityType: entityType,
      entityId: id,
      oldValues: {for (final k in changed) k: oldSnap[k]},
      newValues: {for (final k in changed) k: newSnap[k]},
    );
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
        (SELECT COUNT(*) FROM entry_attachments ea WHERE ea.voucher_id = v.id AND ea.deleted_at IS NULL) AS attachment_count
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
        (SELECT COUNT(*) FROM entry_attachments ea WHERE ea.voucher_id = v.id AND ea.deleted_at IS NULL) AS attachment_count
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
    String? branchId,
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

      if ((branchId ?? '').isNotEmpty) {
        db.execute('UPDATE invoices SET branch_id = ? WHERE id = ?;', [branchId, invoiceId]);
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

      if ((branchId ?? '').isNotEmpty) {
        db.execute('UPDATE vouchers SET branch_id = ? WHERE invoice_id = ?;', [branchId, invoiceId]);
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
      if (inv == null) throw const FinancialIntegrityException('That bill no longer exists.');
      if (inv.isCancelled) {
        throw FinancialIntegrityException('${inv.invoiceNo} is already cancelled.');
      }
      _assertDateNotLocked(inv.invoiceDate);
      final linked = db
          .select(
            "SELECT * FROM vouchers WHERE invoice_id = ? AND deleted_at IS NULL AND status != 'cancelled';",
            [invoiceId],
          )
          .map(LedgerEntry.fromRow)
          .toList();
      for (final v in linked) {
        _assertDateNotLocked(v.entryDate);
      }
      db.execute(
        "UPDATE invoices SET status = 'cancelled', cancel_reason = ?, updated_at = ? WHERE id = ?;",
        [reason.trim(), DateTime.now().toIso8601String(), invoiceId],
      );
      for (final v in linked) {
        _cancelVoucher(v, reason: 'Bill ${inv.invoiceNo} cancelled: ${reason.trim()}');
      }
      recordAuditEvent(
        eventType: 'INVOICE_CANCELLED',
        summary: 'Cancelled ${inv.invoiceNo} (number retained): ${reason.trim()}',
        entityType: 'invoice',
        entityId: invoiceId,
        oldValues: {'status': inv.status.value},
        newValues: {'status': 'cancelled', 'reason': reason.trim()},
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
      'SELECT * FROM audit_logs ORDER BY rowid DESC LIMIT ?;',
      [limit],
    );
    return rows.map(AuditLogEntry.fromRow).toList();
  }
}
