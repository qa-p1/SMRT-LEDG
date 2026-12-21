import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:smrt_ledger/core/constants/accounting_constants.dart';
import 'package:smrt_ledger/core/crypto/recovery_key.dart';
import 'package:smrt_ledger/core/crypto/smrt_vault_codec.dart';
import 'package:smrt_ledger/core/database/ledger_database.dart';
import 'package:smrt_ledger/core/database/schema.dart';
import 'package:smrt_ledger/core/models/invoice.dart';
import 'package:smrt_ledger/core/models/money.dart';
import 'package:smrt_ledger/core/storage/sqlite_engine.dart';
import 'package:smrt_ledger/core/storage/vault_file_store.dart';
import 'package:smrt_ledger/core/storage/vault_file_store_io.dart' as io_store;
import 'package:smrt_ledger/core/utils/date_helpers.dart';
import 'package:sqlite3/common.dart';

/// Builds a realistic legacy v0.1 (`REAL` money) SQLite DB in memory to test §3.1/§3.3 v1→v2 migration.
void _seedLegacyV1Database(CommonDatabase db) {
  db.execute('''
    CREATE TABLE business_profile (
      id INTEGER PRIMARY KEY CHECK (id = 1),
      business_name TEXT NOT NULL,
      owner_name TEXT NOT NULL DEFAULT '',
      phone TEXT NOT NULL DEFAULT '',
      email TEXT NOT NULL DEFAULT '',
      address TEXT NOT NULL DEFAULT '',
      city TEXT NOT NULL DEFAULT '',
      state_code TEXT NOT NULL DEFAULT '27',
      gstin TEXT NOT NULL DEFAULT '',
      pan TEXT NOT NULL DEFAULT '',
      upi_id TEXT NOT NULL DEFAULT '',
      gst_enabled INTEGER NOT NULL DEFAULT 1,
      currency_symbol TEXT NOT NULL DEFAULT '₹',
      indian_numbering INTEGER NOT NULL DEFAULT 1,
      financial_year TEXT NOT NULL DEFAULT '2025-26',
      invoice_prefix TEXT NOT NULL DEFAULT 'INV',
      purchase_prefix TEXT NOT NULL DEFAULT 'PUR',
      payment_prefix TEXT NOT NULL DEFAULT 'PMT',
      receipt_prefix TEXT NOT NULL DEFAULT 'RCP',
      terms_and_notes TEXT NOT NULL DEFAULT '',
      created_at TEXT NOT NULL,
      updated_at TEXT NOT NULL
    );
    CREATE TABLE payment_accounts (
      id TEXT PRIMARY KEY,
      name TEXT NOT NULL,
      account_type TEXT NOT NULL,
      account_number TEXT NOT NULL DEFAULT '',
      ifsc_code TEXT NOT NULL DEFAULT '',
      upi_id TEXT NOT NULL DEFAULT '',
      opening_balance REAL NOT NULL DEFAULT 0,
      is_default INTEGER NOT NULL DEFAULT 0,
      is_archived INTEGER NOT NULL DEFAULT 0,
      created_at TEXT NOT NULL
    );
    CREATE TABLE parties (
      id TEXT PRIMARY KEY,
      name TEXT NOT NULL,
      party_type TEXT NOT NULL DEFAULT 'customer',
      phone TEXT NOT NULL DEFAULT '',
      email TEXT NOT NULL DEFAULT '',
      address TEXT NOT NULL DEFAULT '',
      city TEXT NOT NULL DEFAULT '',
      state_code TEXT NOT NULL DEFAULT '27',
      gstin TEXT NOT NULL DEFAULT '',
      pan TEXT NOT NULL DEFAULT '',
      opening_balance REAL NOT NULL DEFAULT 0,
      credit_limit REAL NOT NULL DEFAULT 0,
      credit_days INTEGER NOT NULL DEFAULT 30,
      category TEXT NOT NULL DEFAULT 'General',
      notes TEXT NOT NULL DEFAULT '',
      is_archived INTEGER NOT NULL DEFAULT 0,
      created_at TEXT NOT NULL,
      updated_at TEXT NOT NULL
    );
    CREATE TABLE invoices (
      id TEXT PRIMARY KEY,
      invoice_no TEXT NOT NULL,
      invoice_type TEXT NOT NULL,
      party_id TEXT NOT NULL,
      invoice_date TEXT NOT NULL,
      due_date TEXT,
      place_of_supply_code TEXT NOT NULL DEFAULT '27',
      gst_applied INTEGER NOT NULL DEFAULT 1,
      is_interstate INTEGER NOT NULL DEFAULT 0,
      is_tax_inclusive INTEGER NOT NULL DEFAULT 0,
      subtotal REAL NOT NULL DEFAULT 0,
      discount_amount REAL NOT NULL DEFAULT 0,
      taxable_amount REAL NOT NULL DEFAULT 0,
      cgst_amount REAL NOT NULL DEFAULT 0,
      sgst_amount REAL NOT NULL DEFAULT 0,
      igst_amount REAL NOT NULL DEFAULT 0,
      round_off REAL NOT NULL DEFAULT 0,
      grand_total REAL NOT NULL DEFAULT 0,
      paid_amount REAL NOT NULL DEFAULT 0,
      status TEXT NOT NULL DEFAULT 'sent',
      notes TEXT NOT NULL DEFAULT '',
      created_at TEXT NOT NULL
    );
    CREATE TABLE invoice_items (
      id TEXT PRIMARY KEY,
      invoice_id TEXT NOT NULL,
      item_name TEXT NOT NULL,
      hsn_sac TEXT NOT NULL DEFAULT '',
      quantity REAL NOT NULL DEFAULT 1,
      unit TEXT NOT NULL DEFAULT 'PCS',
      unit_price REAL NOT NULL DEFAULT 0,
      discount_percent REAL NOT NULL DEFAULT 0,
      gst_rate REAL NOT NULL DEFAULT 0,
      taxable_value REAL NOT NULL DEFAULT 0,
      cgst_amount REAL NOT NULL DEFAULT 0,
      sgst_amount REAL NOT NULL DEFAULT 0,
      igst_amount REAL NOT NULL DEFAULT 0,
      line_total REAL NOT NULL DEFAULT 0
    );
    CREATE TABLE ledger_entries (
      id TEXT PRIMARY KEY,
      voucher_no TEXT NOT NULL,
      voucher_type TEXT NOT NULL,
      entry_date TEXT NOT NULL,
      due_date TEXT,
      party_id TEXT,
      account_id TEXT,
      to_account_id TEXT,
      invoice_id TEXT,
      debit_amount REAL NOT NULL DEFAULT 0,
      credit_amount REAL NOT NULL DEFAULT 0,
      amount REAL NOT NULL DEFAULT 0,
      taxable_amount REAL NOT NULL DEFAULT 0,
      cgst_amount REAL NOT NULL DEFAULT 0,
      sgst_amount REAL NOT NULL DEFAULT 0,
      igst_amount REAL NOT NULL DEFAULT 0,
      gst_rate REAL NOT NULL DEFAULT 0,
      gst_applied INTEGER NOT NULL DEFAULT 0,
      payment_mode TEXT NOT NULL DEFAULT 'cash',
      reference_no TEXT NOT NULL DEFAULT '',
      category TEXT NOT NULL DEFAULT 'General',
      narration TEXT NOT NULL DEFAULT '',
      created_at TEXT NOT NULL,
      updated_at TEXT NOT NULL
    );
    CREATE TABLE audit_logs (
      id TEXT PRIMARY KEY,
      event_type TEXT NOT NULL,
      summary TEXT NOT NULL,
      created_at TEXT NOT NULL
    );
  ''');

  const now = '2025-10-15T10:00:00.000Z';
  db.execute(
    "INSERT INTO business_profile (id, business_name, owner_name, state_code, gst_enabled, financial_year, created_at, updated_at) VALUES (1, 'Legacy Kirana & Wholesale', 'Ramesh', '27', 1, '2025-26', ?, ?);",
    [now, now],
  );
  db.execute(
    "INSERT INTO payment_accounts (id, name, account_type, opening_balance, is_default, created_at) VALUES ('acct_cash', 'Cash Counter', 'cash', 15250.75, 1, ?);",
    [now],
  );
  db.execute(
    "INSERT INTO parties (id, name, party_type, state_code, opening_balance, created_at, updated_at) VALUES ('p1', 'Sharma Provisions', 'customer', '27', 1200.50, ?, ?);",
    [now, now],
  );
  db.execute(
    "INSERT INTO parties (id, name, party_type, state_code, opening_balance, created_at, updated_at) VALUES ('p2', 'Deccan Mill Suppliers', 'supplier', '27', -3400.25, ?, ?);",
    [now, now],
  );
  // Legacy entries with fractional paise
  db.execute(
    "INSERT INTO ledger_entries (id, voucher_no, voucher_type, entry_date, party_id, account_id, debit_amount, credit_amount, amount, payment_mode, category, narration, created_at, updated_at) VALUES ('e1', 'VCH-001', 'you_gave', '2025-10-16T00:00:00.000Z', 'p1', 'acct_cash', 450.30, 0, 450.30, 'cash', 'Udhaar', 'Goods given', ?, ?);",
    [now, now],
  );
  db.execute(
    "INSERT INTO ledger_entries (id, voucher_no, voucher_type, entry_date, party_id, account_id, debit_amount, credit_amount, amount, payment_mode, category, narration, created_at, updated_at) VALUES ('e2', 'VCH-002', 'you_got', '2025-10-17T00:00:00.000Z', 'p1', 'acct_cash', 0, 200.10, 200.10, 'upi', 'Collection', 'Part payment', ?, ?);",
    [now, now],
  );
  db.execute(
    "INSERT INTO ledger_entries (id, voucher_no, voucher_type, entry_date, party_id, account_id, debit_amount, credit_amount, amount, payment_mode, category, narration, created_at, updated_at) VALUES ('e3', 'VCH-003', 'cash_out', '2025-10-18T00:00:00.000Z', NULL, 'acct_cash', 0, 99.95, 99.95, 'cash', 'Electricity', 'Shop bill', ?, ?);",
    [now, now],
  );
}

