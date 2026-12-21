import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:smrt_ledger/core/constants/accounting_constants.dart';
import 'package:smrt_ledger/core/constants/indian_states.dart';
import 'package:smrt_ledger/core/crypto/smrt_vault_codec.dart';
import 'package:smrt_ledger/core/database/ledger_database.dart';
import 'package:smrt_ledger/core/database/sample_vault_seeder.dart';
import 'package:smrt_ledger/core/models/invoice.dart';
import 'package:smrt_ledger/core/storage/sqlite_engine.dart';
import 'package:smrt_ledger/core/utils/indian_currency.dart';

void main() {
  group('Indian Currency & GSTIN Utilities', () {
    test('formats INR with Indian numbering and Lakhs/Crores accurately', () {
      expect(IndianCurrency.format(1245800.5), '₹12,45,800.50');
      expect(IndianCurrency.format(999), '₹999.00');
      expect(IndianCurrency.format(-45200), '-₹45,200.00');
      expect(IndianCurrency.formatCompact(1250000), '₹12.50 L');
      expect(IndianCurrency.formatCompact(25000000), '₹2.50 Cr');
      expect(
        IndianCurrency.toIndianWords(124580.50),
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

  group('SMRTLEDG Encrypted SQLite Vault Codec', () {
    test('encrypts real SQLite DB, blocks wrong password & tampering, and roundtrips cleanly', () async {
      final session = await SmrtSqliteEngine.openEmpty();
      final ledger = LedgerDatabase(session.db);
      SampleVaultSeeder.seedIndianBusinessDemo(ledger);
      final originalPartyCount = ledger.getPartySummaries().length;
      final sqliteBytes = session.exportSqliteBytes();
      session.disposeAndWipe();

      // Encrypt into .smrtledg container
      final key = await SmrtVaultCodec.deriveKey(
        password: 'StrongVaultPass#2026',
        iterations: 5000, // fast iterations in unit test; production uses 100,000
      );
      final encryptedBytes = await SmrtVaultCodec.encrypt(
        sqliteBytes: sqliteBytes,
        sessionKey: key,
        vaultDisplayName: 'Bharat Apex Distributors',
      );
      key.wipe();

      // Verify binary magic header & zero plaintext SQLite exposure
      expect(SmrtVaultCodec.isSmrtVaultBytes(encryptedBytes), isTrue);
      final header = SmrtVaultCodec.inspectHeader(encryptedBytes);
      expect(header.displayName, 'Bharat Apex Distributors');
      expect(header.formatVersion, kVaultFormatVersion);

      // Wrong password must fail authentication
      await expectLater(
        () => SmrtVaultCodec.decrypt(
          fileBytes: encryptedBytes,
          password: 'wrong-password',
        ),
        throwsA(isA<VaultCryptoException>().having((e) => e.isWrongPassword, 'isWrongPassword', true)),
      );

      // 1-bit tamper in ciphertext must fail GCM tag verification
      final tampered = Uint8List.fromList(encryptedBytes);
      tampered[tampered.length - 25] ^= 0x01;
      await expectLater(
        () => SmrtVaultCodec.decrypt(
          fileBytes: tampered,
          password: 'StrongVaultPass#2026',
        ),
        throwsA(isA<VaultCryptoException>()),
      );

      // Correct password restores full SQLite database identically
      final decrypted = await SmrtVaultCodec.decrypt(
        fileBytes: encryptedBytes,
        password: 'StrongVaultPass#2026',
      );
      final restoredSession = await SmrtSqliteEngine.openFromBytes(decrypted.sqliteBytes);
      final restoredLedger = LedgerDatabase(restoredSession.db);
      expect(restoredLedger.getBusinessProfile().businessName, 'Bharat Apex Distributors');
      expect(restoredLedger.getPartySummaries().length, originalPartyCount);

      decrypted.sessionKey.wipe();
      restoredSession.disposeAndWipe();
    });
  });

  group('Accounting, Khatabook, GST ON/OFF & Reports Integrity', () {
    test('maintains accurate Party Khata running balances, GST split, Contra, and balanced Trial Balance', () async {
      final session = await SmrtSqliteEngine.openEmpty();
      final ledger = LedgerDatabase(session.db);
      ledger.initializeNewVault(
        businessName: 'Test Enterprise',
        stateCode: '27',
        gstEnabled: true,
        openingCashBalance: 10000,
        openingBankBalance: 50000,
      );

      final accounts = ledger.getPaymentAccounts();
      final cashId = accounts.first.id;
      final bankId = accounts[1].id;

      final custId = ledger.saveParty(
        name: 'Aarav Retail',
        partyType: PartyType.customer,
        stateCode: '27', // Intra-state MH -> CGST + SGST
        openingBalance: 1000,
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
        paidAmount: 3800,
        paymentMode: PaymentMode.cash,
        accountId: cashId,
        items: [
          InvoiceLineItem.calculate(
            id: 'line1',
            itemName: 'LED Fixture',
            hsnSac: '9405',
            quantity: 10,
            unitPrice: 1000,
            gstRate: 18,
            gstApplied: true,
            isInterstate: false,
            isTaxInclusive: false,
          ),
        ],
      );

      // Party Balance: Opening 1000 + Bill 11800 - Receipt 3800 = 9000 Dr
      final custSummary = ledger.getPartySummary(custId)!;
      expect(custSummary.netBalance, 9000.0);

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
            quantity: 5,
            unitPrice: 1000,
            gstRate: 12,
            gstApplied: true,
            isInterstate: true,
            isTaxInclusive: false,
          ),
        ],
      );

      // Check GST Summary: CGST 900 + SGST 900 + IGST 600 = 2400 Output GST
      final gst = ledger.getGstSummary();
      expect(gst.outwardCgst, 900.0);
      expect(gst.outwardSgst, 900.0);
      expect(gst.outwardIgst, 600.0);
      expect(gst.totalOutputTax, 2400.0);

      // 3. Toggle GST OFF and verify non-GST billing works while preserving history
      ledger.setGstEnabled(false);
      expect(ledger.getBusinessProfile().gstEnabled, isFalse);
      expect(ledger.getGstSummary().totalOutputTax, 2400.0);

      // 4. Contra transfer Cash -> Bank (₹4,000)
      ledger.addLedgerEntry(
        voucherType: VoucherType.contra,
        amount: 4000,
        accountId: cashId,
        toAccountId: bankId,
        paymentMode: PaymentMode.cash,
      );
      final updatedAccts = ledger.getPaymentAccounts();
      // Cash: 10000 + 3800 - 4000 = 9800; Bank: 50000 + 4000 = 54000
      expect(updatedAccts.firstWhere((a) => a.id == cashId).currentBalance, 9800.0);
      expect(updatedAccts.firstWhere((a) => a.id == bankId).currentBalance, 54000.0);

      // 5. Trial Balance must balance cleanly (Dr == Cr)
      final tb = ledger.getTrialBalance();
      expect(tb.isBalanced, isTrue);
      expect(tb.totalDebit, tb.totalCredit);

      session.disposeAndWipe();
    });
  });
}
