import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:smrt_ledger/core/constants/accounting_constants.dart';
import 'package:smrt_ledger/core/database/ledger_database.dart';
import 'package:smrt_ledger/core/database/open_items.dart';
import 'package:smrt_ledger/core/models/bill_draft.dart';
import 'package:smrt_ledger/core/models/money.dart';
import 'package:smrt_ledger/core/models/payments.dart';
import 'package:smrt_ledger/core/storage/sqlite_engine.dart';

void main() {
  late LedgerDatabase db;
  late String cash, bank, asha, supplier;
  late DateTime today;

  setUp(() async {
    final session = await SmrtSqliteEngine.openEmpty();
    addTearDown(session.disposeAndWipe);
    addTearDown(() {
      expect(db.getTrialBalance().isBalanced, isTrue);
      expect(db.getBalanceSheet().isBalanced, isTrue);
      expect(db.db.select('PRAGMA foreign_key_check;'), isEmpty);
    });
    db = LedgerDatabase(session.db)
      ..initializeNewVault(businessName: 'Rao', stateCode: '27', gstin: '27AABCB4821K1Z8');
    // GST from long ago, so that bills with older dates carry it too.
    final p = db.getBusinessProfile();
    db.updateBusinessProfile(p.copyWith(gstEffectiveDate: DateTime(2017, 7)));
    final accounts = db.getPaymentAccounts();
    cash = accounts.firstWhere((a) => a.accountType == AccountType.cash).id;
    bank = accounts.firstWhere((a) => a.accountType == AccountType.bank).id;
    asha = db.saveParty(name: 'Asha', stateCode: '27', creditDays: 15);
    supplier = db.saveParty(
      name: 'Supply Co',
      partyType: PartyType.supplier,
      stateCode: '24',
      gstin: '24BBCPP7182E1Z9',
    );
    final now = DateTime.now();
    today = DateTime(now.year, now.month, now.day);
  });

  Money rs(num rupees) => Money.paise((rupees * 100).round());
  DateTime ago(int days) => DateTime(today.year, today.month, today.day - days);
  Money owes(String party) => db.getPartySummary(party)!.netBalance;
  Matcher refused([String? saying]) => throwsA(
        isA<FinancialIntegrityException>().having((e) => e.message, 'message', contains(saying ?? '')),
      );
  Money accountBalance(String code) {
    final r = db.db.select(
      '''
      SELECT COALESCE(SUM(j.debit_paise - j.credit_paise), 0) AS n FROM journal_lines j
      INNER JOIN accounts a ON a.id = j.account_id INNER JOIN vouchers v ON v.id = j.voucher_id
      WHERE a.code = ? AND v.deleted_at IS NULL AND v.status != 'cancelled';
      ''',
      [code],
    ).first;
    return Money.paise((r['n'] as num).toInt());
  }

  BillLine item(num rate, {int gst = 0, num qty = 1, String name = 'Rice'}) => BillLine(
        name: name,
        hsn: '1006',
        rate: rs(rate),
        quantity: QtyMilli((qty * 1000).round()),
        gstRate: RateBps(gst),
      );
  BillDraft draft(
    num rate, {
    VoucherType type = VoucherType.saleInvoice,
    String? party,
    int daysAgo = 0,
    int gst = 0,
    num qty = 1,
    String number = '',
    String? source,
    ItcStatus itc = ItcStatus.eligible,
    bool rcm = false,
    RateBps tds = RateBps.zero,
    SupplyKind kind = SupplyKind.regular,
    DateTime? due,
    String irn = '',
  }) =>
      BillDraft(
        type: type,
        partyId: party ?? asha,
        date: ago(daysAgo),
        dueDate: due,
        lines: [item(rate, gst: gst, qty: qty)],
        number: number,
        sourceId: source,
        itc: itc,
        isReverseCharge: rcm,
        tdsRate: tds,
        supplyKind: kind,
        irn: irn,
      );
  String sell(num rate, {int daysAgo = 0, int gst = 0, Money paid = Money.zero}) =>
      db.saveBill(draft(rate, daysAgo: daysAgo, gst: gst), paidNow: paid, accountId: cash);
  void state(String bill, InvoiceStatus status, Money paid) {
    final b = db.getInvoiceById(bill)!;
    expect((b.status, b.paidAmount), (status, paid));
  }

  group('Numbers and drafts', () {
    test('a draft has no number, is not in the books, and gets both when it is finished', () {
      final id = db.saveBill(draft(500), draft: true);
      expect(db.getInvoiceById(id)!.isDraft, isTrue);
      expect(owes(asha), Money.zero);
      sell(100);
      db.saveBill(draft(600), id: id);
      final b = db.getInvoiceById(id)!;
      expect(b.invoiceNo, endsWith('/0002'));
      expect(b.status, InvoiceStatus.sent);
      expect(owes(asha), rs(700));
      expect(() => db.saveBill(draft(600), id: id, draft: true), refused('cannot become a draft'));
    });

    test('saving twice by accident makes one bill', () {
      final a = db.saveBill(draft(500), idempotencyKey: 'tap');
      expect(db.saveBill(draft(500), idempotencyKey: 'tap'), a);
      expect(db.findBills(), hasLength(1));
    });

    test('the same supplier bill cannot be entered twice in a year, another supplier may use the number', () {
      BillDraft bought(String party) => draft(100, type: VoucherType.purchaseBill, party: party, number: 'A-1');
      final first = db.saveBill(bought(supplier));
      expect(() => db.saveBill(bought(supplier)), refused('already entered'));
      final other = db.saveParty(name: 'Other', partyType: PartyType.supplier);
      db.saveBill(bought(other));
      // Correcting the number of an entered bill is fine.
      db.saveBill(draft(100, type: VoucherType.purchaseBill, party: supplier, number: 'A-2'), id: first);
      expect(db.getInvoiceById(first)!.invoiceNo, 'A-2');
    });

    test('quotes and orders are not in the books and can become a bill', () {
      final quote = db.saveBill(draft(900, type: VoucherType.estimate));
      expect(owes(asha), Money.zero);
      final d = BillDraft.of(db.getInvoiceById(quote)!)
          .turnInto(VoucherType.saleInvoice, on: today, source: quote);
      final bill = db.saveBill(d);
      expect(owes(asha), rs(900));
      expect(db.getRelatedBills(quote).single.id, bill);
      expect(db.getRelatedBills(bill).single.id, quote);
    });

    test('a deleted quote can be brought back', () {
      final quote = db.saveBill(draft(900, type: VoucherType.estimate));
      db.deleteUnpostedBill(quote);
      expect(db.findBills(), isEmpty);
      expect(db.getDeletedUnpostedBills().single.id, quote);
      db.restoreUnpostedBill(quote);
      expect(db.findBills().single.id, quote);
    });
  });

  group('Editing a bill', () {
    test('keeps the number and the old version, and posts the new amounts', () {
      final id = sell(1000, gst: 1800, paid: rs(200));
      final no = db.getInvoiceById(id)!.invoiceNo;
      db.saveBill(draft(500, gst: 1800), id: id, editReason: 'Wrong quantity');
      final b = db.getInvoiceById(id)!;
      expect(b.invoiceNo, no);
      expect(b.grandTotal, rs(590));
      expect(b.version, 2);
      expect(owes(asha), rs(390));
      state(id, InvoiceStatus.partlyPaid, rs(200));
      final versions = db.getEntityVersions('invoice', id);
      expect(versions.map((v) => v.version), [2, 1]);
      final first = jsonDecode(versions.last.snapshotJson) as Map;
      expect(first['grand_total_paise'], 118000);
      expect((first['items'] as List).single['unit_price_paise'], 100000);
      expect(versions.first.reason, 'Wrong quantity');
    });

    test('can move to another party with its payment staying behind as an advance', () {
      final bina = db.saveParty(name: 'Bina');
      final id = sell(300);
      db.saveBill(draft(300, party: bina), id: id);
      expect(owes(asha), Money.zero);
      expect(owes(bina), rs(300));
    });

    test('is refused in a locked period, for another year, and once it is an e-invoice', () {
      final locked = sell(100, daysAgo: 40);
      db.lockPeriodUntil(ago(30));
      expect(() => db.saveBill(draft(200, daysAgo: 0), id: locked), throwsA(isA<PeriodLockedException>()));
      expect(() => db.saveBill(draft(200, daysAgo: 35)), throwsA(isA<PeriodLockedException>()));
      final id = sell(100);
      expect(() => db.saveBill(draft(100, daysAgo: -400), id: id), refused('financial year'));
      final reg = db.saveBill(draft(100, irn: 'abc'));
      expect(() => db.saveBill(draft(200, irn: 'abc'), id: reg), refused('e-invoice'));
    });
  });

  group('What counts as paid', () {
    test('an advance settles the bill made after it (spec §5)', () {
      db.recordPayment(partyId: asha, received: true, amount: rs(500), accountId: cash, date: ago(3));
      final a = sell(300);
      final b = sell(400);
      state(a, InvoiceStatus.paid, rs(300));
      state(b, InvoiceStatus.partlyPaid, rs(200));
      expect(owes(asha), rs(200));
    });

    test('a payment without a bill goes to the oldest first, also to old balances', () {
      db.addLedgerEntry(voucherType: VoucherType.youGave, partyId: asha, amount: rs(100), entryDate: ago(9));
      final a = sell(300, daysAgo: 5);
      final b = sell(300, daysAgo: 2);
      db.recordPayment(partyId: asha, received: true, amount: rs(350), accountId: cash);
      state(a, InvoiceStatus.partlyPaid, rs(250));
      state(b, InvoiceStatus.sent, Money.zero);
    });

    test('one payment can be shared over chosen bills', () {
      final a = sell(300, daysAgo: 5);
      final b = sell(400, daysAgo: 2);
      final pay = db.recordPayment(
        partyId: asha,
        received: true,
        amount: rs(450),
        accountId: bank,
        bills: {b: rs(400), a: rs(50)},
      )!;
      state(a, InvoiceStatus.partlyPaid, rs(50));
      state(b, InvoiceStatus.paid, rs(400));
      expect(db.getBillPayments(b).single.amount, rs(400));
      db.deleteLedgerEntry(pay);
      state(a, InvoiceStatus.sent, Money.zero);
      state(b, InvoiceStatus.sent, Money.zero);
      db.restoreLedgerEntry(pay);
      state(b, InvoiceStatus.paid, rs(400));
    });

    test('a bill cannot be paid twice, or by a payment to somebody else', () {
      final a = sell(300);
      Object pay(String party, bool received, num amount, num share) => db.recordPayment(
          partyId: party, received: received, amount: rs(amount), accountId: cash, bills: {a: rs(share)})!;
      expect(() => pay(asha, true, 400, 350), refused('Only'));
      expect(() => pay(asha, true, 100, 200), refused('only'));
      expect(() => pay(supplier, true, 100, 100), refused());
      expect(() => pay(asha, false, 100, 100), refused('cannot settle'));
      pay(asha, true, 300, 300);
      expect(() => pay(asha, true, 300, 300), refused('Only'));
    });

    test('an early payment discount and TDS settle the rest of the bill', () {
      final a = sell(1000);
      db.recordPayment(
        partyId: asha,
        received: true,
        amount: rs(960),
        discount: rs(20),
        tds: rs(20),
        tdsSection: '393(1) 6(iii)',
        accountId: bank,
        bills: {a: rs(1000)},
      );
      state(a, InvoiceStatus.paid, rs(1000));
      expect(owes(asha), Money.zero);
      expect(accountBalance(SystemAccountCodes.discountAllowed), rs(20));
      expect(accountBalance(SystemAccountCodes.tdsReceivable), rs(20));
      expect(db.getBillPayments(a), hasLength(3));
    });

    test('making a payment smaller takes its share of the last bill away', () {
      final a = sell(300, daysAgo: 5);
      final b = sell(300, daysAgo: 2);
      final pay = db.recordPayment(
          partyId: asha, received: true, amount: rs(600), accountId: cash, bills: {a: rs(300), b: rs(300)})!;
      db.updateLedgerEntry(
        id: pay,
        amount: rs(400),
        entryDate: today,
        paymentMode: PaymentMode.cash,
        referenceNo: '',
        category: 'x',
        narration: '',
      );
      state(a, InvoiceStatus.paid, rs(300));
      state(b, InvoiceStatus.partlyPaid, rs(100));
    });

    test('a customer in credit can still pay with the bill', () {
      db.recordPayment(partyId: asha, received: true, amount: rs(500), accountId: cash);
      final a = sell(300, paid: rs(300));
      state(a, InvoiceStatus.paid, rs(300));
      expect(owes(asha), rs(-500));
      final b = sell(500);
      state(b, InvoiceStatus.paid, rs(500));
    });

    test('a bill is overdue by its due date, not by what is stored', () {
      final id = db.saveBill(draft(100, daysAgo: 20, due: ago(1)));
      expect(db.getInvoiceById(id)!.statusOn(today), InvoiceStatus.overdue);
      expect(db.getInvoiceById(id)!.statusOn(ago(1)), InvoiceStatus.sent);
    });
  });

  group('Returns and notes', () {
    String giveBack(String bill, num rate, {VoucherType type = VoucherType.salesReturn, String? party, int gst = 0}) =>
        db.saveBill(draft(rate, type: type, source: bill, party: party, gst: gst));

    test('a part of the goods comes back on a partly paid bill (spec §5)', () {
      final a = sell(1000, gst: 1800, paid: rs(600)); // 1,180
      final note = giveBack(a, 300, gst: 1800); // 354
      state(a, InvoiceStatus.partlyPaid, rs(954));
      expect(owes(asha), rs(226));
      expect(db.getInvoiceById(note)!.invoiceNo, startsWith('SR/'));
      // Output GST fell by the tax on the returned goods.
      expect(accountBalance(SystemAccountCodes.outputCgst), rs(-(90 - 27)));

      giveBack(a, 400, gst: 1800); // 472: more than was unpaid, so the rest is an advance
      state(a, InvoiceStatus.paid, rs(1180));
      expect(owes(asha), rs(-246));
      expect(() => giveBack(a, 400, gst: 1800), refused('already returned'));
    });

    test('a bill with a return cannot be cancelled or deleted before the return', () {
      final a = sell(1000);
      final note = giveBack(a, 300);
      expect(() => db.cancelInvoice(a, reason: 'x'), refused('Cancel that first'));
      expect(() => db.deleteLedgerEntry(db.getInvoiceById(a)!.ledgerEntryId!), refused('Cancel that first'));
      db.cancelInvoice(note, reason: 'Mistake');
      state(a, InvoiceStatus.sent, Money.zero);
      db.cancelInvoice(a, reason: 'x');
      expect(owes(asha), Money.zero);
    });

    test('a purchase return gives back the input GST', () {
      final p = db.saveBill(draft(1000, type: VoucherType.purchaseBill, party: supplier, gst: 500, number: 'X1'));
      expect(accountBalance(SystemAccountCodes.inputIgst), rs(50));
      giveBack(p, 200, type: VoucherType.purchaseReturn, party: supplier, gst: 500);
      expect(accountBalance(SystemAccountCodes.inputIgst), rs(40));
      expect(owes(supplier), rs(-840));
    });

    test('a debit note to a customer adds to what they owe and can be paid', () {
      final n = db.saveBill(draft(50, type: VoucherType.saleDebitNote));
      expect(owes(asha), rs(50));
      db.recordPayment(partyId: asha, received: true, amount: rs(50), accountId: cash, bills: {n: rs(50)});
      state(n, InvoiceStatus.paid, rs(50));
    });
  });

  group('Cancelling a bill', () {
    test('the money can stay with the party as an advance', () {
      final a = sell(500, paid: rs(500));
      db.cancelInvoice(a, reason: 'Wrong items', keepPayments: true);
      expect(owes(asha), rs(-500));
      final b = sell(500);
      state(b, InvoiceStatus.paid, rs(500));
    });
  });

  group('Tax on bills', () {
    test('the place of supply decides between CGST with SGST and IGST', () {
      final far = db.saveParty(name: 'Far', stateCode: '29');
      expect(db.totalsOf(draft(100, gst: 1800)).cgst, rs(9));
      expect(db.totalsOf(draft(100, gst: 1800, party: far)).igst, rs(18));
      final noState = db.saveParty(name: 'Walk-in');
      expect(db.totalsOf(draft(100, gst: 1800, party: noState)).cgst, rs(9));
      final p = db.totalsOf(draft(100, gst: 1800, type: VoucherType.purchaseBill, party: supplier));
      expect(p.igst, rs(18), reason: 'the supplier is in Gujarat');
    });

    test('GST that cannot be claimed is part of the cost', () {
      db.saveBill(draft(1000,
          type: VoucherType.purchaseBill, party: supplier, gst: 1800, number: 'C1', itc: ItcStatus.blocked));
      expect(accountBalance(SystemAccountCodes.inputIgst), Money.zero);
      expect(accountBalance(SystemAccountCodes.purchases), rs(1180));
    });

    test('under reverse charge we owe the tax to the government, not to the supplier', () {
      db.saveBill(draft(1000,
          type: VoucherType.purchaseBill, party: supplier, gst: 500, number: 'R1', rcm: true));
      expect(owes(supplier), rs(-1000));
      expect(accountBalance(SystemAccountCodes.reverseChargePayable), rs(-50));
      expect(accountBalance(SystemAccountCodes.inputIgst), rs(50));
    });

    test('TDS on a purchase bill lowers what we pay the supplier', () {
      BillDraft d(int bps) => draft(1000,
          type: VoucherType.purchaseBill, party: supplier, gst: 1800, number: 'T1', tds: RateBps(bps));
      final id = db.saveBill(d(200));
      expect(owes(supplier), rs(-1160));
      state(id, InvoiceStatus.partlyPaid, rs(20));
      expect(accountBalance(SystemAccountCodes.tdsPayable), rs(-20));
      db.saveBill(d(100), id: id);
      expect(accountBalance(SystemAccountCodes.tdsPayable), rs(-10));
      db.saveBill(d(0), id: id);
      expect(accountBalance(SystemAccountCodes.tdsPayable), Money.zero);
      expect(owes(supplier), rs(-1180));
    });

    test('a composition dealer charges no GST and cannot claim any', () {
      db.updateBusinessProfile(db.getBusinessProfile().copyWith(compositionScheme: true));
      final s = db.getInvoiceById(sell(1000, gst: 1800))!;
      expect(s.totalTax, Money.zero);
      expect(s.isComposition, isTrue);
      db.saveBill(draft(1000, type: VoucherType.purchaseBill, party: supplier, gst: 1800, number: 'K1'));
      expect(accountBalance(SystemAccountCodes.purchases), rs(1180));
    });

    test('GST switched on mid-year starts on its date and leaves older bills alone (spec §5)', () {
      db.updateBusinessProfile(db.getBusinessProfile().copyWith(gstEnabled: false));
      final before = sell(1000, daysAgo: 20, gst: 1800);
      expect(db.getInvoiceById(before)!.grandTotal, rs(1000));
      db.updateBusinessProfile(
        db.getBusinessProfile().copyWith(gstEnabled: true, gstEffectiveDate: ago(10)),
      );
      expect(db.getInvoiceById(before)!.grandTotal, rs(1000));
      expect(db.getInvoiceById(sell(1000, daysAgo: 11, gst: 1800))!.totalTax, Money.zero);
      expect(db.getInvoiceById(sell(1000, daysAgo: 10, gst: 1800))!.totalTax, rs(180));
    });

    test('a new GST rate never changes a bill already made (spec §5)', () {
      final id = sell(1000, gst: 1800);
      final before = db.getInvoiceById(id)!;
      db.addGstRate(const RateBps(2200), from: DateTime(today.year, today.month, today.day + 1));
      expect(db.gstRatesFor(today).map((r) => r.bps), isNot(contains(2200)));
      expect(db.gstRatesFor(today.add(const Duration(days: 1))).map((r) => r.bps), contains(2200));
      final after = db.getInvoiceById(id)!;
      expect(after.grandTotal, before.grandTotal);
      expect(after.items.single.gstRate, const RateBps(1800));
    });
  });

  group('Cheques', () {
    test('a post-dated cheque counts only when it is deposited', () {
      final a = sell(700);
      final tomorrow = DateTime(today.year, today.month, today.day + 1);
      expect(
        db.recordPayment(
          partyId: asha,
          received: true,
          amount: rs(700),
          mode: PaymentMode.cheque,
          referenceNo: '000123',
          chequeBank: 'HDFC',
          chequeDate: tomorrow,
          accountId: bank,
          bills: {a: rs(700)},
        ),
        isNull,
      );
      expect(owes(asha), rs(700));
      final c = db.getCheques().single;
      expect(c.status, ChequeStatus.inHand);
      db.depositCheque(c.id);
      state(a, InvoiceStatus.paid, rs(700));
      expect(db.getCheques().single.status, ChequeStatus.deposited);
      db.clearCheque(c.id);
      expect(db.getCheques().single.status, ChequeStatus.cleared);
    });

    test('a returned cheque makes the paid bill unpaid again and can add a charge (spec §5)', () {
      final a = sell(700, daysAgo: 5);
      final pay = db.recordPayment(
        partyId: asha,
        received: true,
        amount: rs(700),
        mode: PaymentMode.cheque,
        referenceNo: '000123',
        accountId: bank,
        date: ago(3),
        bills: {a: rs(700)},
      )!;
      state(a, InvoiceStatus.paid, rs(700));
      final c = db.getCheques().single;
      db.returnCheque(c.id, reason: 'Funds insufficient', bankCharge: rs(118), partyCharge: rs(200));
      state(a, InvoiceStatus.sent, Money.zero);
      expect(owes(asha), rs(900));
      expect(db.getCheques().single.status, ChequeStatus.returned);
      expect(accountBalance(SystemAccountCodes.bankCharges), rs(118));
      expect(db.getOpenItems(asha).map((i) => i.unpaid), [rs(700), rs(200)]);

      expect(() => db.deleteLedgerEntry(pay), refused('came back'));
      // Entered by mistake: without the return entry the cheque is good again.
      final undo = db.getEntries(voucherType: VoucherType.chequeReturn).single;
      db.deleteLedgerEntry(undo.id);
      state(a, InvoiceStatus.paid, rs(700));
      expect(db.getCheques().single.status, ChequeStatus.deposited);
      db.restoreLedgerEntry(undo.id);
      state(a, InvoiceStatus.sent, Money.zero);
      expect(db.getCheques().single.status, ChequeStatus.returned);
    });

    test('a cheque from the entry form is in the list, and follows the entry', () {
      final e = db.addLedgerEntry(
        voucherType: VoucherType.youGot,
        partyId: asha,
        amount: rs(100),
        accountId: bank,
        paymentMode: PaymentMode.cheque,
        referenceNo: '7',
      );
      expect(db.getCheques().single.amount, rs(100));
      db.deleteLedgerEntry(e);
      expect(db.getCheques(), isEmpty);
      db.restoreLedgerEntry(e);
      expect(db.getCheques(), hasLength(1));
      db.updateLedgerEntry(
        id: e,
        amount: rs(100),
        entryDate: today,
        accountId: bank,
        paymentMode: PaymentMode.upi,
        referenceNo: '',
        category: '',
        narration: '',
      );
      expect(db.getCheques(), isEmpty);
    });

    test('a cheque we gave works the other way round', () {
      final p = db.saveBill(draft(300, type: VoucherType.purchaseBill, party: supplier, number: 'Q1'));
      db.recordPayment(
        partyId: supplier,
        received: false,
        amount: rs(300),
        mode: PaymentMode.cheque,
        accountId: bank,
        bills: {p: rs(300)},
      );
      state(p, InvoiceStatus.paid, rs(300));
      db.returnCheque(db.getCheques().single.id);
      state(p, InvoiceStatus.sent, Money.zero);
      expect(owes(supplier), rs(-300));
    });
  });

  group('Recurring bills', () {
    test('each missed month is made once, with its own date and due date', () {
      final start = DateTime(today.year, today.month - 2, 1);
      db.saveRecurringBill(
        title: 'Rent',
        bill: draft(5000),
        frequency: 'monthly',
        nextRunDate: start,
        dueDays: 5,
      );
      final r = db.makeDueRecurringBills();
      expect(r.failed, isEmpty);
      expect(r.made, hasLength(3));
      expect(db.makeDueRecurringBills().made, isEmpty);
      final dates = db.findBills().map((b) => b.invoiceDate).toList();
      expect(dates.last, start);
      expect(db.findBills().last.dueDate, DateTime(start.year, start.month, 6));
      expect(owes(asha), rs(15000));
    });

    test('a GST rate that has ended stops the bill instead of charging the wrong tax', () {
      db.saveRecurringBill(title: 'Old rate', bill: draft(100, gst: 1200), frequency: 'monthly', nextRunDate: today);
      final r = db.makeDueRecurringBills();
      expect(r.made, isEmpty);
      expect(r.failed.single.reason, contains('12%'));
    });
  });

  test('finding bills by number, party, item or amount', () {
    sell(4500);
    sell(120);
    expect(db.findBills(search: '4500').single.grandTotal, rs(4500));
    expect(db.findBills(search: 'asha'), hasLength(2));
    expect(db.findBills(search: 'rice'), hasLength(2));
    expect(db.findBills(search: '/0002').single.grandTotal, rs(120));
    expect(db.findBills(types: {VoucherType.purchaseBill}), isEmpty);
  });
}