void main() {
  group('§3.1 & §3.9 Money (Integer Paise) & GST Rounding Rules', () {
    test('0.1 + 0.2 == 0.30 with zero floating-point drift', () {
      final a = Money.parse('0.1');
      final b = Money.parse('0.2');
      final c = Money.parse('0.3');
      expect(a.paise, 10);
      expect(b.paise, 20);
      expect(a + b, c);
      expect((a + b).format(), '₹0.30');

      // Sum 1,000 × ₹0.07 == ₹70.00 exactly
      var acc = Money.zero;
      for (var i = 0; i < 1000; i++) {
        acc += Money.parse('0.07');
      }
      expect(acc, Money.rupees(70));
    });

    test('GST split on odd amounts guarantees CGST + SGST == total tax exactly (§3.9 & §5 #1)', () {
      // ₹99.99 @ 18% intra-state: 9999 * 1800 / 10000 = 1799.82 -> 1800 paise (₹18.00)
      final split1 = Money.parse('99.99').calculateGst(
        gstRateBps: 1800,
        isInterstate: false,
      );
      expect(split1.totalTax.paise, 1800);
      expect(split1.cgst + split1.sgst, split1.totalTax);
      expect(split1.cgst.paise, 900);
      expect(split1.sgst.paise, 900);

      // Awkward odd-paisa total tax: ₹100.03 @ 18% -> 10003 * 1800 / 10000 = 1800.54 -> 1801 paise!
      // Splitting 1801 paise: CGST = 901, SGST = 900, sum MUST equal 1801 exactly!
      final split2 = Money.parse('100.03').calculateGst(
        gstRateBps: 1800,
        isInterstate: false,
      );
      expect(split2.totalTax.paise, 1801);
      expect(split2.cgst + split2.sgst, split2.totalTax);
      expect((split2.cgst.paise - split2.sgst.paise).abs(), lessThanOrEqualTo(1));
      expect(split2.igst, Money.zero);

      // ₹33.33 @ 5% intra-state: 3333 * 500 / 10000 = 166.65 -> 167 paise!
      final split3 = Money.parse('33.33').calculateGst(
        gstRateBps: 500,
        isInterstate: false,
      );
      expect(split3.totalTax.paise, 167);
      expect(split3.cgst + split3.sgst, split3.totalTax);
      expect(Money.parse('33.33') + split3.totalTax, Money.paise(3333 + 167));

      // Tax-inclusive reverse extraction on ₹118.00 @ 18%
      final taxableEx = Money.parse('118.00').extractTaxableFromInclusive(1800);
      final incl = taxableEx.calculateGst(
        gstRateBps: 1800,
        isInterstate: false,
      );
      expect(taxableEx, Money.rupees(100));
      expect(incl.totalTax, Money.rupees(18));
      expect(incl.cgst + incl.sgst, incl.totalTax);
      expect(taxableEx + incl.totalTax, Money.rupees(118));
    });

    test('per-line GST summed with explicit invoice round-off field', () async {
      final session = await SmrtSqliteEngine.openEmpty();
      final ledger = LedgerDatabase(session.db);
      ledger.initializeNewVault(businessName: 'RoundOff Test', stateCode: '27');
      final pId = ledger.saveParty(name: 'Odd Customer', stateCode: '27');

      final invId = ledger.createInvoice(
        invoiceType: VoucherType.saleInvoice,
        partyId: pId,
        invoiceDate: DateTime(2026, 5, 10),
        placeOfSupplyCode: '27',
        gstApplied: true,
        isInterstate: false,
        autoRoundOff: true,
        items: [
          InvoiceLineItem.calculate(
            id: 'l1',
            itemName: 'Widget A',
            quantity: QtyMilli.one,
            unitPrice: Money.parse('100.03'),
            gstRate: const RateBps(1800),
            gstApplied: true,
            isInterstate: false,
            isTaxInclusive: false,
          ),
        ],
      );
      final inv = ledger.getInvoiceById(invId)!;
      // 100.03 + 18.01 = 118.04 -> round-off = -0.04 -> grandTotal = 118.00
      expect(inv.taxableAmount, Money.parse('100.03'));
      expect(inv.cgstTotal + inv.sgstTotal, Money.paise(1801));
      expect(inv.roundOff, Money.paise(-4));
      expect(inv.grandTotal, Money.rupees(118));
      expect(ledger.getTrialBalance().isBalanced, isTrue);
      session.disposeAndWipe();
    });
  });

  group('§3.3 & §3.9 File Format v2 (Argon2id, Key Wrapping, Recovery Key, v1→v2, Error Handling)', () {
    test('password change re-wraps ONLY DEK slot without re-encrypting payload; old password fails; Recovery Key unlocks', () async {
      final session = await SmrtSqliteEngine.openEmpty();
      final ledger = LedgerDatabase(session.db);
      ledger.initializeNewVault(businessName: 'Crypto Vault Co', stateCode: '27');
      final sqliteBytes = session.exportSqliteBytes();
      session.disposeAndWipe();

      final recoveryPhrase = VaultRecoveryKey.generatePhrase();
      expect(recoveryPhrase.split(' ').length, 24);
      expect(VaultRecoveryKey.looksValid(recoveryPhrase), isTrue);

      final sk = await SmrtVaultCodec.createNewSessionKey(
        password: 'OldPassword#1',
        recoveryKeyPhrase: recoveryPhrase,
        params: Argon2Params.testFast,
      );
      final now = DateTime.now().toUtc();
      final v2Original = await SmrtVaultCodec.encryptV2(
        sqliteBytes: sqliteBytes,
        sessionKey: sk,
        metadata: VaultEncryptedMetadata(
          businessName: 'Crypto Vault Co',
          schemaVersion: 2,
          appVersion: '0.2.0',
          revision: 1,
          lastSavedDevice: 'DeviceA',
          lastSavedAt: now,
          createdAt: now,
        ),
      );

      // Re-wrap key slots in place with new password
      final (v2Rotated, newKey) = await SmrtVaultCodec.rewrapKeySlotsInPlace(
        existingV2Bytes: v2Original,
        currentSessionKey: sk,
        newPassword: 'NewPassword#2',
      );
      sk.wipe();

      // Verify payload ciphertext + GCM tag bytes (after fixed header 52 + 2*96 key slots = 244) are BIT-FOR-BIT IDENTICAL!
      const payloadOffset = 52 + 2 * VaultKeySlot.byteLength;
      expect(v2Rotated.sublist(payloadOffset), equals(v2Original.sublist(payloadOffset)));

      // Old password MUST fail
      await expectLater(
        () => SmrtVaultCodec.decrypt(
          fileBytes: v2Rotated,
          passwordOrRecoveryKey: 'OldPassword#1',
        ),
        throwsA(isA<VaultCryptoException>().having((e) => e.isWrongPassword, 'isWrongPassword', true)),
      );

      // New password succeeds
      final decByNewPass = await SmrtVaultCodec.decrypt(
        fileBytes: v2Rotated,
        passwordOrRecoveryKey: 'NewPassword#2',
      );
      expect(decByNewPass.unlockedWithRecoveryKey, isFalse);
      expect(decByNewPass.metadata.businessName, 'Crypto Vault Co');
      decByNewPass.sessionKey.wipe();

      // 24-word Recovery Key unlocks the exact same data key (even with uppercase / extra whitespace)
      final decByRecovery = await SmrtVaultCodec.decrypt(
        fileBytes: v2Rotated,
        passwordOrRecoveryKey: '  ${recoveryPhrase.toUpperCase()}  ',
      );
      expect(decByRecovery.unlockedWithRecoveryKey, isTrue);
      expect(decByRecovery.sqliteBytes, equals(sqliteBytes));
      decByRecovery.sessionKey.wipe();
      newKey.wipe();
    });

    test('v1 → v2 migration preserves exact totals to the paisa and writes .v1.bak backup', () async {
      final tmpDir = await Directory.systemTemp.createTemp('smrt_v1_mig_');
      try {
        // 1. Build real v1 SQLite database + legacy v1 .smrtledg file
        final v1Session = await SmrtSqliteEngine.openEmpty();
        _seedLegacyV1Database(v1Session.db);
        expect(LedgerSchema.detectSchemaVersion(v1Session.db), 1);
        final v1SqliteBytes = v1Session.exportSqliteBytes();
        v1Session.disposeAndWipe();

        final v1FileBytes = await SmrtVaultCodec.encryptLegacyV1ForTest(
          sqliteBytes: v1SqliteBytes,
          password: 'legacyPass123',
          displayName: 'Legacy Kirana & Wholesale',
          iterations: 1000,
        );
        final v1Path = p.join(tmpDir.path, 'legacy.smrtledg');
        await File(v1Path).writeAsBytes(v1FileBytes, flush: true);

        // 2. Decrypt v1 container (verify wrong password rejected & tampered rejected)
        await expectLater(
          () => SmrtVaultCodec.decrypt(
            fileBytes: v1FileBytes,
            passwordOrRecoveryKey: 'wrong',
          ),
          throwsA(isA<VaultCryptoException>().having((e) => e.isWrongPassword, 'isWrongPassword', true)),
        );
        final tamperedV1 = Uint8List.fromList(v1FileBytes);
        tamperedV1[tamperedV1.length - 5] ^= 0xFF;
        await expectLater(
          () => SmrtVaultCodec.decrypt(
            fileBytes: tamperedV1,
            passwordOrRecoveryKey: 'legacyPass123',
          ),
          throwsA(isA<VaultCryptoException>()),
        );

        final decryptedV1 = await SmrtVaultCodec.decrypt(
          fileBytes: v1FileBytes,
          passwordOrRecoveryKey: 'legacyPass123',
        );
        expect(decryptedV1.needsFormatUpgrade, isTrue);

        // 3. Open in memory & run verified v1 -> v2 schema migration
        final migratedSession =
            await SmrtSqliteEngine.openFromBytes(decryptedV1.sqliteBytes);
        LedgerSchema.prepareForUse(migratedSession.db);
        expect(LedgerSchema.detectSchemaVersion(migratedSession.db), kLedgerSchemaVersion);

        final ledger = LedgerDatabase(migratedSession.db);
        // p1: opening 1200.50 + 450.30 Dr - 200.10 Cr = 1450.70 Dr (145070 paise)
        expect(ledger.getPartySummary('p1')!.netBalance, Money.parse('1450.70'));
        // p2: opening -3400.25 (340025 Cr)
        expect(ledger.getPartySummary('p2')!.netBalance, Money.parse('-3400.25'));
        // Cash: opening 15250.75 - 450.30 (you_gave) + 200.10 (you_got) - 99.95 (cash_out) = 14900.60
        expect(
          ledger.getPaymentAccounts().firstWhere((a) => a.id == 'acct_cash').currentBalance,
          Money.parse('14900.60'),
        );
        expect(ledger.getTrialBalance().isBalanced, isTrue);

        // 4. Verify .v1.bak backup preserves original v1 bytes byte-for-byte
        final ref = VaultFileRef(
          id: v1Path,
          fileName: 'legacy.smrtledg',
          displayName: 'Legacy Kirana & Wholesale',
          locationHint: tmpDir.path,
          sizeBytes: v1FileBytes.length,
          lastModified: DateTime.now(),
        );
        final bakPath = await io_store.saveV1Backup(ref, v1FileBytes);
        expect(bakPath.endsWith('.v1.bak'), isTrue);
        expect(await File(bakPath).readAsBytes(), equals(v1FileBytes));

        decryptedV1.sessionKey.wipe();
        migratedSession.disposeAndWipe();
      } finally {
        await tmpDir.delete(recursive: true);
      }
    });

    test('wrong password, truncated file, random file, and newer format version give clear messages without crashing (§5 #16)', () async {
      // Truncated file (< 16 bytes)
      expect(
        () => SmrtVaultCodec.inspectHeader(Uint8List.fromList([1, 2, 3, 4])),
        throwsA(isA<VaultCryptoException>().having((e) => e.isTruncated, 'isTruncated', true)),
      );

      // Random file renamed to .smrtledg
      final randomBytes = Uint8List.fromList(List.generate(512, (i) => (i * 37) & 0xFF));
      expect(
        () => SmrtVaultCodec.inspectHeader(randomBytes),
        throwsA(isA<VaultCryptoException>().having((e) => e.isInvalidFormat, 'isInvalidFormat', true)),
      );

      // File from newer app version (version = 99)
      final futureHeader = Uint8List(256);
      final magic = 'SMRTLEDG'.codeUnits;
      futureHeader.setRange(0, 8, magic);
      ByteData.sublistView(futureHeader).setUint16(8, 99, Endian.big);
      expect(
        () => SmrtVaultCodec.inspectHeader(futureHeader),
        throwsA(
          isA<VaultCryptoException>()
              .having((e) => e.isNewerVersion, 'isNewerVersion', true)
              .having((e) => e.message, 'message', contains('newer version')),
        ),
      );
    });
  });

  group('§3.2, §3.6 & §3.9 Non-Destructive Financial Integrity, Versioning, Recycle Bin & Period Lock', () {
    test('refuses deleting party with entries, supports Archive, Recycle Bin soft-delete/restore, and Edit Version History', () async {
      final session = await SmrtSqliteEngine.openEmpty();
      final ledger = LedgerDatabase(session.db);
      ledger.initializeNewVault(businessName: 'Integrity Co', stateCode: '27');

      final pId = ledger.saveParty(name: 'Mehta Textiles', stateCode: '27');
      final unusedId = ledger.saveParty(name: 'Unused Party', stateCode: '27');

      // Unused party CAN be deleted
      ledger.deleteParty(unusedId);
      expect(ledger.getPartySummary(unusedId), isNull);

      // Add entry to Mehta Textiles -> hard delete MUST throw FinancialIntegrityException
      final entryId = ledger.addLedgerEntry(
        voucherType: VoucherType.youGave,
        partyId: pId,
        amount: Money.rupees(5000),
        entryDate: DateTime(2026, 6, 10),
        narration: 'Initial udhaar',
      );
      expect(
        () => ledger.deleteParty(pId),
        throwsA(isA<FinancialIntegrityException>()),
      );

      // Edit creates version history snapshot and updates balance
      ledger.updateLedgerEntry(
        id: entryId,
        amount: Money.rupees(6500),
        entryDate: DateTime(2026, 6, 10),
        paymentMode: PaymentMode.cash,
        referenceNo: 'REF-1',
        category: 'Udhaar',
        narration: 'Corrected amount',
        reason: 'Typo fix',
      );
      expect(ledger.getPartySummary(pId)!.netBalance, Money.rupees(6500));
      final versions = ledger.getEntityVersions('voucher', entryId);
      expect(versions.length, 2);
      expect(versions.any((v) => v.version == 2 && v.reason == 'Typo fix'), isTrue);

      // Soft-delete excludes from balances & appears in Recycle Bin
      ledger.deleteLedgerEntry(entryId, reason: 'Duplicate check');
      expect(ledger.getPartySummary(pId)!.netBalance, Money.zero);
      expect(ledger.getRecycleBinEntries().map((e) => e.id), contains(entryId));

      // Restoring from Recycle Bin brings balance right back!
      ledger.restoreLedgerEntry(entryId);
      expect(ledger.getPartySummary(pId)!.netBalance, Money.rupees(6500));
      expect(ledger.getRecycleBinEntries(), isEmpty);

      // Archive hides from default active list while keeping reports & Trial Balance intact
      ledger.archiveParty(pId, archived: true);
      expect(ledger.getPartySummaries(includeArchived: false), isEmpty);
      expect(ledger.getPartySummaries(includeArchived: true).length, 1);
      expect(ledger.getTrialBalance().isBalanced, isTrue);

      session.disposeAndWipe();
    });

    test('Period lock blocks back-dated create/edit/delete; unlock requires Owner + reason (§3.6 & §5 #2)', () async {
      final session = await SmrtSqliteEngine.openEmpty();
      final ledger = LedgerDatabase(session.db);
      ledger.initializeNewVault(businessName: 'Locked Books Co', stateCode: '27');
      final pId = ledger.saveParty(name: 'Rao Hardware', stateCode: '27');

      final oldEntryId = ledger.addLedgerEntry(
        voucherType: VoucherType.youGave,
        partyId: pId,
        amount: Money.rupees(2000),
        entryDate: DateTime(2026, 4, 15),
      );

      // Lock period through 30 April 2026
      ledger.lockPeriodUntil(DateTime(2026, 4, 30), reason: 'GSTR-1 filed');

      // Creating, editing, or deleting on/before 30 Apr MUST throw PeriodLockedException
      expect(
        () => ledger.addLedgerEntry(
          voucherType: VoucherType.youGave,
          partyId: pId,
          amount: Money.rupees(500),
          entryDate: DateTime(2026, 4, 20),
        ),
        throwsA(isA<PeriodLockedException>()),
      );
      expect(
        () => ledger.updateLedgerEntry(
          id: oldEntryId,
          amount: Money.rupees(2500),
          entryDate: DateTime(2026, 4, 15),
          paymentMode: PaymentMode.cash,
          referenceNo: '',
          category: 'Udhaar',
          narration: 'Try edit',
        ),
        throwsA(isA<PeriodLockedException>()),
      );
      expect(
        () => ledger.deleteLedgerEntry(oldEntryId),
        throwsA(isA<PeriodLockedException>()),
      );

      // Entry dated AFTER lock succeeds (e.g., Credit/Debit Note or reversal today)
      ledger.addLedgerEntry(
        voucherType: VoucherType.creditNote,
        partyId: pId,
        amount: Money.rupees(500),
        entryDate: DateTime(2026, 5, 2),
        narration: 'Post-lock adjustment note',
      );
      expect(ledger.getPartySummary(pId)!.netBalance, Money.rupees(1500));

      // Staff cannot unlock period; Owner with reason CAN unlock
      ledger.changeOwnPin(currentPin: '', newPin: '4321');
      final staffId = ledger.saveProfile(name: 'Clerk', role: ProfileRole.staff);
      final staffProfile = ledger.getProfiles().firstWhere((p) => p.id == staffId);
      final ownerProfile = ledger.getProfiles().firstWhere((p) => p.role == ProfileRole.owner);
      expect(
        () => ledger.unlockPeriod(reason: 'Need change', actor: staffProfile),
        throwsA(isA<FinancialIntegrityException>()),
      );
      ledger.unlockPeriod(reason: 'CA audit rectification', actor: ownerProfile);
      expect(ledger.getBusinessProfile().periodLockedUntil, isNull);

      session.disposeAndWipe();
    });

    test('Double-tap Save idempotency key creates ONE entry, not two (§5 #11) & sequence ordering ignores wall clock (§5 #12)', () async {
      final session = await SmrtSqliteEngine.openEmpty();
      final ledger = LedgerDatabase(session.db);
      ledger.initializeNewVault(businessName: 'Idem Co', stateCode: '27');
      final pId = ledger.saveParty(name: 'Fast Tap Customer', stateCode: '27');

      final id1 = ledger.addLedgerEntry(
        voucherType: VoucherType.youGave,
        partyId: pId,
        amount: Money.rupees(1000),
        entryDate: DateTime(2026, 6, 1),
        idempotencyKey: 'tap-uuid-1234',
      );
      final id2 = ledger.addLedgerEntry(
        voucherType: VoucherType.youGave,
        partyId: pId,
        amount: Money.rupees(1000),
        entryDate: DateTime(2026, 6, 1),
        idempotencyKey: 'tap-uuid-1234',
      );
      expect(id2, id1);
      expect(ledger.getPartySummary(pId)!.netBalance, Money.rupees(1000));

      // Second entry on exact same entryDate gets strictly higher internal entry_seq
      final id3 = ledger.addLedgerEntry(
        voucherType: VoucherType.youGot,
        partyId: pId,
        amount: Money.rupees(400),
        entryDate: DateTime(2026, 6, 1),
      );
      final rows = ledger.getPartyLedgerRows(pId);
      // getPartyLedgerRows returns newest first -> id3 must precede id1 by entry_seq
      expect(rows.first.entry.id, id3);
      expect(rows.first.entry.entrySeq, greaterThan(rows.last.entry.entrySeq));
      expect(rows.first.runningBalance, Money.rupees(600));

      session.disposeAndWipe();
    });
  });

  group('§3.5 & §3.9 Invoice Numbering (FY Reset, Gap-Free, No Reuse on Cancel, ≤16 Chars)', () {
    test('resets per FY, stays <= 16 chars, has zero gaps, and cancelled numbers are never reused', () async {
      final session = await SmrtSqliteEngine.openEmpty();
      final ledger = LedgerDatabase(session.db);
      ledger.initializeNewVault(businessName: 'Series Co', stateCode: '27');
      final pId = ledger.saveParty(name: 'Buyer One', stateCode: '27');

      var lineSeq = 0;
      InvoiceLineItem sampleLine() => InvoiceLineItem.calculate(
            id: 'line_${++lineSeq}',
            itemName: 'Item',
            quantity: QtyMilli.one,
            unitPrice: Money.rupees(1000),
            gstRate: const RateBps(1800),
            gstApplied: true,
            isInterstate: false,
            isTaxInclusive: false,
          );

      // FY 2025-26 (March 2026)
      final inv1Id = ledger.createInvoice(
        invoiceType: VoucherType.saleInvoice,
        partyId: pId,
        invoiceDate: DateTime(2026, 3, 28),
        placeOfSupplyCode: '27',
        gstApplied: true,
        isInterstate: false,
        items: [sampleLine()],
      );
      final inv2Id = ledger.createInvoice(
        invoiceType: VoucherType.saleInvoice,
        partyId: pId,
        invoiceDate: DateTime(2026, 3, 31),
        placeOfSupplyCode: '27',
        gstApplied: true,
        isInterstate: false,
        items: [sampleLine()],
      );
      final inv1 = ledger.getInvoiceById(inv1Id)!;
      final inv2 = ledger.getInvoiceById(inv2Id)!;
      expect(inv1.invoiceNo, 'INV/25-26/0001');
      expect(inv2.invoiceNo, 'INV/25-26/0002');
      expect(inv1.invoiceNo.length, lessThanOrEqualTo(kMaxGstVoucherNoLength));

      // Cancel INV/25-26/0002 -> keeps number as CANCELLED, never reused!
      ledger.cancelInvoice(inv2Id, reason: 'Buyer cancelled order');
      final cancelled = ledger.getInvoiceById(inv2Id)!;
      expect(cancelled.status, InvoiceStatus.cancelled);
      expect(cancelled.invoiceNo, 'INV/25-26/0002');

      final inv3Id = ledger.createInvoice(
        invoiceType: VoucherType.saleInvoice,
        partyId: pId,
        invoiceDate: DateTime(2026, 3, 31),
        placeOfSupplyCode: '27',
        gstApplied: true,
        isInterstate: false,
        items: [sampleLine()],
      );
      expect(ledger.getInvoiceById(inv3Id)!.invoiceNo, 'INV/25-26/0003');

      // New Financial Year starts April 1, 2026 -> resets cleanly to 0001!
      final invFy26Id = ledger.createInvoice(
        invoiceType: VoucherType.saleInvoice,
        partyId: pId,
        invoiceDate: DateTime(2026, 4, 1),
        placeOfSupplyCode: '27',
        gstApplied: true,
        isInterstate: false,
        items: [sampleLine()],
      );
      final invFy26 = ledger.getInvoiceById(invFy26Id)!;
      expect(invFy26.invoiceNo, 'INV/26-27/0001');
      expect(invFy26.invoiceNo.length, lessThanOrEqualTo(kMaxGstVoucherNoLength));

      // Dynamic FY computation has zero hardcoded FYs
      expect(DateHelpers.financialYearForDate(DateTime(2024, 2, 15)), '2023-24');
      expect(DateHelpers.financialYearForDate(DateTime(2024, 4, 1)), '2024-25');
      expect(DateHelpers.financialYearForDate(DateTime(2028, 7, 1)), '2028-29');

      session.disposeAndWipe();
    });
  });

  group('§3.4, §3.9 & §5 #8/#10 Carry-One-File Conflict Detection, Lock Marker & Atomic Write', () {
    test('triggers VaultConflictException when file changes on disk between open & save, manages .smrtlock, and writes atomically', () async {
      final tmpDir = await Directory.systemTemp.createTemp('smrt_conflict_');
      try {
        final vaultPath = p.join(tmpDir.path, 'shop.smrtledg');
        final v1Bytes = Uint8List.fromList(List.filled(128, 0xAA));
        await io_store.atomicWriteFile(vaultPath, v1Bytes);
        final stat1 = await File(vaultPath).stat();

        final ref = VaultFileRef(
          id: vaultPath,
          fileName: 'shop.smrtledg',
          displayName: 'Shop',
          locationHint: tmpDir.path,
          sizeBytes: stat1.size,
          lastModified: stat1.modified,
        );

        // Write and read .smrtlock marker
        await io_store.writeLockMarker(
          ref,
          VaultLockMarker(deviceName: 'MacBook-Pro', openedAt: DateTime.now().toUtc()),
        );
        final marker = await io_store.readLockMarker(ref);
        expect(marker, isNotNull);
        expect(marker!.deviceName, 'MacBook-Pro');
        expect(marker.isStale, isFalse);

        // Simulate another device modifying the file on disk (size changes from 128 -> 200)
        await File(vaultPath).writeAsBytes(Uint8List.fromList(List.filled(200, 0xBB)), flush: true);

        // Saving with old expectedSizeBytes MUST throw VaultConflictException!
        await expectLater(
          () => io_store.writeVaultBytes(
            ref,
            Uint8List.fromList(List.filled(160, 0xCC)),
            expectedSizeBytes: stat1.size,
            expectedLastModified: stat1.modified,
          ),
          throwsA(isA<VaultConflictException>()),
        );

        // Original externally-modified file remains intact (not corrupted or clobbered)
        expect((await File(vaultPath).readAsBytes()).length, 200);

        // Force overwrite succeeds atomically and leaves zero stray .tmp files
        final updated = await io_store.writeVaultBytes(
          ref,
          Uint8List.fromList(List.filled(160, 0xCC)),
          expectedSizeBytes: stat1.size,
          expectedLastModified: stat1.modified,
          forceOverwrite: true,
        );
        expect(updated.sizeBytes, 160);
        final filesInDir = await tmpDir.list().map((e) => p.basename(e.path)).toList();
        expect(filesInDir.where((n) => n.endsWith('.tmp')), isEmpty);

        // Remove lock marker cleanly
        await io_store.removeLockMarker(ref);
        expect(await io_store.readLockMarker(ref), isNull);
      } finally {
        await tmpDir.delete(recursive: true);
      }
    });
  });

  group('§3.7 & §3.9 Property-Style Double-Entry Test (1,000 Randomized Mixed Vouchers)', () {
    test('Trial Balance and Balance Sheet stay strictly balanced to the exact paisa across 1,000 random mixed vouchers', () async {
      final session = await SmrtSqliteEngine.openEmpty();
      final ledger = LedgerDatabase(session.db);
      ledger.initializeNewVault(
        businessName: 'Stress Test Distributors',
        stateCode: '27',
        gstEnabled: true,
        openingCashBalance: Money.parse('250000.50'),
        openingBankBalance: Money.parse('1250000.75'),
      );

      final accounts = ledger.getPaymentAccounts();
      final cashId = accounts.first.id;
      final bankId = accounts[1].id;

      final rng = Random(42069); // deterministic seed for reproducible CI
      final partyIds = <String>[];
      for (var i = 0; i < 25; i++) {
        partyIds.add(
          ledger.saveParty(
            name: 'Party $i',
            partyType: PartyType.values[i % 3],
            stateCode: i.isEven ? '27' : '24',
            openingBalance: Money.paise((rng.nextInt(500000) - 200000)),
          ),
        );
      }

      final createdEntryIds = <String>[];
      final baseDate = DateTime(2026, 4, 1);

      for (var i = 0; i < 1000; i++) {
        final dayOffset = rng.nextInt(300);
        final dt = baseDate.add(Duration(days: dayOffset));
        final pId = partyIds[rng.nextInt(partyIds.length)];
        final acctId = rng.nextBool() ? cashId : bankId;
        final amountPaise = 100 + rng.nextInt(999999); // ₹1.00 to ₹10,000.99
        final op = rng.nextInt(10);

        if (op == 0 || op == 1) {
          createdEntryIds.add(
            ledger.addLedgerEntry(
              voucherType: VoucherType.youGave,
              partyId: pId,
              accountId: acctId,
              amount: Money.paise(amountPaise),
              entryDate: dt,
              paymentMode: rng.nextBool() ? PaymentMode.cash : PaymentMode.upi,
            ),
          );
        } else if (op == 2 || op == 3) {
          createdEntryIds.add(
            ledger.addLedgerEntry(
              voucherType: VoucherType.youGot,
              partyId: pId,
              accountId: acctId,
              amount: Money.paise(amountPaise),
              entryDate: dt,
              paymentMode: rng.nextBool() ? PaymentMode.upi : PaymentMode.bankTransfer,
            ),
          );
        } else if (op == 4) {
          final isInter = rng.nextBool();
          final rate = RateBps(kStandardGstRatesBps[rng.nextInt(kStandardGstRatesBps.length)]);
          ledger.createInvoice(
            invoiceType: VoucherType.saleInvoice,
            partyId: pId,
            invoiceDate: dt,
            placeOfSupplyCode: isInter ? '24' : '27',
            gstApplied: true,
            isInterstate: isInter,
            autoRoundOff: rng.nextBool(),
            paidAmount: rng.nextBool() ? Money.paise(amountPaise ~/ 2) : Money.zero,
            paymentMode: PaymentMode.upi,
            accountId: acctId,
            items: [
              InvoiceLineItem.calculate(
                id: 'item_$i',
                itemName: 'SKU $i',
                quantity: QtyMilli((1 + rng.nextInt(5)) * 1000),
                unitPrice: Money.paise(500 + rng.nextInt(50000)),
                gstRate: rate,
                gstApplied: true,
                isInterstate: isInter,
                isTaxInclusive: rng.nextBool(),
              ),
            ],
          );
        } else if (op == 5) {
          final isInter = rng.nextBool();
          ledger.createInvoice(
            invoiceType: VoucherType.purchaseBill,
            partyId: pId,
            invoiceDate: dt,
            placeOfSupplyCode: isInter ? '24' : '27',
            gstApplied: true,
            isInterstate: isInter,
            items: [
              InvoiceLineItem.calculate(
                id: 'pitem_$i',
                itemName: 'Raw Material $i',
                quantity: QtyMilli((1 + rng.nextInt(4)) * 1000),
                unitPrice: Money.paise(300 + rng.nextInt(40000)),
                gstRate: const RateBps(1800),
                gstApplied: true,
                isInterstate: isInter,
                isTaxInclusive: false,
              ),
            ],
          );
        } else if (op == 6) {
          createdEntryIds.add(
            ledger.addLedgerEntry(
              voucherType: VoucherType.cashIn,
              accountId: acctId,
              amount: Money.paise(amountPaise),
              entryDate: dt,
              category: 'Counter Sales',
            ),
          );
        } else if (op == 7) {
          createdEntryIds.add(
            ledger.addLedgerEntry(
              voucherType: VoucherType.cashOut,
              accountId: acctId,
              amount: Money.paise(amountPaise),
              entryDate: dt,
              category: 'Operating Expense',
            ),
          );
        } else if (op == 8) {
          createdEntryIds.add(
            ledger.addLedgerEntry(
              voucherType: VoucherType.contra,
              accountId: cashId,
              toAccountId: bankId,
              amount: Money.paise(amountPaise),
              entryDate: dt,
            ),
          );
        } else {
          // Credit / Debit note
          createdEntryIds.add(
            ledger.addLedgerEntry(
              voucherType: rng.nextBool() ? VoucherType.creditNote : VoucherType.debitNote,
              partyId: pId,
              amount: Money.paise(amountPaise),
              entryDate: dt,
            ),
          );
        }

        // Occasionally exercise edit, soft-delete, and restore mid-batch!
        if (i % 75 == 0 && createdEntryIds.isNotEmpty) {
          final victim = createdEntryIds[rng.nextInt(createdEntryIds.length)];
          ledger.deleteLedgerEntry(victim, reason: 'Stress soft-delete');
          if (i % 150 == 0) {
            ledger.restoreLedgerEntry(victim);
          }
        }
      }

      // Assert EVERY single voucher's journal_lines balance individually!
      final unbalancedRows = session.db.select('''
        SELECT voucher_id, SUM(debit_paise) AS dr, SUM(credit_paise) AS cr
        FROM journal_lines
        GROUP BY voucher_id
        HAVING dr != cr;
      ''');
      expect(unbalancedRows, isEmpty);

      // Assert Trial Balance & Balance Sheet balance to the EXACT paisa!
      final tb = ledger.getTrialBalance();
      expect(tb.isBalanced, isTrue);
      expect(tb.totalDebit.paise, greaterThan(0));
      expect(tb.totalDebit, tb.totalCredit);

      final bs = ledger.getBalanceSheet();
      expect(bs.isBalanced, isTrue);
      expect(bs.totalAssets, bs.totalLiabilitiesAndEquity);

      session.disposeAndWipe();
    });
  });
}
