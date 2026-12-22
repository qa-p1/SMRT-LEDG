import 'dart:typed_data';

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smrt_ledger/core/constants/accounting_constants.dart';
import 'package:smrt_ledger/core/database/ledger_database.dart';
import 'package:smrt_ledger/core/database/phase2_khata_ops.dart';
import 'package:smrt_ledger/core/models/money.dart';
import 'package:smrt_ledger/core/models/report_spec.dart';
import 'package:smrt_ledger/core/models/report_table.dart';
import 'package:smrt_ledger/core/models/vault_entities.dart';
import 'package:smrt_ledger/core/services/vcf_contact_parser.dart';
import 'package:smrt_ledger/core/state/ledger_controller.dart';
import 'package:smrt_ledger/core/storage/sqlite_engine.dart';
import 'package:smrt_ledger/main.dart';

import 'support/app_harness.dart';

Future<LedgerDatabase> openLedger() async {
  final session = await SmrtSqliteEngine.openEmpty();
  addTearDown(session.disposeAndWipe);
  final ledger = LedgerDatabase(session.db);
  ledger.initializeNewVault(businessName: 'History Co', stateCode: '27');
  return ledger;
}

int rowsOf(LedgerDatabase l, String sql, [List<Object?> args = const []]) =>
    ((l.db.select('SELECT COUNT(*) AS c FROM $sql;', args).first['c'] as num)).toInt();

final isDenied = throwsA(isA<PermissionDeniedException>());
final isRefused = throwsA(isA<FinancialIntegrityException>());

String sampleBill(LedgerDatabase l, String party, {Money paid = Money.zero, DateTime? on}) =>
    l.createInvoice(
      invoiceType: VoucherType.saleInvoice,
      partyId: party,
      invoiceDate: on ?? DateTime(2026, 6, 10),
      placeOfSupplyCode: '27',
      gstApplied: false,
      isInterstate: false,
      paidAmount: paid,
      paymentMode: PaymentMode.cash,
      items: [
        riceLine(const Money.rupees(1000)),
      ],
    );

final photo = NewAttachment(
  fileName: 'a.jpg',
  mimeType: 'image/jpeg',
  type: 'photo',
  bytes: Uint8List(3),
);

