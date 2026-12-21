import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:smrt_ledger/core/constants/accounting_constants.dart';
import 'package:smrt_ledger/core/database/ledger_database.dart';
import 'package:smrt_ledger/core/database/open_items.dart';
import 'package:smrt_ledger/core/database/phase2_khata_ops.dart';
import 'package:smrt_ledger/core/models/money.dart';
import 'package:smrt_ledger/core/models/vault_entities.dart';
import 'package:smrt_ledger/core/services/reminder_service.dart';
import 'package:smrt_ledger/core/services/vcf_contact_parser.dart';
import 'package:smrt_ledger/core/storage/sqlite_engine.dart';

void main() {
  late LedgerDatabase db;
  late String cash, bank;
  late DateTime today;

  setUp(() async {
    final session = await SmrtSqliteEngine.openEmpty();
    addTearDown(session.disposeAndWipe);
    db = LedgerDatabase(session.db)..initializeNewVault(businessName: 'Rao', stateCode: '27');
    final accounts = db.getPaymentAccounts();
    cash = accounts.firstWhere((a) => a.accountType == AccountType.cash).id;
    bank = accounts.firstWhere((a) => a.accountType == AccountType.bank).id;
    final now = DateTime.now();
    today = DateTime(now.year, now.month, now.day);
  });

  DateTime ago(int days) => DateTime(today.year, today.month, today.day - days);
  Money rs(int rupees) => Money.rupees(rupees);
  Money balance(String party) => db.getPartySummary(party)!.netBalance;
  void expectBooksBalanced() {
    final tb = db.getTrialBalance();
    expect(tb.isBalanced, isTrue);
    expect(db.getBalanceSheet().isBalanced, isTrue);
  }

  String gave(String party, int rupees, {int daysAgo = 0, int? dueAgo}) => db.addLedgerEntry(
        voucherType: VoucherType.youGave,
        partyId: party,
        amount: rs(rupees),
        entryDate: ago(daysAgo),
        dueDate: dueAgo == null ? null : ago(dueAgo),
      );

  group('Parties', () {
    test('a phone number already in use is found, however it is written', () {
      final asha = db.saveParty(name: 'Asha', phone: '98200 12345', secondaryPhones: '022-24440000');
      expect(db.findPartiesByPhone('+91 9820012345').single.id, asha);
      expect(db.findPartiesByPhone('09820012345').single.id, asha);
      expect(db.findPartiesByPhone('2224440000').single.id, asha);
      expect(db.findPartiesByPhone('9820012345', exceptPartyId: asha), isEmpty);
      expect(db.findPartiesByPhone('12345'), isEmpty, reason: 'too short to be a match');
    });

    test('two parties may share a phone, and a number can change without losing history', () {
      final a = db.saveParty(name: 'Asha', phone: '9820012345');
      final b = db.saveParty(name: 'Bina', phone: '9820012345');
      gave(a, 500);
      gave(b, 300);
      db.saveParty(id: a, name: 'Asha', phone: '9000000001');
      expect(balance(a), rs(500));
      expect(balance(b), rs(300));
      expect(db.getPartySummary(a)!.party.phone, '9000000001');
    });

    test('merging keeps every entry, follow-up, recurring rule and phone, and the books balance', () {
      final keep = db.saveParty(name: 'Asha Stores', phone: '9820012345', openingBalance: rs(100));
      final dup = db.saveParty(name: 'Asha Store', phone: '9820099999', openingBalance: rs(50));
      gave(keep, 500);
      gave(dup, 300);
      db.addPartyFollowup(partyId: dup, logType: 'call', note: 'Will pay Monday');
      db.saveRecurringKhataRule(
        title: 'Milk',
        partyId: dup,
        voucherType: VoucherType.youGave,
        amount: rs(60),
        nextRunDate: ago(-5),
      );
      db.mergeParties(sourcePartyId: dup, targetPartyId: keep);
      expect(balance(keep), rs(950));
      expect(db.getEntries(partyId: keep).length, 2);
      expect(db.getPartyFollowups(keep).single.note, 'Will pay Monday');
      expect(db.getRecurringKhataRules().single.partyId, keep);
      expect(db.getPartySummary(keep)!.party.secondaryPhones, '9820099999');
      expect(db.getPartySummaries().map((s) => s.party.name), ['Asha Stores']);
      expectBooksBalanced();
    });

    test('a credit limit set to block refuses the entry, set to warn allows it', () {
      final p = db.saveParty(name: 'Asha', creditLimit: rs(1000), creditLimitAction: 'block');
      gave(p, 900);
      expect(() => gave(p, 200), throwsA(isA<FinancialIntegrityException>()));
      expect(balance(p), rs(900));
      db.saveParty(id: p, name: 'Asha', creditLimitAction: 'warn');
      gave(p, 200);
      expect(db.getPartySummary(p)!.isOverCreditLimit, isTrue);
    });

    test('contacts are imported once, with all their numbers', () {
      final contacts = VcfContactParser.parse('''
BEGIN:VCARD
VERSION:3.0
FN:Asha Rao
TEL;TYPE=CELL:+91 98200 12345
TEL;TYPE=WORK:022 2444 0000
EMAIL:asha@example.com
END:VCARD
BEGIN:VCARD
VERSION:2.1
N;CHARSET=UTF-8;ENCODING=QUOTED-PRINTABLE:;=E0=A4=86=E0=A4=B6=E0=A4=BE;;;
TEL;CELL:9000000001
END:VCARD
BEGIN:VCARD
VERSION:4.0
FN:Bina
item1.TEL;VALUE=uri:tel:+91-90000-00002
END:VCARD
''');
      expect(contacts.map((c) => c.name), ['Asha Rao', 'आशा', 'Bina']);
      expect(contacts.last.primaryPhone, '+919000000002');

      final first = db.importPartiesFromContacts(contacts);
      expect(first.imported, 3);
      final again = db.importPartiesFromContacts(contacts);
      expect((again.imported, again.skipped), (0, 3));
      expect(db.getPartySummaries().length, 3);
      final asha = db.findPartiesByPhone('9820012345').single;
      expect(asha.secondaryPhones, '02224440000');
    });
  });

  group('Entries', () {
    test('a split payment moves each part to its own account', () {
      final p = db.saveParty(name: 'Asha');
      gave(p, 1000);
      Money at(String id) => db.getPaymentAccounts().firstWhere((a) => a.id == id).currentBalance;
      final cashBefore = at(cash), bankBefore = at(bank);
      db.addSplitPaymentEntry(
        voucherType: VoucherType.youGot,
        partyId: p,
        parts: [
          SplitPaymentPart(mode: PaymentMode.cash, accountId: cash, amount: rs(400)),
          SplitPaymentPart(mode: PaymentMode.upi, accountId: bank, amount: rs(600)),
        ],
      );
      expect(balance(p), Money.zero);
      expect(at(cash) - cashBefore, rs(400));
      expect(at(bank) - bankBefore, rs(600));
      expectBooksBalanced();
    });

    test('goods given on credit are a sale and goods taken are a purchase; cash is untouched', () {
      final customer = db.saveParty(name: 'Asha');
      final supplier = db.saveParty(name: 'Mill', partyType: PartyType.supplier);
      final cashBefore = db.getPaymentAccounts().firstWhere((a) => a.id == cash).currentBalance;
      db.addLedgerEntry(
        voucherType: VoucherType.youGave,
        partyId: customer,
        amount: rs(500),
        paymentMode: PaymentMode.credit,
      );
      db.addLedgerEntry(
        voucherType: VoucherType.youGot,
        partyId: supplier,
        amount: rs(300),
        paymentMode: PaymentMode.credit,
      );
      final pl = db.getProfitAndLoss();
      expect((pl.totalSales, pl.totalPurchases), (rs(500), rs(300)));
      expect(balance(customer), rs(500));
      expect(balance(supplier), -rs(300));
      expect(db.getPaymentAccounts().firstWhere((a) => a.id == cash).currentBalance, cashBefore);
      expectBooksBalanced();
    });

    test('tax on goods given on credit goes to the GST accounts, not into sales', () {
      db.setGstEnabled(true);
      final customer = db.saveParty(name: 'Asha');
      db.addLedgerEntry(
        voucherType: VoucherType.youGave,
        partyId: customer,
        amount: rs(100),
        paymentMode: PaymentMode.credit,
        gstApplied: true,
        gstRate: const RateBps(1800),
      );
      expect(balance(customer), rs(118));
      expect(db.getProfitAndLoss().totalSales, rs(100));
      expectBooksBalanced();
    });

    test('GST on a cash expense and a cash sale goes to the GST accounts', () {
      db.setGstEnabled(true);
      for (final type in [VoucherType.cashIn, VoucherType.cashOut]) {
        db.addLedgerEntry(
          voucherType: type,
          accountId: cash,
          amount: rs(118),
          category: 'Miscellaneous',
          gstApplied: true,
          gstRate: const RateBps(1800),
          isTaxInclusive: true,
        );
      }
      final pl = db.getProfitAndLoss();
      expect((pl.otherIncome, pl.operatingExpenses), (rs(100), rs(100)));
      expectBooksBalanced();
    });

    test('an entry paid in parts can go back to a single payment', () {
      final p = db.saveParty(name: 'Asha');
      Money at(String id) => db.getPaymentAccounts().firstWhere((a) => a.id == id).currentBalance;
      final (cashBefore, bankBefore) = (at(cash), at(bank));
      final id = db.addSplitPaymentEntry(
        voucherType: VoucherType.youGot,
        partyId: p,
        parts: [
          SplitPaymentPart(mode: PaymentMode.cash, accountId: cash, amount: rs(400)),
          SplitPaymentPart(mode: PaymentMode.upi, accountId: bank, amount: rs(600)),
        ],
      );
      db.updateLedgerEntry(
        id: id,
        amount: rs(1000),
        entryDate: today,
        accountId: bank,
        paymentMode: PaymentMode.upi,
        referenceNo: '',
        category: 'General',
        narration: '',
        splitParts: const [],
      );
      expect((at(cash) - cashBefore, at(bank) - bankBefore), (Money.zero, rs(1000)));
      expect(db.getSplitPaymentParts(id), isEmpty);
      expectBooksBalanced();
    });

    test('changing the photo of a party does not store it again in every version', () {
      final photo = base64Encode(List.filled(30000, 7));
      final p = db.saveParty(name: 'Asha', photoBase64: photo);
      for (var i = 0; i < 5; i++) {
        db.saveParty(id: p, name: 'Asha $i');
      }
      final stored = db.db.select(
        'SELECT (SELECT SUM(LENGTH(snapshot_json)) FROM entity_versions) + '
        "(SELECT SUM(LENGTH(COALESCE(old_values_json, '') || COALESCE(new_values_json, ''))) FROM audit_logs) AS n;",
      ).first['n'] as int;
      expect(stored, lessThan(30000));
      expect(db.getPartySummary(p)!.party.photoBase64, photo);
    });

    test('quantity and rate are kept with the entry', () {
      final p = db.saveParty(name: 'Milk home');
      db.addLedgerEntry(
        voucherType: VoucherType.youGave,
        partyId: p,
        amount: Money.parse('90.00'),
        quantity: const QtyMilli(1500),
        unit: 'LTR',
        unitRate: rs(60),
      );
      final e = db.getEntries(partyId: p).single;
      expect((e.quantity?.milli, e.unit, e.unitRate), (1500, 'LTR', rs(60)));
    });

    test('a template can be saved, changed and deleted, and is in the audit log', () {
      final id = db.saveEntryTemplate(name: 'Tea', voucherType: VoucherType.cashOut, amount: rs(20));
      db.saveEntryTemplate(id: id, name: 'Tea', voucherType: VoucherType.cashOut, amount: rs(25));
      expect(db.getEntryTemplates().single.amount, rs(25));
      db.deleteEntryTemplate(id);
      expect(db.getEntryTemplates(), isEmpty);
      final log = db.getAuditLogs().map((l) => l.eventType);
      expect(log, containsAll(['TEMPLATE_SAVED', 'TEMPLATE_DELETED']));
    });

    test('a bill photo is stored in the file and can be removed', () {
      final p = db.saveParty(name: 'Asha');
      final entry = gave(p, 100);
      final id = db.addEntryAttachment(
        voucherId: entry,
        fileName: 'bill.jpg',
        mimeType: 'image/jpeg',
        attachmentType: 'photo',
        dataBase64: base64Encode([1, 2, 3]),
        sizeBytes: 3,
      );
      expect(base64Decode(db.getAttachmentsForVoucher(entry).single.dataBase64), [1, 2, 3]);
      expect(db.getEntries(partyId: p).single.attachmentCount, 1);
      db.deleteEntryAttachment(id);
      expect(db.getAttachmentsForVoucher(entry), isEmpty);
      expect(db.getEntries(partyId: p).single.attachmentCount, 0);
    });
  });

  group('Interest and write-off', () {
    test('simple interest is exact, after the grace days', () {
      final p = db.saveParty(name: 'Asha');
      gave(p, 10000, daysAgo: 100, dueAgo: 83);
      final i = db.calculatePartyInterest(p, annualRate: const RateBps(1800), graceDays: 10);
      expect(i.lines.single.days, 73);
      expect(i.total, rs(360)); // 10,000 × 18% × 73/365
    });

    test('monthly compounding charges interest on interest', () {
      final p = db.saveParty(name: 'Asha');
      gave(p, 10000, daysAgo: 80, dueAgo: 60);
      final i = db.calculatePartyInterest(p, annualRate: const RateBps(1200), compoundMonthly: true);
      expect(i.total, rs(201)); // 1% for two months: 100 + 101
    });

    test('each unpaid bill is charged from its own due date; paid ones are not charged', () {
      final p = db.saveParty(name: 'Asha');
      gave(p, 5000, daysAgo: 200, dueAgo: 180);
      gave(p, 3650, daysAgo: 120, dueAgo: 100);
      gave(p, 3650, daysAgo: 60, dueAgo: 50);
      gave(p, 9999, daysAgo: 1, dueAgo: -20);
      db.addLedgerEntry(
        voucherType: VoucherType.youGot,
        partyId: p,
        amount: rs(5000),
        entryDate: ago(10),
      );
      final i = db.calculatePartyInterest(p, annualRate: const RateBps(1000));
      expect(i.lines.map((l) => (l.days, l.interest)), [(100, rs(100)), (50, rs(50))]);
      expect(i.total, rs(150));
    });

    test('interest that was charged is not charged again', () {
      final p = db.saveParty(name: 'Asha');
      gave(p, 3650, daysAgo: 120, dueAgo: 100);
      final first = db.calculatePartyInterest(p, annualRate: const RateBps(1000), asOf: ago(40));
      expect(first.total, rs(60));
      db.postPartyInterest(first);
      expect(balance(p), rs(3710));
      final second = db.calculatePartyInterest(p, annualRate: const RateBps(1000));
      expect(second.lines.single.days, 40, reason: 'only the days since, and not on the interest');
      expect(second.total, rs(40));
      db.postPartyInterest(second);
      expect(
        db.calculatePartyInterest(p, annualRate: const RateBps(1000)).total,
        Money.zero,
      );
      expectBooksBalanced();
    });

    test('a write-off clears the balance into bad debts and cannot exceed it', () {
      final p = db.saveParty(name: 'Asha');
      gave(p, 800);
      expect(
        () => db.postBadDebtWriteOff(partyId: p, amount: rs(900)),
        throwsA(isA<FinancialIntegrityException>()),
      );
      db.postBadDebtWriteOff(partyId: p, amount: rs(800), reason: 'Shop closed');
      expect(balance(p), Money.zero);
      expectBooksBalanced();
    });
  });

  group('Collecting', () {
    test('promises for today come first, then the longest overdue, then the largest', () {
      final small = db.saveParty(name: 'Small', areaRoute: 'East');
      final large = db.saveParty(name: 'Large', areaRoute: 'East');
      final late = db.saveParty(name: 'Late', areaRoute: 'West');
      final promised = db.saveParty(name: 'Promised', areaRoute: 'West');
      final quiet = db.saveParty(name: 'Quiet', doNotRemind: true);
      gave(small, 100, daysAgo: 20, dueAgo: 5);
      gave(large, 900, daysAgo: 20, dueAgo: 5);
      gave(late, 100, daysAgo: 60, dueAgo: 40);
      gave(promised, 50, daysAgo: 3, dueAgo: -10);
      gave(quiet, 5000, daysAgo: 90, dueAgo: 80);
      db.addPartyFollowup(
        partyId: promised,
        logType: 'promise',
        note: 'Today for sure',
        promiseAmount: rs(50),
        followUpDate: today,
      );
      // A later note without a date does not cancel the promise.
      db.addPartyFollowup(partyId: promised, logType: 'call', note: 'Reminded');

      final list = db.getCollectTodayList();
      expect(list.map((i) => i.summary.party.name), ['Promised', 'Late', 'Large', 'Small']);
      expect(list.first.scheduled!.promiseAmount, rs(50));
      expect(list.first.isScheduledNow, isTrue);
      expect(db.getCollectTodayList(routeFilter: 'east').length, 2);
    });

    test('a promise stops counting once money has come in after it', () {
      final p = db.saveParty(name: 'Asha');
      gave(p, 500, daysAgo: 30, dueAgo: 20);
      db.addPartyFollowup(
        partyId: p,
        logType: 'promise',
        note: '',
        promiseAmount: rs(200),
        followUpDate: today,
      );
      expect(db.getCollectTodayList().single.isScheduledNow, isTrue);
      db.addLedgerEntry(voucherType: VoucherType.youGot, partyId: p, amount: rs(200));
      expect(db.getCollectTodayList().single.isScheduledNow, isFalse);
    });

    test('the order of notes and payments made at the same moment is kept', () {
      final p = db.saveParty(name: 'Asha');
      gave(p, 500, daysAgo: 5, dueAgo: 1);
      final frozen = DateTime.now();
      db.clock = () => frozen;
      for (final day in [3, 0]) {
        db.addPartyFollowup(
          partyId: p,
          logType: 'promise',
          note: 'Pays in $day days',
          promiseAmount: rs(200),
          followUpDate: ago(-day),
        );
      }
      expect(db.getPartyFollowups(p).first.note, 'Pays in 0 days');
      expect(db.getCollectTodayList().single.isScheduledNow, isTrue);
      db.addLedgerEntry(voucherType: VoucherType.youGot, partyId: p, amount: rs(200));
      expect(db.getCollectTodayList().single.isScheduledNow, isFalse);
    });

    test('what is due on the coming days is counted per day', () {
      final a = db.saveParty(name: 'Asha');
      final b = db.saveParty(name: 'Bina');
      gave(a, 100, dueAgo: 0);
      gave(a, 100, dueAgo: 0);
      gave(b, 100, dueAgo: 0);
      gave(b, 100, dueAgo: -3);
      final due = db.getDueCounts(days: 7);
      expect(due[today], 2, reason: 'parties, not entries');
      expect(due[ago(-3)], 1);
      expect(due.length, 2);
    });
  });

  group('Running balance', () {
    test('it ends at the balance even when the old balance is dated after some entries', () {
      final p = db.saveParty(name: 'Asha', openingBalance: rs(1000), openingBalanceDate: ago(2));
      gave(p, 300, daysAgo: 10);
      gave(p, 200, daysAgo: 1);
      final rows = db.getPartyLedgerRows(p);
      expect(rows.first.runningBalance, balance(p));
      expect(rows.map((r) => r.runningBalance), [rs(1500), rs(1300)]);
    });
  });

  group('Reminder links', () {
    test('Indian numbers work however they were typed', () {
      for (final n in ['98200 12345', '+91 98200-12345', '098200 12345', '0091 9820012345']) {
        expect(ReminderService.normalizePhoneForWhatsApp(n), '919820012345', reason: n);
      }
    });

    test('SMS and email texts keep their spaces', () {
      final sms = ReminderService.buildSmsUri(phone: '98200 12345', message: 'Please pay ₹500');
      expect('$sms', startsWith('sms:9820012345?body=Please%20pay%20'));
      final mail = ReminderService.buildMailtoUri(
        email: 'asha@example.com',
        subject: 'Payment due',
        message: 'Line 1\nA & B',
      );
      expect('$mail', 'mailto:asha@example.com?subject=Payment%20due&body=Line%201%0AA%20%26%20B');
    });
  });

}
