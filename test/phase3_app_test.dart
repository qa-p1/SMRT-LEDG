import 'package:flutter_test/flutter_test.dart';
import 'package:smrt_ledger/core/constants/accounting_constants.dart';
import 'package:smrt_ledger/core/crypto/smrt_vault_codec.dart';
import 'package:smrt_ledger/core/database/ledger_database.dart';
import 'package:smrt_ledger/core/models/bill_draft.dart';
import 'package:smrt_ledger/core/models/bill_settings.dart';
import 'package:smrt_ledger/core/models/money.dart';
import 'package:smrt_ledger/core/models/vault_entities.dart';
import 'package:smrt_ledger/core/state/ledger_controller.dart';

import 'support/app_harness.dart';

/// Bills as the screens use them: through the controller, with the person in use checked every time.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(useTempDocuments);

  late LedgerController ctrl;
  late String asha, bina;
  Money rs(int r) => Money.rupees(r);

  setUp(() async {
    ctrl = LedgerController();
    await ctrl.createNewVault(
      businessName: 'Rao Traders',
      password: kTestPassword,
      stateCode: '27',
      gstEnabled: false,
      kdfParams: Argon2Params.testFast,
    );
    asha = await ctrl.saveParty(name: 'Asha');
    bina = await ctrl.saveParty(name: 'Bina');
  });
  tearDown(() => ctrl.lockVault(silent: true));

  BillDraft draft(String party, {VoucherType type = VoucherType.saleInvoice, String? branch, int rate = 100}) =>
      BillDraft(
        type: type,
        partyId: party,
        date: DateTime.now(),
        lines: [BillLine(name: 'Rice', rate: rs(rate), unit: 'KG', hsn: '1006')],
        branchId: branch,
      );

  Future<void> workAs(ProfileRole role, ProfilePermissions permissions) async {
    await actAs(ctrl, role, permissions: permissions);
  }

  group('What a limited profile sees and does', () {
    const base = ProfilePermissions(canView: true, canCreate: true, canEdit: true, canDelete: true, canExport: true);

    test('only bills of its own parties, posted or not', () async {
      final a = await ctrl.saveBill(draft(asha));
      final b = await ctrl.saveBill(draft(bina));
      final quote = await ctrl.saveBill(draft(bina, type: VoucherType.estimate));
      await workAs(ProfileRole.custom, base.copyWith(restrictedPartyIds: [asha]));
      expect(ctrl.findBills().map((i) => i.id), [a]);
      expect(ctrl.getInvoiceById(b), isNull);
      for (final hidden in [b, quote]) {
        await expectLater(ctrl.saveBill(draft(bina), id: hidden), throwsA(isA<PermissionDeniedException>()));
        await expectLater(ctrl.deleteBill(hidden), throwsA(isA<PermissionDeniedException>()));
        await expectLater(ctrl.billPdf(hidden), throwsA(isA<PermissionDeniedException>()));
      }
      // Nor can it move its own bill to a party it may not see, or take one over.
      await expectLater(ctrl.saveBill(draft(bina), id: a), throwsA(isA<PermissionDeniedException>()));
      await expectLater(ctrl.saveBill(draft(asha), id: quote), throwsA(isA<PermissionDeniedException>()));
    });

    test('someone who only sees their own work sees the quotes they made', () async {
      await ctrl.saveBill(draft(asha, type: VoucherType.estimate));
      await ctrl.saveBill(draft(asha));
      await workAs(ProfileRole.custom, const ProfilePermissions(canView: false, canCreate: true));
      final mine = await ctrl.saveBill(draft(asha, type: VoucherType.estimate));
      final bill = await ctrl.saveBill(draft(asha));
      expect(ctrl.findBills().map((i) => i.id).toSet(), {mine, bill});
    });

    test('money, cheques, recurring bills and GST returns follow the same limits', () async {
      await workAs(
        ProfileRole.custom,
        const ProfilePermissions(canView: true, canCreate: true).copyWith(restrictedPartyIds: [asha]),
      );
      Matcher denied = throwsA(isA<PermissionDeniedException>());
      await expectLater(ctrl.recordPayment(partyId: bina, received: true, amount: rs(5)), denied);
      expect(() => ctrl.getGstData(DateTime(2026, 4), DateTime(2026, 4, 30)), denied);
      expect(() => ctrl.getTaxAtSource(DateTime(2026, 4), DateTime(2026, 4, 30)), denied);
      await expectLater(ctrl.saveBillSettings(const BillSettings()), denied);
      await expectLater(ctrl.addGstRate(const RateBps(700), from: DateTime.now()), denied);
      await expectLater(
        ctrl.saveRecurringBill(title: 'x', bill: draft(bina), frequency: 'monthly', nextRunDate: DateTime.now()),
        denied,
      );
      final cheque = await ctrl.recordPayment(
        partyId: asha, received: true, amount: rs(5), mode: PaymentMode.cheque, //
        chequeDate: DateTime.now().add(const Duration(days: 9)),
      );
      expect(cheque, isNull);
      expect(ctrl.getCheques(), hasLength(1));
    });
  });

  group('Bill settings', () {
    test('are kept in the file and read back', () async {
      const s = BillSettings(
        paper: BillPaper.thermal80,
        customFields: ['PO number'],
        hsnDigits: 6,
        prefixes: {VoucherType.creditNote: 'CRN'},
        dueDays: 15,
        lutNumber: 'AD270326000001A',
      );
      await ctrl.saveBillSettings(s);
      expect(ctrl.billSettings.toJson(), s.toJson());
      final note = await ctrl.saveBill(draft(asha, type: VoucherType.creditNote));
      expect(ctrl.getInvoiceById(note)!.invoiceNo, startsWith('CRN/'));
    });

    test('a prefix must fit a GST invoice number and belong to one kind of document', () async {
      for (final bad in ['CN 1', 'TOOLONG', 'क', 'INV']) {
        await expectLater(
          ctrl.saveBillSettings(BillSettings(prefixes: {VoucherType.creditNote: bad})),
          throwsA(isA<FinancialIntegrityException>()),
          reason: bad,
        );
      }
      await expectLater(
        ctrl.updateBusinessProfile(ctrl.profile.copyWith(invoicePrefix: 'CN')),
        throwsA(isA<FinancialIntegrityException>()),
        reason: 'credit notes use CN already',
      );
    });

    test('numbers can run on without starting again each year', () async {
      await ctrl.updateBusinessProfile(ctrl.profile.copyWith(resetSeriesPerFy: false, invoicePrefix: 'A'));
      final id = await ctrl.saveBill(draft(asha));
      expect(ctrl.getInvoiceById(id)!.invoiceNo, matches(r'^A/\d\d-\d\d/0001$'));
    });
  });

  test('items used before are offered again with their last rate, unit and HSN', () async {
    await ctrl.saveBill(draft(asha, rate: 90));
    await ctrl.saveBill(draft(asha, rate: 95));
    await ctrl.saveBill(draft(asha, rate: 70, type: VoucherType.purchaseBill), customNumber: 'S1');
    final sale = ctrl.itemsUsedBefore(forSale: true).single;
    expect((sale.name, sale.rate, sale.unit, sale.hsn), ('Rice', rs(95), 'KG', '1006'));
    expect(ctrl.itemsUsedBefore(forSale: false).single.rate, rs(70));
  });

  test('a new file with GST has it on bills of any date; switched on later, from the chosen day', () async {
    final day = DateTime(DateTime.now().year - 1, 5);
    expect(ctrl.gstAppliesTo(VoucherType.saleInvoice, day), isFalse);
    await ctrl.toggleGstMode(true, effectiveDate: DateTime(day.year, 6));
    expect(ctrl.gstAppliesTo(VoucherType.saleInvoice, day), isFalse);
    expect(ctrl.gstAppliesTo(VoucherType.saleInvoice, DateTime(day.year, 6)), isTrue);
    final other = await openTestApp(gstEnabled: true);
    expect(other.gstAppliesTo(VoucherType.saleInvoice, day), isTrue);
  });

  test('a cancelled bill can leave its payment as an advance', () async {
    final id = await ctrl.saveBill(draft(asha), paidNow: rs(40));
    await ctrl.cancelInvoice(id, reason: 'x', keepPayments: true);
    expect(ctrl.getPartySummary(asha)!.netBalance, -rs(40));
  });

  test('money given back to a customer uses up their advance, not a later bill', () async {
    final p = await ctrl.saveParty(name: 'Refund');
    await ctrl.recordPayment(partyId: p, received: true, amount: const Money.rupees(300));
    await ctrl.recordPayment(partyId: p, received: false, amount: const Money.rupees(200));
    expect(ctrl.getPartySummary(p)!.netBalance, -const Money.rupees(100));
    final bill = await ctrl.saveBill(BillDraft(
      type: VoucherType.saleInvoice,
      partyId: p,
      date: DateTime.now(),
      lines: [const BillLine(name: 'Tea', rate: Money.rupees(250))],
    ));
    expect(ctrl.getInvoiceById(bill)!.balanceDue, const Money.rupees(150));
  });

  test('a quote goes to the Recycle Bin and comes back', () async {
    final id = await ctrl.saveBill(draft(asha, type: VoucherType.estimate));
    await ctrl.deleteBill(id);
    expect(ctrl.findBills(), isEmpty);
    expect(ctrl.deletedQuotes.single.id, id);
    await ctrl.restoreBill(id);
    expect(ctrl.findBills().single.id, id);
    expect(ctrl.deletedQuotes, isEmpty);
  });

  test('the year cannot start in another month once there are quotes or bills', () async {
    await ctrl.saveBill(draft(asha, type: VoucherType.estimate));
    await expectLater(
      ctrl.updateBusinessProfile(ctrl.profile.copyWith(fyStartMonth: 1)),
      throwsA(isA<FinancialIntegrityException>()),
    );
  });
}