void main() {
  group('7. Opening balance changes keep history and respect locks', () {
    test('party: change, clear and set again never deletes a voucher and records each version', () async {
      final l = await openLedger();
      final id = l.saveParty(
        name: 'P',
        openingBalance: const Money.rupees(500),
        openingBalanceDate: DateTime(2026, 4, 1),
      );
      final vid = l.db
          .select("SELECT id FROM vouchers WHERE voucher_type = 'opening' AND party_id = ?;", [id])
          .first['id'] as String;

      l.saveParty(id: id, name: 'P', openingBalance: const Money.rupees(700));
      l.saveParty(id: id, name: 'P', openingBalance: Money.zero);

      expect(rowsOf(l, 'vouchers WHERE id = ?', [vid]), 1);
      final amounts = [
        for (final v in l.getEntityVersions('voucher', vid).reversed)
          (jsonDecode(v.snapshotJson) as Map)['amountPaise'],
      ];
      expect(amounts, [50000, 70000, 70000]);
      expect(l.getPartySummary(id)!.netBalance, Money.zero);

      l.saveParty(id: id, name: 'P', openingBalance: const Money.rupees(300));
      expect(l.getPartySummary(id)!.netBalance, const Money.rupees(300));
      expect(rowsOf(l, "vouchers WHERE voucher_type = 'opening' AND party_id = ?", [id]), 2);
      expect(l.getTrialBalance().isBalanced, isTrue);
    });

    test('party: a locked opening balance cannot be changed, cleared or moved', () async {
      final l = await openLedger();
      final id = l.saveParty(
        name: 'P',
        openingBalance: const Money.rupees(500),
        openingBalanceDate: DateTime(2026, 4, 1),
      );
      l.lockPeriodUntil(DateTime(2026, 5, 31));
      final locked = throwsA(isA<PeriodLockedException>());
      expect(() => l.saveParty(id: id, name: 'P', openingBalance: const Money.rupees(1)), locked);
      expect(() => l.saveParty(id: id, name: 'P', openingBalance: Money.zero), locked);
      expect(() => l.saveParty(id: id, name: 'P', openingBalanceDate: DateTime(2026, 7, 1)), locked);
      expect(
        () => l.saveParty(
          name: 'New',
          openingBalance: const Money.rupees(9),
          openingBalanceDate: DateTime(2026, 5, 1),
        ),
        locked,
      );
      expect(l.getPartySummary(id)!.netBalance, const Money.rupees(500));
    });

    test('bank account: opening change is versioned and lock-checked', () async {
      final l = await openLedger();
      final id = l.savePaymentAccount(
        name: 'HDFC',
        accountType: AccountType.bank,
        openingBalance: const Money.rupees(100),
        openingBalanceDate: DateTime(2026, 4, 1),
      );
      final vid = l.db
          .select("SELECT id FROM vouchers WHERE voucher_type = 'opening' AND account_id = ?;", [id])
          .first['id'] as String;
      l.savePaymentAccount(
        id: id,
        name: 'HDFC',
        accountType: AccountType.bank,
        openingBalance: const Money.rupees(250),
      );
      expect(l.getEntityVersions('voucher', vid), hasLength(2));
      l.lockPeriodUntil(DateTime(2026, 5, 31));
      expect(
        () => l.savePaymentAccount(
          id: id,
          name: 'HDFC',
          accountType: AccountType.bank,
          openingBalance: Money.zero,
        ),
        throwsA(isA<PeriodLockedException>()),
      );
      expect(
        l.getPaymentAccounts().firstWhere((a) => a.id == id).currentBalance,
        const Money.rupees(250),
      );
    });

    test('an opening balance voucher cannot be sent to the recycle bin', () async {
      final l = await openLedger();
      final id = l.saveParty(name: 'P', openingBalance: const Money.rupees(500));
      final vid = l.db
          .select("SELECT id FROM vouchers WHERE voucher_type = 'opening' AND party_id = ?;", [id])
          .first['id'] as String;
      expect(() => l.deleteLedgerEntry(vid), isRefused);
    });
  });

  group('8. Locks and the recycle bin', () {
    test('purge is refused while the entry date is locked, and works after unlock', () async {
      final l = await openLedger();
      final p = l.saveParty(name: 'P');
      final e = l.addLedgerEntry(
        voucherType: VoucherType.youGot,
        partyId: p,
        amount: const Money.rupees(10),
        entryDate: DateTime(2026, 5, 1),
      );
      l.deleteLedgerEntry(e);
      l.lockPeriodUntil(DateTime(2026, 5, 31));
      expect(() => l.purgeFromRecycleBin(e), throwsA(isA<PeriodLockedException>()));
      expect(() => l.restoreLedgerEntry(e), throwsA(isA<PeriodLockedException>()));
      expect(rowsOf(l, 'vouchers WHERE id = ?', [e]), 1);

      l.unlockPeriod(reason: 'fix', actor: l.getProfiles().first);
      l.purgeFromRecycleBin(e);
      expect(rowsOf(l, 'vouchers WHERE id = ?', [e]), 0);
      expect(l.getAuditLogs().first.eventType, 'ENTRY_PURGED');
    });

    test('an entry with a photo can be purged', () async {
      final l = await openLedger();
      final p = l.saveParty(name: 'P');
      final e = l.addLedgerEntry(
        voucherType: VoucherType.youGot,
        partyId: p,
        amount: const Money.rupees(10),
      );
      l.addEntryAttachment(
        voucherId: e,
        fileName: 'bill.jpg',
        mimeType: 'image/jpeg',
        attachmentType: 'photo',
        dataBase64: 'AAAA',
        sizeBytes: 3,
      );
      l.deleteLedgerEntry(e);
      l.purgeFromRecycleBin(e);
      expect(rowsOf(l, 'entry_attachments'), 0);
    });

    test('removing a photo keeps it in the file and writes an audit row', () async {
      final l = await openLedger();
      final p = l.saveParty(name: 'P');
      final e = l.addLedgerEntry(
        voucherType: VoucherType.youGot,
        partyId: p,
        amount: const Money.rupees(10),
      );
      final a = l.addEntryAttachment(
        voucherId: e,
        fileName: 'bill.jpg',
        mimeType: 'image/jpeg',
        attachmentType: 'photo',
        dataBase64: 'AAAA',
        sizeBytes: 3,
      );
      expect(l.getEntries().single.attachmentCount, 1);
      l.deleteEntryAttachment(a);
      expect(l.getAttachmentsForVoucher(e), isEmpty);
      expect(l.getEntries().single.attachmentCount, 0);
      expect(rowsOf(l, 'entry_attachments'), 1);
      expect(l.getAuditLogs().first.eventType, 'ATTACHMENT_REMOVED');
    });

    test('deleting the payment on a bill leaves the bill and marks it unpaid', () async {
      final l = await openLedger();
      final p = l.saveParty(name: 'P');
      final inv = sampleBill(l, p, paid: const Money.rupees(400));
      expect(l.getPartySummary(p)!.netBalance, const Money.rupees(600));
      final pay = l.getEntries(voucherType: VoucherType.youGot).single;

      l.deleteLedgerEntry(pay.id);
      expect(l.getEntries().single.voucherType, VoucherType.saleInvoice);
      expect(l.getPartySummary(p)!.netBalance, const Money.rupees(1000));
      expect(l.getInvoiceById(inv)!.paidAmount, Money.zero);
      expect(l.getInvoiceById(inv)!.status, InvoiceStatus.sent);

      l.restoreLedgerEntry(pay.id);
      expect(l.getInvoiceById(inv)!.paidAmount, const Money.rupees(400));
      expect(l.getInvoiceById(inv)!.status, InvoiceStatus.partlyPaid);
    });

    test('restoring a bill does not bring back a payment that was deleted on its own', () async {
      final l = await openLedger();
      final p = l.saveParty(name: 'P');
      final inv = sampleBill(l, p, paid: const Money.rupees(400));
      final pay = l.getEntries(voucherType: VoucherType.youGot).single;
      final bill = l.getEntries(voucherType: VoucherType.saleInvoice).single;
      l.deleteLedgerEntry(pay.id);
      l.deleteLedgerEntry(bill.id);
      expect(() => l.restoreLedgerEntry(pay.id), isRefused);

      l.restoreLedgerEntry(bill.id);
      expect(l.getEntries().map((e) => e.id), [bill.id]);
      expect(l.getInvoiceById(inv)!.paidAmount, Money.zero);
    });

    test('two deletions at the same moment stay two deletions', () async {
      final l = await openLedger();
      final p = l.saveParty(name: 'P');
      sampleBill(l, p, paid: const Money.rupees(400));
      final pay = l.getEntries(voucherType: VoucherType.youGot).single;
      final bill = l.getEntries(voucherType: VoucherType.saleInvoice).single;
      final frozen = DateTime.now();
      l.clock = () => frozen;
      l.deleteLedgerEntry(pay.id);
      l.deleteLedgerEntry(bill.id);
      l.restoreLedgerEntry(bill.id);
      expect(l.getEntries().map((e) => e.id), [bill.id]);
    });

    test('the lock cannot be moved back, only lifted by the owner with a reason', () async {
      final l = await openLedger();
      l.lockPeriodUntil(DateTime(2026, 6, 30));
      expect(() => l.lockPeriodUntil(DateTime(2026, 3, 31)), isRefused);
      l.closeFinancialYear('2024-25', actor: l.getProfiles().first);
      expect(l.getBusinessProfile().periodLockedUntil, DateTime(2026, 6, 30));
      expect(l.getBusinessProfile().financialYear, isNot('2025-26'));
    });

    test('a custom profile cannot unlock a period, whatever its flags say', () async {
      final l = await openLedger();
      l.saveProfile(id: l.getProfiles().first.id, name: 'Owner', role: ProfileRole.owner, pin: '9999');
      l.saveProfile(
        name: 'Clerk',
        role: ProfileRole.custom,
        permissions: const ProfilePermissions(canUnlockPeriods: true, canManageSettings: true),
      );
      l.lockPeriodUntil(DateTime(2026, 6, 30));
      final clerk = l.getProfiles().firstWhere((p) => p.name == 'Clerk');
      expect(() => l.unlockPeriod(reason: 'x', actor: clerk), isRefused);
    });
  });

  group('8. Every controller change checks permission', () {
    late LedgerController ctrl;
    late String party;
    late String other;
    late String entry;
    late String deleted;
    late String invoice;
    late String attachment;

    setUp(() async {
      useTempDocuments();
      ctrl = await openTestApp();
      party = await ctrl.saveParty(name: 'Allowed');
      other = await ctrl.saveParty(name: 'Other');
      entry = await ctrl.addLedgerEntry(
        voucherType: VoucherType.youGave,
        partyId: party,
        amount: const Money.rupees(100),
      );
      deleted = await ctrl.addLedgerEntry(
        voucherType: VoucherType.youGave,
        partyId: party,
        amount: const Money.rupees(50),
      );
      await ctrl.deleteLedgerEntry(deleted);
      invoice = await ctrl.createInvoice(
        invoiceType: VoucherType.saleInvoice,
        partyId: party,
        invoiceDate: DateTime.now(),
        placeOfSupplyCode: '27',
        gstApplied: false,
        isInterstate: false,
        items: [
          riceLine(const Money.rupees(10)),
        ],
      );
      await ctrl.addEntryAttachments(entry, [photo]);
      attachment = ctrl.getAttachmentsForVoucher(entry).single.id;
    });

    Map<String, Future<Object?> Function()> writes() => {
          'gst switch': () async => ctrl.toggleGstMode(true),
          'accounting mode': () async => ctrl.setAccountingMode(AccountingMode.accountant),
          'business profile': () async =>
              ctrl.updateBusinessProfile(ctrl.profile.copyWith(businessName: 'Mine')),
          'lock period': () async => ctrl.lockPeriodUntil(DateTime(2020)),
          'unlock period': () async => ctrl.unlockPeriod('because'),
          'close year': () async => ctrl.closeFinancialYear('2025-26'),
          'add profile': () => ctrl.saveLocalProfile(name: 'X', role: ProfileRole.owner, pin: '1'),
          'edit own role': () => ctrl.saveLocalProfile(
                id: ctrl.activeProfile!.id,
                name: 'Ravi',
                role: ProfileRole.owner,
              ),
          'remove profile': () async => ctrl.removeLocalProfile(ctrl.profiles.first.id),
          'add bank': () => ctrl.savePaymentAccount(name: 'B', accountType: AccountType.bank),
          'add account': () =>
              ctrl.saveLedgerAccount(code: '5999', name: 'Z', group: AccountGroup.expenses),
          'add party': () => ctrl.saveParty(name: 'N'),
          'edit party': () => ctrl.saveParty(id: party, name: 'N'),
          'archive party': () async => ctrl.archiveParty(party),
          'delete party': () async => ctrl.deleteParty(other),
          'merge': () async => ctrl.mergeParties(sourcePartyId: other, targetPartyId: party),
          'add branch': () => ctrl.saveBranch(name: 'B'),
          'archive branch': () async => ctrl.archiveBranch('x'),
          'add attachment': () => ctrl.addEntryAttachments(entry, [photo]),
          'remove attachment': () async => ctrl.deleteEntryAttachment(attachment),
          'save template': () => ctrl.saveEntryTemplate(
                name: 'T',
                voucherType: VoucherType.cashIn,
                amount: const Money.rupees(1),
              ),
          'delete template': () async => ctrl.deleteEntryTemplate('x'),
          'save recurring': () => ctrl.saveRecurringKhataRule(
                title: 'R',
                partyId: party,
                voucherType: VoucherType.youGave,
                amount: const Money.rupees(1),
                nextRunDate: DateTime.now(),
              ),
          'toggle recurring': () async => ctrl.toggleRecurringKhataRule('x', false),
          'delete recurring': () async => ctrl.deleteRecurringKhataRule('x'),
          'post recurring': () => ctrl.postDueRecurringKhataRules(),
          'split payment': () => ctrl.addSplitPaymentEntry(
                voucherType: VoucherType.youGot,
                partyId: party,
                parts: [
                  SplitPaymentPart(
                    accountId: ctrl.accounts.first.id,
                    mode: PaymentMode.cash,
                    amount: const Money.rupees(1),
                  ),
                ],
              ),
          'interest': () => ctrl.postPartyInterest(
                ctrl.calculatePartyInterest(
                  party,
                  annualRate: const RateBps(1800),
                  asOf: DateTime.now().add(const Duration(days: 200)),
                )!,
              ),
          'write off': () =>
              ctrl.postBadDebtWriteOff(partyId: party, amount: const Money.rupees(1)),
          'follow up': () => ctrl.addPartyFollowup(partyId: party, logType: 'call', note: 'x'),
          'import contacts': () => ctrl.importContacts(const [ParsedContact(name: 'Asha')]),
          'add entry': () => ctrl.addLedgerEntry(
                voucherType: VoucherType.youGave,
                partyId: party,
                amount: const Money.rupees(1),
              ),
          'edit entry': () async => ctrl.updateLedgerEntry(
                id: entry,
                amount: const Money.rupees(1),
                entryDate: DateTime.now(),
                paymentMode: PaymentMode.cash,
                referenceNo: '',
                category: 'General',
                narration: '',
              ),
          'delete entry': () async => ctrl.deleteLedgerEntry(entry),
          'restore': () async => ctrl.restoreLedgerEntry(deleted),
          'purge': () async => ctrl.purgeFromRecycleBin(deleted),
          'cancel invoice': () async => ctrl.cancelInvoice(invoice, reason: 'x'),
          'create invoice': () => ctrl.createInvoice(
                invoiceType: VoucherType.saleInvoice,
                partyId: party,
                invoiceDate: DateTime.now(),
                placeOfSupplyCode: '27',
                gstApplied: false,
                isInterstate: false,
                items: [
                  riceLine(const Money.rupees(10)),
                ],
              ),
          'change password': () async =>
              ctrl.changeVaultPassword(currentPassword: kTestPassword, newPassword: 'zzzzzzzz'),
          'new recovery key': () => ctrl.regenerateRecoveryKey(kTestPassword),
        };

    Map<String, Future<Object?> Function()> exports() => {
          'export file': () => ctrl.exportEncryptedVaultCopy(),
          'statement': () => ctrl.exportPartyStatementPdf(party),
          'statement bytes': () => ctrl.buildPartyStatementPdfBytes(party),
          'invoice pdf': () => ctrl.exportInvoicePdf(invoice),
          for (final f in ReportFormat.values)
            'report as ${f.name}': () => ctrl.exportReport(const ReportTable(title: 'T', columns: [], rows: []), f),
        };

    test('a read-only profile can change nothing and export nothing', () async {
      await actAs(ctrl, ProfileRole.readOnly);
      for (final a in {...writes(), ...exports()}.entries) {
        await expectLater(a.value(), isDenied, reason: a.key);
      }
    });

    test('staff can add entries but not edit, delete, restore, purge, cancel, configure or export', () async {
      await actAs(ctrl, ProfileRole.staff);
      const allowed = {
        'add party', 'add attachment', 'save template', 'save recurring', 'post recurring',
        'split payment', 'interest', 'follow up', 'import contacts', 'add entry', 'create invoice',
      };
      for (final a in {...writes(), ...exports()}.entries) {
        if (allowed.contains(a.key)) {
          await a.value();
        } else {
          await expectLater(a.value(), isDenied, reason: a.key);
        }
      }
    });

    test('a profile limited to one party cannot touch another party through its entries', () async {
      final otherEntry = await ctrl.addLedgerEntry(
        voucherType: VoucherType.youGave,
        partyId: other,
        amount: const Money.rupees(77),
      );
      await actAs(
        ctrl,
        ProfileRole.custom,
        permissions: ProfilePermissions(canDelete: true, restrictedPartyIds: [party]),
      );
      await expectLater(ctrl.deleteLedgerEntry(otherEntry), isDenied);
      await expectLater(
        ctrl.mergeParties(sourcePartyId: other, targetPartyId: party),
        isDenied,
      );
      await expectLater(ctrl.saveParty(name: 'Brand new'), isDenied);
      expect(ctrl.getPartySummary(other), isNull);
      expect(ctrl.queryEntries().any((e) => e.partyId == other), isFalse);
      expect(ctrl.recentEntries.any((e) => e.partyId == other), isFalse);
      expect(ctrl.getPartyLedgerRows(other), isEmpty);
      expect(ctrl.getJournalLinesForVoucher(otherEntry), isEmpty);
      expect(ctrl.dashboardStats, isNull, reason: 'business totals would reveal other parties');
      expect(() => ctrl.getTrialBalance(), isDenied);
      expect(ctrl.getAgingReport(receivables: true).map((r) => r.partySummary.party.id), [party]);
      await ctrl.deleteLedgerEntry(entry);
    });

    test('a profile limited to one branch posts to that branch only', () async {
      final north = await ctrl.saveBranch(name: 'North');
      final south = await ctrl.saveBranch(name: 'South');
      await actAs(
        ctrl,
        ProfileRole.custom,
        permissions: ProfilePermissions(restrictedBranchIds: [north]),
      );
      final e = await ctrl.addLedgerEntry(
        voucherType: VoucherType.youGave,
        partyId: party,
        amount: const Money.rupees(5),
      );
      expect(ctrl.queryEntries().single.id, e);
      expect(ctrl.queryEntries().single.branchId, north);
      await expectLater(
        ctrl.addLedgerEntry(
          voucherType: VoucherType.youGave,
          partyId: party,
          amount: const Money.rupees(5),
          branchId: south,
        ),
        isDenied,
      );
    });
  });

  group('9. Profiles', () {
    setUp(useTempDocuments);

    test('staff cannot promote themselves, but can change their own PIN', () async {
      final ctrl = await openTestApp();
      final me = await actAs(ctrl, ProfileRole.staff);
      await expectLater(
        ctrl.saveLocalProfile(id: me.id, name: 'Ravi', role: ProfileRole.owner),
        isDenied,
      );
      expect(ctrl.activeProfile!.role, ProfileRole.staff);

      await expectLater(ctrl.changeOwnPin(currentPin: '0000', newPin: '2222'), isRefused);
      await ctrl.changeOwnPin(currentPin: '1111', newPin: '2222');
      await actAsOwner(ctrl);
      final updated = ctrl.profiles.firstWhere((p) => p.id == me.id);
      await expectLater(ctrl.switchProfile(updated, pin: '1111'), isRefused);
      await ctrl.switchProfile(updated, pin: '2222');
      expect(ctrl.activeProfile!.id, me.id);
    });

    test('the last owner cannot be demoted or removed', () async {
      final ctrl = await openTestApp();
      final owner = ctrl.activeProfile!;
      await ctrl.changeOwnPin(newPin: kOwnerPin);
      await ctrl.saveLocalProfile(name: 'Asha', role: ProfileRole.partner, pin: '5555');
      await expectLater(
        ctrl.saveLocalProfile(id: owner.id, name: owner.name, role: ProfileRole.staff),
        isRefused,
      );
      await expectLater(ctrl.removeLocalProfile(owner.id), isRefused);
      expect(ctrl.profiles.where((p) => p.isOwner), hasLength(1));

      final second = await ctrl.saveLocalProfile(name: 'Two', role: ProfileRole.owner, pin: '7777');
      await ctrl.switchProfile(ctrl.profiles.firstWhere((p) => p.id == second), pin: '7777');
      await ctrl.removeLocalProfile(owner.id);
      expect(ctrl.profiles.where((p) => p.isOwner).single.id, second);
    });

    test('other profiles cannot be added while the owner has no PIN', () async {
      final ctrl = await openTestApp();
      await expectLater(
        ctrl.saveLocalProfile(name: 'Ravi', role: ProfileRole.staff, pin: '1111'),
        isRefused,
      );
      expect(ctrl.profiles, hasLength(1));
    });

    test('opening a file with profiles asks who is using it and shows nothing until then', () async {
      final ctrl = await openTestApp();
      await ctrl.saveParty(name: 'Secret Party', openingBalance: const Money.rupees(10));
      await actAs(ctrl, ProfileRole.staff);
      final ref = ctrl.activeVaultRef!;
      await ctrl.lockVault();
      await ctrl.unlockVault(ref, kTestPassword);

      expect(ctrl.needsProfileChoice, isTrue);
      expect(ctrl.activeProfile, isNull);
      expect(ctrl.parties, isEmpty);
      expect(ctrl.recentEntries, isEmpty);
      expect(ctrl.dashboardStats, isNull);
      expect(ctrl.queryEntries(), isEmpty);
      await expectLater(ctrl.saveParty(name: 'X'), isDenied);

      await ctrl.switchProfile(ctrl.profiles.firstWhere((p) => p.name == 'Ravi'), pin: '1111');
      expect(ctrl.needsProfileChoice, isFalse);
      expect(ctrl.parties.single.party.name, 'Secret Party');
    });

    test('a file with one owner and no PIN opens straight away', () async {
      final ctrl = await openTestApp();
      final ref = ctrl.activeVaultRef!;
      await ctrl.lockVault();
      await ctrl.unlockVault(ref, kTestPassword);
      expect(ctrl.needsProfileChoice, isFalse);
      expect(ctrl.activeProfile!.isOwner, isTrue);
    });

    test('five wrong PINs block further tries for a while', () async {
      final ctrl = await openTestApp();
      await actAs(ctrl, ProfileRole.staff);
      for (var i = 0; i < 5; i++) {
        await expectLater(
          ctrl.switchProfile(ctrl.profiles.firstWhere((p) => p.isOwner), pin: '000$i'),
          isRefused,
        );
      }
      await expectLater(actAsOwner(ctrl), isRefused, reason: 'right PIN, but still blocked');
    });

    test('the recovery key resets a forgotten owner PIN', () async {
      final ctrl = await openTestApp();
      final phrase = await ctrl.regenerateRecoveryKey(kTestPassword);
      await actAs(ctrl, ProfileRole.staff);
      await expectLater(
        ctrl.resetOwnerPin(recoveryKey: kTestPassword, newPin: '8888'),
        isRefused,
        reason: 'staff know the file password, so it must not work here',
      );
      await ctrl.resetOwnerPin(recoveryKey: phrase, newPin: '8888');
      expect(ctrl.activeProfile!.isOwner, isTrue);
      expect(ctrl.activeProfile!.hasPin, isTrue);
    });
  });

  group('10. Balance and profit permissions', () {
    setUp(useTempDocuments);

    test('profit reports are refused without the profit permission', () async {
      final ctrl = await openTestApp();
      await actAs(ctrl, ProfileRole.staff);
      expect(ctrl.canViewProfit, isFalse);
      expect(() => ctrl.getProfitAndLoss(), isDenied);
      expect(() => ctrl.getBalanceSheet(), isDenied);
      expect(() => ctrl.getTrialBalance(), isDenied);
    });

    test('exports that contain balances are refused without the balance permission', () async {
      final ctrl = await openTestApp();
      final p = await ctrl.saveParty(name: 'P', openingBalance: const Money.rupees(10));
      await actAs(
        ctrl,
        ProfileRole.custom,
        permissions: const ProfilePermissions(canViewBalances: false),
      );
      await expectLater(ctrl.exportPartyStatementPdf(p), isDenied);
      expect(() => ctrl.getAgeingTable(receivables: true), isDenied);
      expect(() => ctrl.runReport(ReportPresets.sales.first), isDenied);
      expect(ctrl.assets, isEmpty);
      expect(() => ctrl.getAgingReport(receivables: true), isDenied);
      expect(ctrl.getCollectTodayList, isDenied);
      expect(ctrl.dashboardStats, isNull);
    });

    testWidgets('no screen shows a balance to a profile that may not see balances', (tester) async {
      tester.view.physicalSize = const Size(1500, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      late LedgerController ctrl;
      await tester.runAsync(() async {
        ctrl = await openTestApp(openingCash: const Money.rupees(98765));
        await ctrl.saveParty(name: 'Hidden Balance Co', openingBalance: const Money.rupees(43210));
      });
      await tester.pumpWidget(SmrtLedgerApp(controller: ctrl));

      Future<Set<String>> visit() async {
        final seen = <String>{};
        for (final tab in ['Overview', 'Parties', 'Cashbook', 'Reports', 'Settings']) {
          await tester.tap(find.text(tab).first);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));
          seen.addAll([
            for (final t in tester.widgetList<Text>(find.bySubtype<Text>())) t.data ?? '',
            for (final t in tester.widgetList<EditableText>(find.byType(EditableText)))
              t.controller.text,
          ]);
        }
        return seen;
      }

      final secret = RegExp('43,210|98,765|1,41,975|43\\.2|98\\.7|43210|98765');
      expect((await visit()).where(secret.hasMatch), isNotEmpty, reason: 'the owner sees them');

      await tester.runAsync(() => actAs(
            ctrl,
            ProfileRole.custom,
            permissions: const ProfilePermissions(canViewBalances: false, canViewProfit: false),
          ));
      await tester.pump();
      expect((await visit()).where(secret.hasMatch), isEmpty);
      expect(tester.takeException(), isNull);
    });
  });
}
