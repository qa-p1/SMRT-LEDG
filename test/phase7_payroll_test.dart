import 'package:flutter_test/flutter_test.dart';
import 'package:smrt_ledger/core/constants/accounting_constants.dart';
import 'package:smrt_ledger/core/models/money.dart';
import 'package:smrt_ledger/core/models/payroll.dart';
import 'package:smrt_ledger/core/database/ledger_database.dart';
import 'package:smrt_ledger/core/services/payroll.dart';
import 'package:smrt_ledger/core/state/ledger_controller.dart';

import 'support/app_harness.dart';

Money rs(int n) => Money.rupees(n);

void main() {
  final december = DateTime(2026, 12);
  Staff person(PayPlan plan, {DateTime? joined, DateTime? left, int off = 7}) =>
      Staff(id: 's', name: 'Raju', joinedOn: joined ?? DateTime(2025), leftOn: left, weeklyOff: off, plan: plan);
  Payslip slip(PayPlan plan, {DateTime? month, Map<int, AttendanceMark> marks = const {}, int extra = 0, SlipExtras extras = const SlipExtras(), DateTime? joined, DateTime? left}) =>
      Payroll.workOut(person(plan, joined: joined, left: left), plan, month ?? december, marks: marks, extraMinutes: extra, extras: extras, rates: PayRates.law);
  String lines(List<SlipLine> l) => [for (final x in l) '${x.name} ${x.amount.paise ~/ 100}'].join(', ');

  group('working out the pay', () {
    final office = PayPlan(
      basic: rs(20000), parts: [PayPart('Dearness allowance', rs(2000), isWage: true), PayPart('House rent', rs(8000))],
      hasPf: true, hasEsi: true, professionalTax: rs(200), //
    );

    test('a full month: PF, pension, ESI and professional tax', () {
      final s = slip(office);
      expect(s.gross, rs(30000));
      expect(s.wages, rs(22000));
      expect(lines(s.kept), 'Provident fund 2640, ESI 165, Professional tax 200');
      expect(lines(s.employer), 'Pension scheme 1833, Provident fund 807, PF insurance and charges 220, ESI 715');
      expect(s.net, rs(26995));
    });

    test('what is left out of wages is at most half of everything', () {
      final s = slip(PayPlan(basic: rs(8000), parts: [PayPart('Allowances', rs(12000))], hasPf: true));
      expect(s.wages, rs(10000));
      expect(lines(s.kept), 'Provident fund 1200');
    });

    test('the PF ceiling: 15,000, then 25,000, and both in September 2026', () {
      final p = PayPlan(basic: rs(40000), hasPf: true);
      expect(slip(p, month: DateTime(2026, 8)).of('pf'), rs(1800));
      expect(slip(p, month: DateTime(2026, 9)).of('pf'), rs(2360));
      final october = slip(p, month: DateTime(2026, 10));
      expect(october.of('pf'), rs(3000));
      expect(lines(october.employer), 'Pension scheme 2083, Provident fund 917, PF insurance and charges 250');
      final all = slip(PayPlan(basic: rs(40000), hasPf: true, pfOnAll: true, hasPension: false), month: DateTime(2026, 10));
      expect(lines(all.employer), 'Provident fund 4800, PF insurance and charges 250');
    });

    test('ESI goes up to the next rupee, and the lowest paid pay none', () {
      expect(slip(PayPlan(basic: rs(21000), hasEsi: true)).of('esi'), rs(158));
      final low = slip(PayPlan(basic: rs(176), isDaily: true, hasEsi: true), marks: {for (var d = 1; d <= 20; d++) d: AttendanceMark.present});
      expect((low.gross, low.of('esi'), low.employerShare), (rs(3520), Money.zero, rs(115)));
    });

    test('days away, half days, paid leave and days off', () {
      final p = PayPlan(basic: rs(31000));
      const marks = {1: AttendanceMark.absent, 2: AttendanceMark.half, 3: AttendanceMark.leave, 6: AttendanceMark.off};
      expect(slip(p, marks: marks).gross, rs(29500));
      expect(slip(PayPlan(basic: rs(26000), daysInMonth: 26), marks: marks).gross, rs(24500));
      final daily = slip(PayPlan(basic: rs(600), isDaily: true), marks: {...marks, 4: AttendanceMark.present});
      expect((daily.gross, daily.paidHalves), (rs(1500), 5));
      expect(daily.notMarked, 31 - 5 - 3, reason: 'Sundays are days off by themselves');
    });

    test('joined or left in the middle, overtime, bonus and deductions', () {
      final p = PayPlan(basic: rs(31000), overtimePerHour: rs(150));
      expect(slip(p, joined: DateTime(2026, 12, 22)).gross, rs(10000));
      expect(slip(p, left: DateTime(2026, 12, 10)).gross, rs(10000));
      final s = slip(p, extra: 90, extras: SlipExtras(bonus: rs(1000), otherDeduction: rs(300), deductionNote: 'Broken phone', tds: rs(500)));
      expect(lines(s.earned), 'Basic pay 31000, Overtime 225, Bonus 1000');
      expect(lines(s.kept), 'Income tax (TDS) 500, Broken phone 300');
      expect(s.net, rs(31425));
    });
  });

  group('in the books', () {
    late LedgerController ctrl;
    late String cash, raju;
    final now = DateTime.now(), month = DateTime(now.year, now.month - 1);

    setUp(() async {
      useTempDocuments();
      ctrl = await openTestApp(openingCash: rs(100000));
      cash = ctrl.accounts.firstWhere((a) => a.isDefault).id;
      raju = await ctrl.saveStaff(Staff(name: 'Raju', joinedOn: DateTime(2025), plan: PayPlan(basic: rs(20000), hasPf: true, professionalTax: rs(200))));
    });

    Money account(String code) => ctrl.chartOfAccounts.firstWhere((a) => a.code == code).currentBalance;
    Money owed() => ctrl.staff.single.owed;

    test('an advance, the payslip, the rest of the pay, and the dues', () async {
      await ctrl.payStaff(raju, date: month, amount: rs(5000), moneyAccountId: cash, note: 'advance');
      expect(owed(), rs(-5000));
      await ctrl.makePayslips({raju: SlipExtras(otherDeduction: rs(100), tds: rs(50))}, month);
      final s = ctrl.payslips(month: month).single;
      expect(owed(), s.net - rs(5000));
      expect(account(SystemAccountCodes.salariesAndWages), rs(19900));
      expect(account(SystemAccountCodes.tdsPayable), rs(50));
      expect(ctrl.staffDues, s.of('pf') + s.of('pt') + s.employerShare);

      await ctrl.payStaff(raju, date: now, amount: owed(), moneyAccountId: cash);
      expect(owed(), Money.zero);
      expect(ctrl.staffRows(raju).map((r) => r.owed), [rs(-5000), s.net - rs(5000), Money.zero]);
      await expectLater(ctrl.payStaffDues(date: now, amount: ctrl.staffDues + rs(1), moneyAccountId: cash), throwsA(isA<FinancialIntegrityException>()));
      await ctrl.payStaffDues(date: now, amount: ctrl.staffDues, moneyAccountId: cash);
      expect(ctrl.staffDues, Money.zero);
      expect(ctrl.databaseForTest!.getTrialBalance().isBalanced, isTrue);
    });

    test('one payslip a month; taken back, made again, and the old one cannot return', () async {
      await ctrl.makePayslips({raju: const SlipExtras()}, month);
      final first = ctrl.payslips().single;
      await expectLater(ctrl.makePayslips({raju: const SlipExtras()}, month), throwsA(isA<FinancialIntegrityException>()));
      await expectLater(ctrl.markAttendance({raju: AttendanceMark.absent}, month), throwsA(isA<FinancialIntegrityException>()));
      await ctrl.takeBackPayslip(first.id);
      expect(owed(), Money.zero);
      expect(ctrl.payslips(), isEmpty);
      await ctrl.markAttendance({raju: AttendanceMark.absent}, month);
      await ctrl.makePayslips({raju: const SlipExtras()}, month);
      expect(ctrl.payslips().single.gross < first.gross, isTrue);
      await expectLater(ctrl.restoreLedgerEntry(first.voucherId), throwsA(isA<FinancialIntegrityException>()));
      await ctrl.purgeFromRecycleBin(first.voucherId);
      expect(ctrl.recycleBin, isEmpty);
    });

    test('a raise counts from its month, and older payslips stay as they were', () async {
      final s = ctrl.staff.single;
      await ctrl.saveStaff(
        Staff(id: raju, name: s.name, joinedOn: s.joinedOn, plan: PayPlan(basic: rs(25000))),
        payFrom: DateTime(now.year, now.month),
      );
      expect(ctrl.draftPayslip(raju, month)!.gross, rs(20000));
      expect(ctrl.draftPayslip(raju, DateTime(now.year, now.month))!.gross, rs(25000));
      expect(ctrl.staff.single.plan.basic, rs(25000));
    });

    test('someone who is owed money cannot be archived, and staff do not see pay', () async {
      await ctrl.makePayslips({raju: const SlipExtras()}, month);
      await expectLater(ctrl.archiveStaff(raju), throwsA(isA<FinancialIntegrityException>()));
      await ctrl.payStaff(raju, date: now, amount: owed(), moneyAccountId: cash);
      await ctrl.archiveStaff(raju);
      expect((ctrl.staff.length, ctrl.archivedStaff.length), (0, 1));
      await actAs(ctrl, ProfileRole.staff);
      expect([...ctrl.archivedStaff, ...ctrl.payslips(), ...ctrl.staffRows(raju)], isEmpty);
      await expectLater(ctrl.payStaff(raju, date: now, amount: rs(1), moneyAccountId: cash), throwsA(isA<PermissionDeniedException>()));
    });

    test('new rates of the law can be typed in', () async {
      await ctrl.savePayRates(PayRates(from: DateTime(2027), pf: const RateBps(1000), pfCeiling: rs(30000)));
      final p = Payroll.ratesOn(ctrl.payRates, DateTime(2027, 5));
      expect((p.pf.bps, p.pfCeiling), (1000, rs(30000)));
      expect(Payroll.ratesOn(ctrl.payRates, december).pfCeiling, rs(25000));
    });
  });
}
