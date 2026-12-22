import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:smrt_ledger/core/constants/accounting_constants.dart';
import 'package:smrt_ledger/core/constants/indian_states.dart';
import 'package:smrt_ledger/core/crypto/recovery_key.dart';
import 'package:smrt_ledger/core/crypto/smrt_vault_codec.dart';
import 'package:smrt_ledger/core/database/ledger_database.dart';
import 'package:smrt_ledger/core/database/sample_vault_seeder.dart';
import 'package:smrt_ledger/core/models/invoice.dart';
import 'package:smrt_ledger/core/models/money.dart';
import 'package:smrt_ledger/core/storage/sqlite_engine.dart';
import 'package:smrt_ledger/core/utils/indian_currency.dart';

void main() {
  group('Indian Currency (Integer Paise) & GSTIN Utilities', () {
    test('formats INR with Indian numbering and Lakhs/Crores accurately', () {
      expect(IndianCurrency.formatMoney(Money.parse('1245800.50')), '₹12,45,800.50');
      expect(IndianCurrency.formatMoney(Money.rupees(999)), '₹999.00');
      expect(IndianCurrency.formatMoney(Money.rupees(-45200)), '-₹45,200.00');
      expect(Money.rupees(1250000).formatCompact(), '₹12.50 L');
      expect(Money.rupees(25000000).formatCompact(), '₹2.50 Cr');
      expect(
        Money.parse('124580.50').toIndianWords(),
        'Rupees One Lakh Twenty Four Thousand Five Hundred Eighty and Fifty Paise Only',
      );
    });

    test('validates Indian GSTIN format and extracts state & PAN', () {
      expect(GstinValidator.isValid('27AABCB4821K1Z8'), isTrue);
      expect(GstinValidator.isValid('24BBCPP7182E1Z9'), isTrue);
      expect(GstinValidator.isValid('99INVALIDGSTIN1'), isFalse);
      expect(GstinValidator.extractStateCode('24BBCPP7182E1Z9'), '24');
      expect(GstinValidator.extractPan('24BBCPP7182E1Z9'), 'BBCPP7182E');
    });
  });

  group('SMRTLEDG v2 Encrypted SQLite Vault Codec (Argon2id + DEK)', () {
    test('encrypts real SQLite DB with zero plaintext header leaks, blocks wrong password & tampering, and roundtrips cleanly', () async {
      final session = await SmrtSqliteEngine.openEmpty();
      final ledger = LedgerDatabase(session.db);
      SampleVaultSeeder.seedIndianBusinessDemo(ledger);
      final originalPartyCount = ledger.getPartySummaries().length;
      final sqliteBytes = session.exportSqliteBytes();
      session.disposeAndWipe();

      final recoveryPhrase = VaultRecoveryKey.generatePhrase();
      final key = await SmrtVaultCodec.createNewSessionKey(
        password: 'StrongVaultPass#2026',
        recoveryKeyPhrase: recoveryPhrase,
        params: Argon2Params.testFast,
      );
      final now = DateTime.now().toUtc();
      final encryptedBytes = await SmrtVaultCodec.encryptV2(
        sqliteBytes: sqliteBytes,
        sessionKey: key,
        metadata: VaultEncryptedMetadata(
          businessName: 'Bharat Apex Distributors',
          schemaVersion: 2,
          appVersion: '0.2.0',
          revision: 1,
          lastSavedDevice: 'TestDevice',
          lastSavedAt: now,
          createdAt: now,
        ),
      );
      key.wipe();

      // Verify binary magic header & zero plaintext business name leak (§3.3)
      expect(SmrtVaultCodec.isSmrtVaultBytes(encryptedBytes), isTrue);
      final header = SmrtVaultCodec.inspectHeader(encryptedBytes);
      expect(header.formatVersion, kVaultFormatVersion);
      expect(header.legacyDisplayName, isNull);
      expect(header.hasRecoverySlot, isTrue);
      final rawLatin1 = String.fromCharCodes(encryptedBytes);
      expect(rawLatin1.contains('Bharat Apex'), isFalse);
      expect(rawLatin1.contains('SQLite format 3'), isFalse);

      // Wrong password must fail authentication
      await expectLater(
        () => SmrtVaultCodec.decrypt(
          fileBytes: encryptedBytes,
          passwordOrRecoveryKey: 'wrong-password',
        ),
        throwsA(
          isA<VaultCryptoException>()
              .having((e) => e.isWrongPassword, 'isWrongPassword', true),
        ),
      );

      // 1-bit tamper in ciphertext must fail GCM tag verification
      final tampered = Uint8List.fromList(encryptedBytes);
      tampered[tampered.length - 25] ^= 0x01;
      await expectLater(
        () => SmrtVaultCodec.decrypt(
          fileBytes: tampered,
          passwordOrRecoveryKey: 'StrongVaultPass#2026',
        ),
        throwsA(isA<VaultCryptoException>()),
      );

      // Correct password restores full SQLite database & encrypted metadata identically
      final decrypted = await SmrtVaultCodec.decrypt(
        fileBytes: encryptedBytes,
        passwordOrRecoveryKey: 'StrongVaultPass#2026',
      );
      expect(decrypted.metadata.businessName, 'Bharat Apex Distributors');
      expect(decrypted.metadata.revision, 1);
      final restoredSession =
          await SmrtSqliteEngine.openFromBytes(decrypted.sqliteBytes);
      final restoredLedger = LedgerDatabase(restoredSession.db);
      expect(restoredLedger.getBusinessProfile().businessName,
          'Bharat Apex Distributors');
      expect(restoredLedger.getPartySummaries().length, originalPartyCount);

      decrypted.sessionKey.wipe();
      restoredSession.disposeAndWipe();
    });
  });

  group('Accounting, Khatabook, GST ON/OFF & Double-Entry Reports Integrity', () {
    test('maintains accurate Party Khata running balances, GST split, Contra, Balance Sheet & balanced Trial Balance', () async {
      final session = await SmrtSqliteEngine.openEmpty();
      final ledger = LedgerDatabase(session.db);
      ledger.initializeNewVault(
        businessName: 'Test Enterprise',
        stateCode: '27',
        gstEnabled: true,
        openingCashBalance: Money.rupees(10000),
        openingBankBalance: Money.rupees(50000),
      );

      final accounts = ledger.getPaymentAccounts();
      final cashId = accounts.first.id;
      final bankId = accounts[1].id;

      final custId = ledger.saveParty(
        name: 'Aarav Retail',
        partyType: PartyType.customer,
        stateCode: '27', // Intra-state MH -> CGST + SGST
        openingBalance: Money.rupees(1000),
      );
      final interCustId = ledger.saveParty(
        name: 'Gujarat Wholesale',
        partyType: PartyType.customer,
        stateCode: '24', // Inter-state GJ -> IGST
      );

      // 1. Intra-state GST Sale Invoice (₹10,000 + 18% = ₹11,800, ₹3,800 paid in cash)
      ledger.createInvoice(
        invoiceType: VoucherType.saleInvoice,
        partyId: custId,
        invoiceDate: DateTime.now(),
        placeOfSupplyCode: '27',
        gstApplied: true,
        isInterstate: false,
        paidAmount: Money.rupees(3800),
        paymentMode: PaymentMode.cash,
        accountId: cashId,
        items: [
          InvoiceLineItem.calculate(
            id: 'line1',
            itemName: 'LED Fixture',
            hsnSac: '9405',
            quantity: const QtyMilli(10000),
            unitPrice: Money.rupees(1000),
            gstRate: const RateBps(1800),
            gstApplied: true,
            isInterstate: false,
            isTaxInclusive: false,
          ),
        ],
      );

      // Party Balance: Opening 1000 + Bill 11800 - Receipt 3800 = 9000 Dr
      final custSummary = ledger.getPartySummary(custId)!;
      expect(custSummary.netBalance, Money.rupees(9000));

      // 2. Inter-state IGST Sale Invoice (₹5,000 + 12% IGST = ₹5,600)
      ledger.createInvoice(
        invoiceType: VoucherType.saleInvoice,
        partyId: interCustId,
        invoiceDate: DateTime.now(),
        placeOfSupplyCode: '24',
        gstApplied: true,
        isInterstate: true,
        items: [
          InvoiceLineItem.calculate(
            id: 'line2',
            itemName: 'Cable Drum',
            hsnSac: '8544',
            quantity: const QtyMilli(5000),
            unitPrice: Money.rupees(1000),
            gstRate: const RateBps(1200),
            gstApplied: true,
            isInterstate: true,
            isTaxInclusive: false,
          ),
        ],
      );

      // Check GST Summary: CGST 900 + SGST 900 + IGST 600 = 2400 Output GST
      List<Money> outputGst() => [
            for (final code in const [SystemAccountCodes.outputCgst, SystemAccountCodes.outputSgst, SystemAccountCodes.outputIgst])
              ledger.getChartOfAccounts().firstWhere((a) => a.code == code).currentBalance.abs(),
          ];
      expect(outputGst(), [Money.rupees(900), Money.rupees(900), Money.rupees(600)]);

      // 3. Toggle GST OFF and verify non-GST billing works while preserving history
      ledger.setGstEnabled(false);
      expect(ledger.getBusinessProfile().gstEnabled, isFalse);
      expect(outputGst(), [Money.rupees(900), Money.rupees(900), Money.rupees(600)]);

      // 4. Contra transfer Cash -> Bank (₹4,000)
      ledger.addLedgerEntry(
        voucherType: VoucherType.contra,
        amount: Money.rupees(4000),
        accountId: cashId,
        toAccountId: bankId,
        paymentMode: PaymentMode.cash,
      );
      final updatedAccts = ledger.getPaymentAccounts();
      // Cash: 10000 + 3800 - 4000 = 9800; Bank: 50000 + 4000 = 54000
      expect(
        updatedAccts.firstWhere((a) => a.id == cashId).currentBalance,
        Money.rupees(9800),
      );
      expect(
        updatedAccts.firstWhere((a) => a.id == bankId).currentBalance,
        Money.rupees(54000),
      );

      // 5. Trial Balance and Balance Sheet must balance to the exact paisa
      final tb = ledger.getTrialBalance();
      expect(tb.isBalanced, isTrue);
      expect(tb.totalDebit, tb.totalCredit);

      final bs = ledger.getBalanceSheet();
      expect(bs.isBalanced, isTrue);
      expect(bs.totalAssets, bs.totalLiabilitiesAndEquity);

      session.disposeAndWipe();
    });
  });
}
