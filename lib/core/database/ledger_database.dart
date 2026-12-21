import 'package:intl/intl.dart';
import 'package:sqlite3/common.dart';
import 'package:uuid/uuid.dart';

import '../constants/accounting_constants.dart';
import '../models/business_profile.dart';
import '../models/invoice.dart';
import '../models/ledger_entry.dart';
import '../models/party.dart';
import '../models/payment_account.dart';
import '../models/report_models.dart';
import '../utils/date_helpers.dart';
import '../utils/indian_currency.dart';
import 'schema.dart';

/// Core SQLite accounting & Khatabook repository operating inside an unlocked
/// encrypted `.smrtledg` in-memory database session.
class LedgerDatabase {
  final CommonDatabase db;
  static const Uuid _uuid = Uuid();

  LedgerDatabase(this.db);

  void initializeNewVault({
    required String businessName,
    String ownerName = '',
    String phone = '',
    String stateCode = '27',
    String gstin = '',
    String upiId = '',
    bool gstEnabled = true,
    double openingCashBalance = 0,
    double openingBankBalance = 0,
  }) {
    LedgerSchema.initialize(db);
    final now = DateTime.now().toIso8601String();
    final fy = DateHelpers.currentFinancialYear();

    db.execute(
      '''
      INSERT INTO business_profile (
        id, business_name, owner_name, phone, state_code, gstin, upi_id,
        gst_enabled, financial_year, created_at, updated_at
      ) VALUES (1, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
      ''',
      [
        businessName.trim(),
        ownerName.trim(),
        phone.trim(),
        stateCode,
        gstin.trim().toUpperCase(),
        upiId.trim(),
        gstEnabled ? 1 : 0,
        fy,
        now,
        now,
      ],
    );

    // Seed default Cash in Hand & Primary Bank accounts.
    db.execute(
      '''
      INSERT INTO payment_accounts (
        id, name, account_type, opening_balance, is_default, created_at
      ) VALUES (?, ?, ?, ?, 1, ?)
      ''',
      [_uuid.v4(), 'Cash Drawer', AccountType.cash.value, openingCashBalance, now],
    );
    db.execute(
      '''
      INSERT INTO payment_accounts (
        id, name, account_type, upi_id, opening_balance, is_default, created_at
      ) VALUES (?, ?, ?, ?, ?, 0, ?)
      ''',
      [
        _uuid.v4(),
        'Primary Bank / UPI',
        AccountType.bank.value,
        upiId.trim(),
        openingBankBalance,
        now,
      ],
    );

    recordAuditEvent(
      eventType: 'VAULT_CREATED',
      summary: 'Created encrypted ledger vault for $businessName',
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

  // ---------------------------------------------------------------------------
  // Business Profile & Settings
  // ---------------------------------------------------------------------------

  BusinessProfile getBusinessProfile() {
    final rows = db.select('SELECT * FROM business_profile WHERE id = 1;');
    if (rows.isEmpty) {
      final now = DateTime.now();
      return BusinessProfile(
        businessName: 'My Business',
        financialYear: DateHelpers.currentFinancialYear(),
        createdAt: now,
        updatedAt: now,
      );
    }
    return BusinessProfile.fromRow(rows.first);
  }

  void updateBusinessProfile(BusinessProfile profile) {
    final now = DateTime.now().toIso8601String();
    db.execute(
      '''
      UPDATE business_profile SET
        business_name = ?,
        owner_name = ?,
        phone = ?,
        email = ?,
        address = ?,
        city = ?,
        state_code = ?,
        gstin = ?,
        pan = ?,
        upi_id = ?,
        gst_enabled = ?,
        currency_symbol = ?,
        indian_numbering = ?,
        financial_year = ?,
        invoice_prefix = ?,
        purchase_prefix = ?,
        payment_prefix = ?,
        receipt_prefix = ?,
        terms_and_notes = ?,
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
        profile.stateCode,
        profile.gstin.trim().toUpperCase(),
        profile.pan.trim().toUpperCase(),
        profile.upiId.trim(),
        profile.gstEnabled ? 1 : 0,
        profile.currencySymbol,
        profile.indianNumbering ? 1 : 0,
        profile.financialYear,
        profile.invoicePrefix.trim().isEmpty ? 'INV' : profile.invoicePrefix.trim(),
        profile.purchasePrefix.trim().isEmpty ? 'PUR' : profile.purchasePrefix.trim(),
        profile.paymentPrefix.trim().isEmpty ? 'PMT' : profile.paymentPrefix.trim(),
        profile.receiptPrefix.trim().isEmpty ? 'RCP' : profile.receiptPrefix.trim(),
        profile.termsAndNotes,
        now,
      ],
    );
    recordAuditEvent(
      eventType: 'PROFILE_UPDATED',
      summary: 'Updated business profile (GST ${profile.gstEnabled ? "ON" : "OFF"})',
    );
  }

  void setGstEnabled(bool enabled) {
    final now = DateTime.now().toIso8601String();
    db.execute(
      'UPDATE business_profile SET gst_enabled = ?, updated_at = ? WHERE id = 1;',
      [enabled ? 1 : 0, now],
    );
    recordAuditEvent(
      eventType: 'GST_TOGGLED',
      summary: 'Switched GST mode ${enabled ? "ON" : "OFF"}',
    );
  }

  String _nextVoucherNumber(VoucherType type) {
    final profile = getBusinessProfile();
    final fyShort = profile.financialYear.length >= 7
        ? '${profile.financialYear.substring(2, 4)}-${profile.financialYear.substring(5, 7)}'
        : '26-27';

    String prefix;
    int seq;
    String col;
    switch (type) {
      case VoucherType.saleInvoice:
        prefix = profile.invoicePrefix;
        seq = profile.nextInvoiceSeq;
        col = 'next_invoice_seq';
      case VoucherType.purchaseBill:
        prefix = profile.purchasePrefix;
        seq = profile.nextPurchaseSeq;
        col = 'next_purchase_seq';
      case VoucherType.youGave:
      case VoucherType.cashOut:
      case VoucherType.debitNote:
        prefix = type == VoucherType.youGave ? profile.paymentPrefix : type.prefix;
        seq = profile.nextPaymentSeq;
        col = 'next_payment_seq';
      case VoucherType.youGot:
      case VoucherType.cashIn:
      case VoucherType.creditNote:
      case VoucherType.contra:
      case VoucherType.journal:
        prefix = type == VoucherType.youGot ? profile.receiptPrefix : type.prefix;
        seq = profile.nextReceiptSeq;
        col = 'next_receipt_seq';
    }

    db.execute('UPDATE business_profile SET $col = ? WHERE id = 1;', [seq + 1]);
    return '$prefix/$fyShort/${seq.toString().padLeft(4, '0')}';
  }

  // ---------------------------------------------------------------------------
  // Payment Accounts (Cash / Bank / UPI)
  // ---------------------------------------------------------------------------

  List<PaymentAccount> getPaymentAccounts({bool includeArchived = false}) {
    final where = includeArchived ? '' : 'WHERE is_archived = 0';
    final rows = db.select(
      'SELECT * FROM payment_accounts $where ORDER BY is_default DESC, created_at ASC;',
    );

    final accounts = <PaymentAccount>[];
    for (final row in rows) {
      final id = row['id'] as String;
      final opening = ((row['opening_balance'] as num?) ?? 0).toDouble();
      final deltaRow = db.select(
        '''
        SELECT
          COALESCE(SUM(CASE
            WHEN account_id = ? AND voucher_type IN ('you_got', 'cash_in') THEN amount
            WHEN to_account_id = ? AND voucher_type = 'contra' THEN amount
            ELSE 0
          END), 0) AS total_in,
          COALESCE(SUM(CASE
            WHEN account_id = ? AND voucher_type IN ('you_gave', 'cash_out', 'contra') THEN amount
            ELSE 0
          END), 0) AS total_out
        FROM ledger_entries;
        ''',
        [id, id, id],
      );
      final totalIn = ((deltaRow.first['total_in'] as num?) ?? 0).toDouble();
      final totalOut = ((deltaRow.first['total_out'] as num?) ?? 0).toDouble();
      accounts.add(
        PaymentAccount.fromRow(
          row,
          computedBalance: IndianCurrency.roundMoney(opening + totalIn - totalOut),
        ),
      );
    }
    return accounts;
  }

  String savePaymentAccount({
    String? id,
    required String name,
    required AccountType accountType,
    String accountNumber = '',
    String ifscCode = '',
    String upiId = '',
    double openingBalance = 0,
    bool isDefault = false,
  }) {
    final now = DateTime.now().toIso8601String();
    return _runInTransaction(() {
      if (isDefault) {
        db.execute('UPDATE payment_accounts SET is_default = 0;');
      }
      if (id == null) {
        final newId = _uuid.v4();
        db.execute(
          '''
          INSERT INTO payment_accounts (
            id, name, account_type, account_number, ifsc_code, upi_id,
            opening_balance, is_default, created_at
          ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?);
          ''',
          [
            newId,
            name.trim(),
            accountType.value,
            accountNumber.trim(),
            ifscCode.trim().toUpperCase(),
            upiId.trim(),
            IndianCurrency.roundMoney(openingBalance),
            isDefault ? 1 : 0,
            now,
          ],
        );
        recordAuditEvent(
          eventType: 'ACCOUNT_ADDED',
          summary: 'Added ${accountType.label}: $name',
          entityType: 'account',
          entityId: newId,
        );
        return newId;
      } else {
        db.execute(
          '''
          UPDATE payment_accounts SET
            name = ?, account_type = ?, account_number = ?, ifsc_code = ?,
            upi_id = ?, opening_balance = ?, is_default = ?
          WHERE id = ?;
          ''',
          [
            name.trim(),
            accountType.value,
            accountNumber.trim(),
            ifscCode.trim().toUpperCase(),
            upiId.trim(),
            IndianCurrency.roundMoney(openingBalance),
            isDefault ? 1 : 0,
            id,
          ],
        );
        return id;
      }
    });
  }

  // ---------------------------------------------------------------------------
  // Parties (Customers, Suppliers, Dual Parties)
  // ---------------------------------------------------------------------------

  List<PartySummary> getPartySummaries({bool includeArchived = false}) {
    final where = includeArchived ? '' : 'WHERE p.is_archived = 0';
    final rows = db.select('''
      SELECT
        p.*,
        COALESCE(SUM(e.debit_amount), 0) AS total_debit,
        COALESCE(SUM(e.credit_amount), 0) AS total_credit,
        COUNT(e.id) AS entry_count,
        MAX(e.entry_date) AS last_entry_date,
        MIN(CASE
          WHEN e.due_date IS NOT NULL AND e.due_date != ''
          THEN e.due_date
          ELSE NULL
        END) AS earliest_due_date
      FROM parties p
      LEFT JOIN ledger_entries e ON e.party_id = p.id
      $where
      GROUP BY p.id
      ORDER BY COALESCE(MAX(e.entry_date), p.updated_at) DESC;
    ''');

    return rows.map((row) {
      final party = Party.fromRow(row);
      final totalDr = ((row['total_debit'] as num?) ?? 0).toDouble();
      final totalCr = ((row['total_credit'] as num?) ?? 0).toDouble();
      final net = IndianCurrency.roundMoney(party.openingBalance + totalDr - totalCr);
      final lastDateStr = row['last_entry_date'] as String?;
      final dueStr = row['earliest_due_date'] as String?;
      return PartySummary(
        party: party,
        totalDebit: IndianCurrency.roundMoney(
          totalDr + (party.openingBalance > 0 ? party.openingBalance : 0),
        ),
        totalCredit: IndianCurrency.roundMoney(
          totalCr + (party.openingBalance < 0 ? party.openingBalance.abs() : 0),
        ),
        netBalance: net,
        entryCount: ((row['entry_count'] as num?) ?? 0).toInt(),
        lastEntryDate:
            lastDateStr != null ? DateTime.tryParse(lastDateStr) : null,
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
  }) {
    final now = DateTime.now().toIso8601String();
    return _runInTransaction(() {
      if (id == null) {
        final newId = _uuid.v4();
        db.execute(
          '''
          INSERT INTO parties (
            id, name, party_type, phone, email, address, city, state_code,
            gstin, pan, opening_balance, credit_limit, credit_days, category,
            notes, is_archived, created_at, updated_at
          ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 0, ?, ?);
          ''',
          [
            newId,
            name.trim(),
            partyType.value,
            phone.trim(),
            email.trim(),
            address.trim(),
            city.trim(),
            stateCode,
            gstin.trim().toUpperCase(),
            pan.trim().toUpperCase(),
            IndianCurrency.roundMoney(openingBalance),
            IndianCurrency.roundMoney(creditLimit),
            creditDays,
            category.trim().isEmpty ? 'General' : category.trim(),
            notes.trim(),
            now,
            now,
          ],
        );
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
            name = ?, party_type = ?, phone = ?, email = ?, address = ?, city = ?,
            state_code = ?, gstin = ?, pan = ?, opening_balance = ?,
            credit_limit = ?, credit_days = ?, category = ?, notes = ?, updated_at = ?
          WHERE id = ?;
          ''',
          [
            name.trim(),
            partyType.value,
            phone.trim(),
            email.trim(),
            address.trim(),
            city.trim(),
            stateCode,
            gstin.trim().toUpperCase(),
            pan.trim().toUpperCase(),
            IndianCurrency.roundMoney(openingBalance),
            IndianCurrency.roundMoney(creditLimit),
            creditDays,
            category.trim().isEmpty ? 'General' : category.trim(),
            notes.trim(),
            now,
            id,
          ],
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

  void deleteParty(String partyId) {
    _runInTransaction(() {
      final existing = db.select('SELECT name FROM parties WHERE id = ?;', [partyId]);
      final name = existing.isNotEmpty ? (existing.first['name'] as String) : 'Party';
      db.execute('DELETE FROM parties WHERE id = ?;', [partyId]);
      recordAuditEvent(
        eventType: 'PARTY_DELETED',
        summary: 'Deleted party $name and linked ledger records',
        entityType: 'party',
        entityId: partyId,
      );
    });
  }

  // ---------------------------------------------------------------------------
  // Ledger Entries (Khatabook You Gave / You Got, Cashbook, Contra, Journal, Notes)
  // ---------------------------------------------------------------------------

  String addLedgerEntry({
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
    String? customVoucherNo,
    String? invoiceId,
  }) {
    final cleanAmount = IndianCurrency.roundMoney(amount.abs());
    if (cleanAmount <= 0) {
      throw ArgumentError('Entry amount must be greater than zero.');
    }

    return _runInTransaction(() {
      final now = DateTime.now();
      final dateStr = (entryDate ?? now).toIso8601String();
      final dueStr = dueDate?.toIso8601String();
      final nowStr = now.toIso8601String();
      final id = _uuid.v4();
      final voucherNo = (customVoucherNo != null && customVoucherNo.trim().isNotEmpty)
          ? customVoucherNo.trim()
          : _nextVoucherNumber(voucherType);

      final isDebit = isDebitOverride ?? voucherType.defaultIsDebitOnParty;

      double taxable = cleanAmount;
      double cgst = 0;
      double sgst = 0;
      double igst = 0;
      double grossAmount = cleanAmount;

      if (gstApplied && gstRate > 0) {
        if (isTaxInclusive) {
          taxable = IndianCurrency.roundMoney(cleanAmount / (1 + gstRate / 100));
          final taxTotal = IndianCurrency.roundMoney(cleanAmount - taxable);
          if (isInterstate) {
            igst = taxTotal;
          } else {
            cgst = IndianCurrency.roundMoney(taxTotal / 2);
            sgst = IndianCurrency.roundMoney(taxTotal - cgst);
          }
          grossAmount = cleanAmount;
        } else {
          taxable = cleanAmount;
          if (isInterstate) {
            igst = IndianCurrency.roundMoney(taxable * gstRate / 100);
          } else {
            cgst = IndianCurrency.roundMoney(taxable * (gstRate / 2) / 100);
            sgst = IndianCurrency.roundMoney(taxable * (gstRate / 2) / 100);
          }
          grossAmount = IndianCurrency.roundMoney(taxable + cgst + sgst + igst);
        }
      }

      final finalDebit = isDebit ? grossAmount : 0.0;
      final finalCredit = isDebit ? 0.0 : grossAmount;

      // Auto-pick default account for cash/bank moving entries when none provided.
      String? resolvedAccountId = accountId;
      if (resolvedAccountId == null &&
          paymentMode != PaymentMode.credit &&
          (voucherType == VoucherType.youGave ||
              voucherType == VoucherType.youGot ||
              voucherType == VoucherType.cashIn ||
              voucherType == VoucherType.cashOut)) {
        final accts = getPaymentAccounts();
        if (accts.isNotEmpty) {
          if (paymentMode == PaymentMode.cash) {
            resolvedAccountId = accts
                .firstWhere(
                  (a) => a.accountType == AccountType.cash,
                  orElse: () => accts.first,
                )
                .id;
          } else {
            resolvedAccountId = accts
                .firstWhere(
                  (a) => a.accountType != AccountType.cash,
                  orElse: () => accts.first,
                )
                .id;
          }
        }
      }

      db.execute(
        '''
        INSERT INTO ledger_entries (
          id, voucher_no, voucher_type, entry_date, due_date,
          party_id, account_id, to_account_id,
          debit_amount, credit_amount, amount,
          taxable_amount, cgst_amount, sgst_amount, igst_amount, cess_amount,
          gst_rate, is_interstate, gst_applied,
          payment_mode, reference_no, category, narration, invoice_id,
          created_at, updated_at
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 0, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
        ''',
        [
          id,
          voucherNo,
          voucherType.value,
          dateStr,
          dueStr,
          partyId,
          resolvedAccountId,
          toAccountId,
          finalDebit,
          finalCredit,
          grossAmount,
          taxable,
          cgst,
          sgst,
          igst,
          gstApplied ? gstRate : 0.0,
          isInterstate ? 1 : 0,
          gstApplied ? 1 : 0,
          paymentMode.value,
          referenceNo.trim(),
          category.trim().isEmpty ? 'General' : category.trim(),
          narration.trim(),
          invoiceId,
          nowStr,
          nowStr,
        ],
      );

      recordAuditEvent(
        eventType: 'ENTRY_POSTED',
        summary:
            '${voucherType.label} ($voucherNo) · ${IndianCurrency.format(grossAmount)}',
        entityType: 'ledger_entry',
        entityId: id,
      );
      return id;
    });
  }

  void updateLedgerEntry({
    required String id,
    required double amount,
    required DateTime entryDate,
    DateTime? dueDate,
    String? accountId,
    required PaymentMode paymentMode,
    required String referenceNo,
    required String category,
    required String narration,
  }) {
    final cleanAmount = IndianCurrency.roundMoney(amount.abs());
    if (cleanAmount <= 0) {
      throw ArgumentError('Amount must be positive.');
    }
    _runInTransaction(() {
      final rows = db.select('SELECT * FROM ledger_entries WHERE id = ?;', [id]);
      if (rows.isEmpty) return;
      final existing = LedgerEntry.fromRow(rows.first);
      final isDebit = existing.isDebit;
      final nowStr = DateTime.now().toIso8601String();

      db.execute(
        '''
        UPDATE ledger_entries SET
          entry_date = ?, due_date = ?, account_id = ?,
          debit_amount = ?, credit_amount = ?, amount = ?,
          payment_mode = ?, reference_no = ?, category = ?, narration = ?,
          updated_at = ?
        WHERE id = ?;
        ''',
        [
          entryDate.toIso8601String(),
          dueDate?.toIso8601String(),
          accountId ?? existing.accountId,
          isDebit ? cleanAmount : 0.0,
          isDebit ? 0.0 : cleanAmount,
          cleanAmount,
          paymentMode.value,
          referenceNo.trim(),
          category.trim().isEmpty ? 'General' : category.trim(),
          narration.trim(),
          nowStr,
          id,
        ],
      );
      recordAuditEvent(
        eventType: 'ENTRY_UPDATED',
        summary: 'Updated voucher ${existing.voucherNo} to ${IndianCurrency.format(cleanAmount)}',
        entityType: 'ledger_entry',
        entityId: id,
      );
    });
  }

  void deleteLedgerEntry(String id) {
    _runInTransaction(() {
      final rows = db.select(
        'SELECT voucher_no, invoice_id, amount FROM ledger_entries WHERE id = ?;',
        [id],
      );
      if (rows.isEmpty) return;
      final voucherNo = rows.first['voucher_no'] as String? ?? '';
      final invoiceId = rows.first['invoice_id'] as String?;
      if (invoiceId != null && invoiceId.isNotEmpty) {
        // Delete whole linked invoice & its entries cleanly.
        db.execute('DELETE FROM invoices WHERE id = ?;', [invoiceId]);
      } else {
        db.execute('DELETE FROM ledger_entries WHERE id = ?;', [id]);
      }
      recordAuditEvent(
        eventType: 'ENTRY_DELETED',
        summary: 'Deleted voucher $voucherNo',
        entityType: 'ledger_entry',
        entityId: id,
      );
    });
  }

  List<RunningLedgerRow> getPartyLedgerRows(String partyId) {
    final partyRows = db.select(
      'SELECT opening_balance FROM parties WHERE id = ?;',
      [partyId],
    );
    final opening = partyRows.isNotEmpty
        ? ((partyRows.first['opening_balance'] as num?) ?? 0).toDouble()
        : 0.0;

    final rows = db.select(
      '''
      SELECT
        e.*,
        p.name AS party_name,
        a.name AS account_name,
        ta.name AS to_account_name
      FROM ledger_entries e
      LEFT JOIN parties p ON p.id = e.party_id
      LEFT JOIN payment_accounts a ON a.id = e.account_id
      LEFT JOIN payment_accounts ta ON ta.id = e.to_account_id
      WHERE e.party_id = ?
      ORDER BY e.entry_date ASC, e.created_at ASC;
      ''',
      [partyId],
    );

    var running = opening;
    final chronological = <RunningLedgerRow>[];
    for (final row in rows) {
      final entry = LedgerEntry.fromRow(row);
      running = IndianCurrency.roundMoney(
        running + entry.debitAmount - entry.creditAmount,
      );
      chronological.add(RunningLedgerRow(entry: entry, runningBalance: running));
    }
    return chronological.reversed.toList();
  }

  List<LedgerEntry> getEntries({
    DateTime? startDate,
    DateTime? endDate,
    VoucherType? voucherType,
    String? accountId,
    String? partyId,
    String? searchQuery,
    int? limit,
  }) {
    final clauses = <String>[];
    final args = <Object?>[];

    if (startDate != null) {
      clauses.add('e.entry_date >= ?');
      args.add(DateTime(startDate.year, startDate.month, startDate.day).toIso8601String());
    }
    if (endDate != null) {
      clauses.add('e.entry_date <= ?');
      args.add(
        DateTime(endDate.year, endDate.month, endDate.day, 23, 59, 59)
            .toIso8601String(),
      );
    }
    if (voucherType != null) {
      clauses.add('e.voucher_type = ?');
      args.add(voucherType.value);
    }
    if (accountId != null && accountId.isNotEmpty) {
      clauses.add('(e.account_id = ? OR e.to_account_id = ?)');
      args.add(accountId);
      args.add(accountId);
    }
    if (partyId != null && partyId.isNotEmpty) {
      clauses.add('e.party_id = ?');
      args.add(partyId);
    }
    if (searchQuery != null && searchQuery.trim().isNotEmpty) {
      final q = '%${searchQuery.trim().toLowerCase()}%';
      clauses.add(
        '(LOWER(e.voucher_no) LIKE ? OR LOWER(e.narration) LIKE ? OR LOWER(e.category) LIKE ? OR LOWER(e.reference_no) LIKE ? OR LOWER(COALESCE(p.name, \'\')) LIKE ?)',
      );
      args.addAll([q, q, q, q, q]);
    }

    final where = clauses.isEmpty ? '' : 'WHERE ${clauses.join(' AND ')}';
    final limitSql = limit != null ? 'LIMIT $limit' : '';

    final rows = db.select(
      '''
      SELECT
        e.*,
        p.name AS party_name,
        a.name AS account_name,
        ta.name AS to_account_name
      FROM ledger_entries e
      LEFT JOIN parties p ON p.id = e.party_id
      LEFT JOIN payment_accounts a ON a.id = e.account_id
      LEFT JOIN payment_accounts ta ON ta.id = e.to_account_id
      $where
      ORDER BY e.entry_date DESC, e.created_at DESC
      $limitSql;
      ''',
      args,
    );
    return rows.map(LedgerEntry.fromRow).toList();
  }

  // ---------------------------------------------------------------------------
  // Itemized GST / Non-GST Invoices & Purchase Bills
  // ---------------------------------------------------------------------------

  String createInvoice({
    required VoucherType invoiceType, // saleInvoice or purchaseBill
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
    String? customInvoiceNo,
  }) {
    if (items.isEmpty) {
      throw ArgumentError('Invoice must have at least one line item.');
    }

    return _runInTransaction(() {
      final nowStr = DateTime.now().toIso8601String();
      final invoiceId = _uuid.v4();
      final invoiceNo =
          (customInvoiceNo != null && customInvoiceNo.trim().isNotEmpty)
              ? customInvoiceNo.trim()
              : _nextVoucherNumber(invoiceType);

      final subtotal = IndianCurrency.roundMoney(
        items.fold(0.0, (s, item) => s + item.quantity * item.unitPrice),
      );
      final taxable = IndianCurrency.roundMoney(
        items.fold(0.0, (s, item) => s + item.taxableValue) - extraDiscount,
      ).clamp(0.0, double.infinity);
      final cgst = IndianCurrency.roundMoney(
        items.fold(0.0, (s, item) => s + item.cgstAmount),
      );
      final sgst = IndianCurrency.roundMoney(
        items.fold(0.0, (s, item) => s + item.sgstAmount),
      );
      final igst = IndianCurrency.roundMoney(
        items.fold(0.0, (s, item) => s + item.igstAmount),
      );
      final cess = IndianCurrency.roundMoney(
        items.fold(0.0, (s, item) => s + item.cessAmount),
      );
      final rawGrand = IndianCurrency.roundMoney(taxable + cgst + sgst + igst + cess);
      final roundedGrand = autoRoundOff ? rawGrand.roundToDouble() : rawGrand;
      final roundOff = IndianCurrency.roundMoney(roundedGrand - rawGrand);
      final effectivePaid = IndianCurrency.roundMoney(
        paidAmount.clamp(0.0, roundedGrand),
      );

      final ledgerEntryId = _uuid.v4();
      final isSale = invoiceType == VoucherType.saleInvoice;

      db.execute(
        '''
        INSERT INTO invoices (
          id, invoice_no, invoice_type, party_id, invoice_date, due_date,
          place_of_supply_code, gst_applied, is_interstate, is_tax_inclusive,
          subtotal, discount_amount, taxable_amount,
          cgst_total, sgst_total, igst_total, cess_total,
          round_off, grand_total, paid_amount, payment_mode, account_id,
          notes, ledger_entry_id, created_at, updated_at
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
        ''',
        [
          invoiceId,
          invoiceNo,
          invoiceType.value,
          partyId,
          invoiceDate.toIso8601String(),
          dueDate?.toIso8601String(),
          placeOfSupplyCode,
          gstApplied ? 1 : 0,
          isInterstate ? 1 : 0,
          isTaxInclusive ? 1 : 0,
          subtotal,
          IndianCurrency.roundMoney(extraDiscount),
          taxable,
          cgst,
          sgst,
          igst,
          cess,
          roundOff,
          roundedGrand,
          effectivePaid,
          paymentMode.value,
          accountId,
          notes.trim(),
          ledgerEntryId,
          nowStr,
          nowStr,
        ],
      );

      for (var i = 0; i < items.length; i++) {
        final item = items[i];
        db.execute(
          '''
          INSERT INTO invoice_items (
            id, invoice_id, sort_order, item_name, hsn_sac, quantity, unit,
            unit_price, discount_percent, gst_rate, cess_rate,
            taxable_value, cgst_amount, sgst_amount, igst_amount, cess_amount, line_total
          ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
          ''',
          [
            item.id.isEmpty ? _uuid.v4() : item.id,
            invoiceId,
            i,
            item.itemName.trim(),
            item.hsnSac.trim(),
            item.quantity,
            item.unit,
            item.unitPrice,
            item.discountPercent,
            item.gstRate,
            item.cessRate,
            item.taxableValue,
            item.cgstAmount,
            item.sgstAmount,
            item.igstAmount,
            item.cessAmount,
            item.lineTotal,
          ],
        );
      }

      // Post primary bill ledger entry on Party (Sale = Party Dr, Purchase = Party Cr).
      final itemSummary = items.length == 1
          ? items.first.itemName
          : '${items.first.itemName} + ${items.length - 1} more';
      final effectiveRate = taxable > 0
          ? IndianCurrency.roundMoney(((cgst + sgst + igst) / taxable) * 100)
          : 0.0;

      db.execute(
        '''
        INSERT INTO ledger_entries (
          id, voucher_no, voucher_type, entry_date, due_date,
          party_id, account_id, debit_amount, credit_amount, amount,
          taxable_amount, cgst_amount, sgst_amount, igst_amount, cess_amount,
          gst_rate, is_interstate, gst_applied,
          payment_mode, reference_no, category, narration, invoice_id,
          created_at, updated_at
        ) VALUES (?, ?, ?, ?, ?, ?, NULL, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
        ''',
        [
          ledgerEntryId,
          invoiceNo,
          invoiceType.value,
          invoiceDate.toIso8601String(),
          dueDate?.toIso8601String(),
          partyId,
          isSale ? roundedGrand : 0.0,
          isSale ? 0.0 : roundedGrand,
          roundedGrand,
          taxable,
          cgst,
          sgst,
          igst,
          cess,
          effectiveRate,
          isInterstate ? 1 : 0,
          gstApplied ? 1 : 0,
          PaymentMode.credit.value,
          invoiceNo,
          isSale ? 'Sales & Services' : 'Goods & Inventory',
          notes.trim().isNotEmpty ? notes.trim() : itemSummary,
          invoiceId,
          nowStr,
          nowStr,
        ],
      );

      // If immediate partial/full payment happened with the bill, auto-post Receipt/Payment!
      if (effectivePaid > 0.004) {
        final payType = isSale ? VoucherType.youGot : VoucherType.youGave;
        final payNo = _nextVoucherNumber(payType);
        final resolvedMode =
            paymentMode == PaymentMode.credit ? PaymentMode.cash : paymentMode;
        String? payAccountId = accountId;
        if (payAccountId == null) {
          final accts = getPaymentAccounts();
          if (accts.isNotEmpty) {
            payAccountId = accts
                .firstWhere(
                  (a) => resolvedMode == PaymentMode.cash
                      ? a.accountType == AccountType.cash
                      : a.accountType != AccountType.cash,
                  orElse: () => accts.first,
                )
                .id;
          }
        }
        db.execute(
          '''
          INSERT INTO ledger_entries (
            id, voucher_no, voucher_type, entry_date, party_id, account_id,
            debit_amount, credit_amount, amount,
            payment_mode, reference_no, category, narration, invoice_id,
            created_at, updated_at
          ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
          ''',
          [
            _uuid.v4(),
            payNo,
            payType.value,
            invoiceDate.toIso8601String(),
            partyId,
            payAccountId,
            isSale ? 0.0 : effectivePaid,
            isSale ? effectivePaid : 0.0,
            effectivePaid,
            resolvedMode.value,
            invoiceNo,
            isSale ? 'Customer Settlement' : 'Supplier Payment',
            'Payment against $invoiceNo',
            invoiceId,
            nowStr,
            nowStr,
          ],
        );
      }

      recordAuditEvent(
        eventType: 'INVOICE_CREATED',
        summary:
            '${invoiceType.label} $invoiceNo · ${IndianCurrency.format(roundedGrand)} (${gstApplied ? "GST" : "Non-GST"})',
        entityType: 'invoice',
        entityId: invoiceId,
      );
      return invoiceId;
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
    final where = partyId != null ? 'WHERE i.party_id = ?' : '';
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
  // Dashboard Analytics & Accounting Reports
  // ---------------------------------------------------------------------------

  DashboardStats getDashboardStats() {
    final parties = getPartySummaries();
    var totalReceivable = 0.0;
    var totalPayable = 0.0;
    var recCount = 0;
    var payCount = 0;
    final overdue = <PartySummary>[];

    for (final p in parties) {
      if (p.isReceivable) {
        totalReceivable += p.netBalance;
        recCount++;
        if (p.hasOverdue || p.isOverCreditLimit) {
          overdue.add(p);
        }
      } else if (p.isPayable) {
        totalPayable += p.netBalance.abs();
        payCount++;
      }
    }

    final accounts = getPaymentAccounts();
    final totalCashAndBank = accounts.fold(0.0, (s, a) => s + a.currentBalance);

    final now = DateTime.now();
    final monthStart = DateTime(now.year, now.month, 1).toIso8601String();
    final monthEnd = DateTime(now.year, now.month + 1, 0, 23, 59, 59).toIso8601String();

    final monthRow = db.select(
      '''
      SELECT
        COALESCE(SUM(CASE WHEN voucher_type IN ('you_got', 'cash_in') THEN amount ELSE 0 END), 0) AS inflow,
        COALESCE(SUM(CASE WHEN voucher_type IN ('you_gave', 'cash_out') THEN amount ELSE 0 END), 0) AS outflow,
        COALESCE(SUM(CASE WHEN voucher_type = 'sale_invoice' THEN amount ELSE 0 END), 0) AS sales,
        COALESCE(SUM(CASE WHEN voucher_type = 'purchase_bill' THEN amount ELSE 0 END), 0) AS purchases,
        COALESCE(SUM(CASE WHEN voucher_type = 'sale_invoice' AND gst_applied = 1 THEN cgst_amount + sgst_amount + igst_amount + cess_amount ELSE 0 END), 0) AS out_gst,
        COALESCE(SUM(CASE WHEN voucher_type = 'purchase_bill' AND gst_applied = 1 THEN cgst_amount + sgst_amount + igst_amount + cess_amount ELSE 0 END), 0) AS in_gst
      FROM ledger_entries
      WHERE entry_date >= ? AND entry_date <= ?;
      ''',
      [monthStart, monthEnd],
    ).first;

    // 6-month Cashflow history for chart
    final history = <MonthlyCashflowPoint>[];
    final monthFmt = DateFormat('MMM');
    for (var i = 5; i >= 0; i--) {
      final mDate = DateTime(now.year, now.month - i, 1);
      final mStart = DateTime(mDate.year, mDate.month, 1).toIso8601String();
      final mEnd =
          DateTime(mDate.year, mDate.month + 1, 0, 23, 59, 59).toIso8601String();
      final r = db.select(
        '''
        SELECT
          COALESCE(SUM(CASE WHEN voucher_type IN ('you_got', 'cash_in') THEN amount ELSE 0 END), 0) AS inflow,
          COALESCE(SUM(CASE WHEN voucher_type IN ('you_gave', 'cash_out') THEN amount ELSE 0 END), 0) AS outflow
        FROM ledger_entries
        WHERE entry_date >= ? AND entry_date <= ?;
        ''',
        [mStart, mEnd],
      ).first;
      history.add(
        MonthlyCashflowPoint(
          monthLabel: monthFmt.format(mDate),
          year: mDate.year,
          month: mDate.month,
          inflow: ((r['inflow'] as num?) ?? 0).toDouble(),
          outflow: ((r['outflow'] as num?) ?? 0).toDouble(),
        ),
      );
    }

    overdue.sort((a, b) => b.netBalance.compareTo(a.netBalance));

    return DashboardStats(
      totalReceivable: IndianCurrency.roundMoney(totalReceivable),
      totalPayable: IndianCurrency.roundMoney(totalPayable),
      receivablePartyCount: recCount,
      payablePartyCount: payCount,
      totalPartyCount: parties.length,
      totalCashAndBank: IndianCurrency.roundMoney(totalCashAndBank),
      monthInflow: ((monthRow['inflow'] as num?) ?? 0).toDouble(),
      monthOutflow: ((monthRow['outflow'] as num?) ?? 0).toDouble(),
      monthSales: ((monthRow['sales'] as num?) ?? 0).toDouble(),
      monthPurchases: ((monthRow['purchases'] as num?) ?? 0).toDouble(),
      outputGstThisMonth: ((monthRow['out_gst'] as num?) ?? 0).toDouble(),
      inputGstThisMonth: ((monthRow['in_gst'] as num?) ?? 0).toDouble(),
      cashflowHistory: history,
      overdueParties: overdue.take(6).toList(),
    );
  }

  List<AgingRow> getAgingReport({required bool receivables}) {
    final summaries = getPartySummaries().where(
      (s) => receivables ? s.isReceivable : s.isPayable,
    );
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final rows = <AgingRow>[];

    for (final s in summaries) {
      final balance = s.netBalance.abs();
      final entries = getEntries(partyId: s.party.id);
      var current = 0.0;
      var d1To30 = 0.0;
      var d31To60 = 0.0;
      var d60Plus = 0.0;
      var remaining = balance;
      var maxOverdue = 0;

      for (final e in entries) {
        if (remaining <= 0.004) break;
        final matchesSide = receivables ? e.isDebit : e.isCredit;
        if (!matchesSide) continue;
        final chunk = e.amount > remaining ? remaining : e.amount;
        remaining = IndianCurrency.roundMoney(remaining - chunk);
        final refDate = e.dueDate ?? e.entryDate;
        final age = today.difference(DateTime(refDate.year, refDate.month, refDate.day)).inDays;
        if (age > maxOverdue) maxOverdue = age;
        if (age <= 0) {
          current += chunk;
        } else if (age <= 30) {
          d1To30 += chunk;
        } else if (age <= 60) {
          d31To60 += chunk;
        } else {
          d60Plus += chunk;
        }
      }
      if (remaining > 0.004) {
        // Opening balance portion falls into 60+ days or current
        current += remaining;
      }

      rows.add(
        AgingRow(
          partySummary: s,
          currentAmount: IndianCurrency.roundMoney(current),
          days1To30: IndianCurrency.roundMoney(d1To30),
          days31To60: IndianCurrency.roundMoney(d31To60),
          days60Plus: IndianCurrency.roundMoney(d60Plus),
          maxOverdueDays: maxOverdue,
        ),
      );
    }

    rows.sort(
      (a, b) => b.partySummary.netBalance.abs().compareTo(
            a.partySummary.netBalance.abs(),
          ),
    );
    return rows;
  }

  ProfitAndLossReport getProfitAndLoss({DateTime? startDate, DateTime? endDate}) {
    final entries = getEntries(startDate: startDate, endDate: endDate);
    var sales = 0.0;
    var otherIncome = 0.0;
    var purchases = 0.0;
    var opExpenses = 0.0;
    final expCat = <String, double>{};
    final incCat = <String, double>{};

    for (final e in entries) {
      switch (e.voucherType) {
        case VoucherType.saleInvoice:
          final net = e.gstApplied ? e.taxableAmount : e.amount;
          sales += net;
          incCat[e.category] = (incCat[e.category] ?? 0) + net;
        case VoucherType.creditNote:
          sales -= e.amount;
        case VoucherType.cashIn:
          otherIncome += e.amount;
          incCat[e.category] = (incCat[e.category] ?? 0) + e.amount;
        case VoucherType.purchaseBill:
          final net = e.gstApplied ? e.taxableAmount : e.amount;
          purchases += net;
          expCat[e.category] = (expCat[e.category] ?? 0) + net;
        case VoucherType.debitNote:
          purchases -= e.amount;
        case VoucherType.cashOut:
          opExpenses += e.amount;
          expCat[e.category] = (expCat[e.category] ?? 0) + e.amount;
        default:
          break;
      }
    }

    return ProfitAndLossReport(
      totalSales: IndianCurrency.roundMoney(sales),
      otherIncome: IndianCurrency.roundMoney(otherIncome),
      totalPurchases: IndianCurrency.roundMoney(purchases),
      operatingExpenses: IndianCurrency.roundMoney(opExpenses),
      expenseByCategory: expCat,
      incomeByCategory: incCat,
    );
  }

  TrialBalanceReport getTrialBalance() {
    final rows = <TrialBalanceRow>[];

    // 1. Cash & Bank Accounts (Assets = Dr if positive, Cr if overdraft)
    for (final acct in getPaymentAccounts()) {
      if (acct.currentBalance.abs() < 0.01) continue;
      rows.add(
        TrialBalanceRow(
          accountName: acct.name,
          groupName: 'Cash & Bank Assets',
          debit: acct.currentBalance > 0 ? acct.currentBalance : 0,
          credit: acct.currentBalance < 0 ? acct.currentBalance.abs() : 0,
        ),
      );
    }

    // 2. Sundry Debtors & Sundry Creditors
    final parties = getPartySummaries();
    final debtors = parties
        .where((p) => p.isReceivable)
        .fold(0.0, (s, p) => s + p.netBalance);
    final creditors = parties
        .where((p) => p.isPayable)
        .fold(0.0, (s, p) => s + p.netBalance.abs());

    if (debtors > 0.01) {
      rows.add(
        TrialBalanceRow(
          accountName: 'Sundry Debtors (Receivables)',
          groupName: 'Current Assets',
          debit: IndianCurrency.roundMoney(debtors),
          credit: 0,
        ),
      );
    }
    if (creditors > 0.01) {
      rows.add(
        TrialBalanceRow(
          accountName: 'Sundry Creditors (Payables)',
          groupName: 'Current Liabilities',
          debit: 0,
          credit: IndianCurrency.roundMoney(creditors),
        ),
      );
    }

    // 3. Income, Expenses, Purchases & Sales
    final pnl = getProfitAndLoss();
    if (pnl.totalSales > 0.01) {
      rows.add(
        TrialBalanceRow(
          accountName: 'Sales Account',
          groupName: 'Direct Income',
          debit: 0,
          credit: pnl.totalSales,
        ),
      );
    }
    if (pnl.otherIncome > 0.01) {
      rows.add(
        TrialBalanceRow(
          accountName: 'Direct Cash / Other Income',
          groupName: 'Indirect Income',
          debit: 0,
          credit: pnl.otherIncome,
        ),
      );
    }
    if (pnl.totalPurchases > 0.01) {
      rows.add(
        TrialBalanceRow(
          accountName: 'Purchase Account',
          groupName: 'Direct Expenses',
          debit: pnl.totalPurchases,
          credit: 0,
        ),
      );
    }
    if (pnl.operatingExpenses > 0.01) {
      rows.add(
        TrialBalanceRow(
          accountName: 'Operating Expenses',
          groupName: 'Indirect Expenses',
          debit: pnl.operatingExpenses,
          credit: 0,
        ),
      );
    }

    // 4. GST Duties & Taxes
    final gst = getGstSummary();
    if (gst.totalOutputTax > 0.01) {
      rows.add(
        TrialBalanceRow(
          accountName: 'Output GST Payable',
          groupName: 'Duties & Taxes',
          debit: 0,
          credit: IndianCurrency.roundMoney(gst.totalOutputTax),
        ),
      );
    }
    if (gst.totalInputTax > 0.01) {
      rows.add(
        TrialBalanceRow(
          accountName: 'Input GST Credit (ITC)',
          groupName: 'Duties & Taxes',
          debit: IndianCurrency.roundMoney(gst.totalInputTax),
          credit: 0,
        ),
      );
    }

    // 5. Capital / Opening Equity balancing account
    final rawDr = rows.fold(0.0, (s, r) => s + r.debit);
    final rawCr = rows.fold(0.0, (s, r) => s + r.credit);
    final diff = IndianCurrency.roundMoney(rawDr - rawCr);
    if (diff.abs() >= 0.01) {
      rows.add(
        TrialBalanceRow(
          accountName: 'Capital & Opening Equity Reserve',
          groupName: 'Capital Account',
          debit: diff < 0 ? diff.abs() : 0,
          credit: diff > 0 ? diff : 0,
        ),
      );
    }

    final totalDr = IndianCurrency.roundMoney(
      rows.fold(0.0, (s, r) => s + r.debit),
    );
    final totalCr = IndianCurrency.roundMoney(
      rows.fold(0.0, (s, r) => s + r.credit),
    );

    return TrialBalanceReport(
      rows: rows,
      totalDebit: totalDr,
      totalCredit: totalCr,
    );
  }

  GstSummaryReport getGstSummary({DateTime? startDate, DateTime? endDate}) {
    final clauses = <String>['i.gst_applied = 1'];
    final args = <Object?>[];
    if (startDate != null) {
      clauses.add('i.invoice_date >= ?');
      args.add(
        DateTime(startDate.year, startDate.month, startDate.day).toIso8601String(),
      );
    }
    if (endDate != null) {
      clauses.add('i.invoice_date <= ?');
      args.add(
        DateTime(endDate.year, endDate.month, endDate.day, 23, 59, 59)
            .toIso8601String(),
      );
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

    var outTaxable = 0.0, outCgst = 0.0, outSgst = 0.0, outIgst = 0.0, outCess = 0.0;
    var b2bTaxable = 0.0, b2cTaxable = 0.0;
    var outCount = 0;

    var inTaxable = 0.0, inCgst = 0.0, inSgst = 0.0, inIgst = 0.0, inCess = 0.0;
    var inCount = 0;

    for (final r in invRows) {
      final type = r['invoice_type'] as String;
      final taxable = ((r['taxable_amount'] as num?) ?? 0).toDouble();
      final cgst = ((r['cgst_total'] as num?) ?? 0).toDouble();
      final sgst = ((r['sgst_total'] as num?) ?? 0).toDouble();
      final igst = ((r['igst_total'] as num?) ?? 0).toDouble();
      final cess = ((r['cess_total'] as num?) ?? 0).toDouble();
      final gstin = ((r['party_gstin'] as String?) ?? '').trim();

      if (type == VoucherType.saleInvoice.value) {
        outCount++;
        outTaxable += taxable;
        outCgst += cgst;
        outSgst += sgst;
        outIgst += igst;
        outCess += cess;
        if (gstin.isNotEmpty) {
          b2bTaxable += taxable;
        } else {
          b2cTaxable += taxable;
        }
      } else if (type == VoucherType.purchaseBill.value) {
        inCount++;
        inTaxable += taxable;
        inCgst += cgst;
        inSgst += sgst;
        inIgst += igst;
        inCess += cess;
      }
    }

    // Rate-wise buckets & HSN summary from invoice_items
    final itemRows = db.select(
      '''
      SELECT it.*, i.invoice_type
      FROM invoice_items it
      INNER JOIN invoices i ON i.id = it.invoice_id
      $where;
      ''',
      args,
    );

    final outBuckets = <double, List<double>>{};
    final inBuckets = <double, List<double>>{};
    final hsnMap = <String, List<dynamic>>{};

    for (final r in itemRows) {
      final type = r['invoice_type'] as String;
      final rate = ((r['gst_rate'] as num?) ?? 0).toDouble();
      final taxVal = ((r['taxable_value'] as num?) ?? 0).toDouble();
      final cgst = ((r['cgst_amount'] as num?) ?? 0).toDouble();
      final sgst = ((r['sgst_amount'] as num?) ?? 0).toDouble();
      final igst = ((r['igst_amount'] as num?) ?? 0).toDouble();
      final cess = ((r['cess_amount'] as num?) ?? 0).toDouble();

      final target =
          type == VoucherType.saleInvoice.value ? outBuckets : inBuckets;
      final acc = target.putIfAbsent(rate, () => [0.0, 0.0, 0.0, 0.0, 0.0, 0.0]);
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
        final qty = ((r['quantity'] as num?) ?? 0).toDouble();
        final h = hsnMap.putIfAbsent(key, () => [0.0, unit, 0.0, 0.0, 0.0, 0.0, 0.0]);
        h[0] = (h[0] as double) + qty;
        h[2] = (h[2] as double) + taxVal;
        h[3] = (h[3] as double) + cgst;
        h[4] = (h[4] as double) + sgst;
        h[5] = (h[5] as double) + igst;
        h[6] = (h[6] as double) + cess;
      }
    }

    List<GstRateBucket> mapBuckets(Map<double, List<double>> m) {
      final keys = m.keys.toList()..sort();
      return keys.map((rate) {
        final v = m[rate]!;
        return GstRateBucket(
          rate: rate,
          taxableValue: IndianCurrency.roundMoney(v[0]),
          cgst: IndianCurrency.roundMoney(v[1]),
          sgst: IndianCurrency.roundMoney(v[2]),
          igst: IndianCurrency.roundMoney(v[3]),
          cess: IndianCurrency.roundMoney(v[4]),
          invoiceCount: v[5].toInt(),
        );
      }).toList();
    }

    final hsnRows = hsnMap.entries.map((e) {
      final v = e.value;
      return HsnSummaryRow(
        hsnSac: e.key,
        quantity: v[0] as double,
        unit: v[1] as String,
        taxableValue: IndianCurrency.roundMoney(v[2] as double),
        cgst: IndianCurrency.roundMoney(v[3] as double),
        sgst: IndianCurrency.roundMoney(v[4] as double),
        igst: IndianCurrency.roundMoney(v[5] as double),
        cess: IndianCurrency.roundMoney(v[6] as double),
      );
    }).toList()
      ..sort((a, b) => b.taxableValue.compareTo(a.taxableValue));

    return GstSummaryReport(
      outwardTaxable: IndianCurrency.roundMoney(outTaxable),
      outwardCgst: IndianCurrency.roundMoney(outCgst),
      outwardSgst: IndianCurrency.roundMoney(outSgst),
      outwardIgst: IndianCurrency.roundMoney(outIgst),
      outwardCess: IndianCurrency.roundMoney(outCess),
      b2bTaxable: IndianCurrency.roundMoney(b2bTaxable),
      b2cTaxable: IndianCurrency.roundMoney(b2cTaxable),
      outwardInvoiceCount: outCount,
      inwardTaxable: IndianCurrency.roundMoney(inTaxable),
      inwardCgst: IndianCurrency.roundMoney(inCgst),
      inwardSgst: IndianCurrency.roundMoney(inSgst),
      inwardIgst: IndianCurrency.roundMoney(inIgst),
      inwardCess: IndianCurrency.roundMoney(inCess),
      inwardInvoiceCount: inCount,
      outwardRateBuckets: mapBuckets(outBuckets),
      inwardRateBuckets: mapBuckets(inBuckets),
      hsnRows: hsnRows,
    );
  }

  // ---------------------------------------------------------------------------
  // Vault Counts & Audit Trail
  // ---------------------------------------------------------------------------

  Map<String, int> getVaultCounts() {
    final p = (db.select('SELECT COUNT(*) AS c FROM parties WHERE is_archived = 0;').first['c'] as num).toInt();
    final e = (db.select('SELECT COUNT(*) AS c FROM ledger_entries;').first['c'] as num).toInt();
    final i = (db.select('SELECT COUNT(*) AS c FROM invoices;').first['c'] as num).toInt();
    final a = (db.select('SELECT COUNT(*) AS c FROM payment_accounts WHERE is_archived = 0;').first['c'] as num).toInt();
    return {'parties': p, 'entries': e, 'invoices': i, 'accounts': a};
  }

  void recordAuditEvent({
    required String eventType,
    required String summary,
    String? entityType,
    String? entityId,
  }) {
    db.execute(
      '''
      INSERT INTO audit_logs (id, event_type, summary, entity_type, entity_id, created_at)
      VALUES (?, ?, ?, ?, ?, ?);
      ''',
      [
        _uuid.v4(),
        eventType,
        summary,
        entityType,
        entityId,
        DateTime.now().toIso8601String(),
      ],
    );
  }

  List<AuditLogEntry> getAuditLogs({int limit = 60}) {
    final rows = db.select(
      'SELECT * FROM audit_logs ORDER BY created_at DESC LIMIT ?;',
      [limit],
    );
    return rows.map(AuditLogEntry.fromRow).toList();
  }
}
