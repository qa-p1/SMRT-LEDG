import '../models/money.dart';
import '../models/payroll.dart';

/// Works out one month's pay (no database). Every earning is in whole rupees, as people are paid.
abstract final class Payroll {
  /// `amount × times / by`, half a paisa up.
  static Money _part(Money amount, int times, int by) => Money.paise((amount.paise * times * 2 + by) ~/ (by * 2));

  /// PF is rounded to the nearest rupee.
  static Money _rate(Money base, RateBps rate) => _part(base, rate.bps, 10000).roundToRupee();

  /// ESI goes up to the next rupee.
  static Money _rateUp(Money base, RateBps rate) => Money.rupees((base.paise * rate.bps + 999999) ~/ 1000000);

  /// The rates that hold on [day].
  static PayRates ratesOn(List<PayRates> all, DateTime day) =>
      all.lastWhere((r) => !r.from.isAfter(day), orElse: () => all.first);

  /// Wages up to the ceiling. If it changed within the month, each part of the month has its own.
  static Money _upToCeiling(Money wages, List<PayRates> rates, DateTime month) {
    final days = DateTime(month.year, month.month + 1, 0).day;
    var paise = 0;
    for (var d = 1; d <= days; d++) {
      final ceiling = ratesOn(rates, DateTime(month.year, month.month, d)).pfCeiling;
      paise += wages < ceiling ? wages.paise : ceiling.paise;
    }
    return Money.paise((paise * 2 + days) ~/ (days * 2));
  }

  /// [marks] by day of the month, [extraMinutes] in all. Someone paid by the month is taken as
  /// present on a day without a mark; someone paid by the day is not.
  static Payslip workOut(
    Staff s,
    PayPlan plan,
    DateTime month, {
    required Map<int, AttendanceMark> marks,
    int extraMinutes = 0,
    SlipExtras extras = const SlipExtras(),
    required List<PayRates> rates,
    DateTime? today,
  }) {
    final days = DateTime(month.year, month.month + 1, 0).day;
    var paid = 0, absent = 0, blank = 0;
    for (var d = 1; d <= days; d++) {
      final day = DateTime(month.year, month.month, d);
      final works = !day.isBefore(DateTime(s.joinedOn.year, s.joinedOn.month, s.joinedOn.day)) && !(s.leftOn?.isBefore(day) ?? false);
      if (!works) {
        // With a fixed number of paid days, the days off are not among them.
        if (plan.daysInMonth == 0 || day.weekday != s.weeklyOff) absent += 2;
        continue;
      }
      final mark = marks[d] ?? (day.weekday == s.weeklyOff ? AttendanceMark.off : null);
      if (mark == null && !(today != null && day.isAfter(today))) blank++;
      paid += switch (mark) {
        AttendanceMark.present || AttendanceMark.leave => 2,
        AttendanceMark.half => 1,
        AttendanceMark.absent => 0,
        AttendanceMark.off => plan.isDaily ? 0 : 2,
        null => plan.isDaily ? 0 : 2,
      };
      absent += switch (mark) { AttendanceMark.absent => 2, AttendanceMark.half => 1, _ => 0 };
    }

    // A month's pay loses a part for each day away; a full month is always the full pay.
    final divisor = plan.daysInMonth == 0 ? days : plan.daysInMonth;
    Money earnedOf(Money full) => plan.isDaily
        ? _part(full, paid, 2).roundToRupee()
        : _part(full, (divisor * 2 - absent).clamp(0, divisor * 2), divisor * 2).roundToRupee();

    final overtime = _part(plan.overtimePerHour, extraMinutes, 60).roundToRupee();
    final earned = [
      SlipLine('Basic pay', earnedOf(plan.basic)),
      for (final p in plan.parts) SlipLine(p.name, earnedOf(p.amount)),
      if (!overtime.isZero) SlipLine('Overtime', overtime),
      if (!extras.bonus.isZero) SlipLine('Bonus', extras.bonus),
    ];
    final total = earned.fold(Money.zero, (t, l) => t + l.amount);
    var wages = earnedOf(plan.basic);
    for (final p in plan.parts) {
      if (p.isWage) wages += earnedOf(p.amount);
    }
    // The Code on Social Security: what is left out of wages may be at most half of everything.
    final half = _part(total, 1, 2);
    if (wages < half) wages = half;

    final last = DateTime(month.year, month.month, days);
    final r = ratesOn(rates, last);
    final kept = <SlipLine>[], employer = <SlipLine>[];
    if (plan.hasPf && wages.isPositive) {
      final capped = _upToCeiling(wages, rates, month);
      final share = _rate(plan.pfOnAll ? wages : capped, r.pf);
      final pension = plan.hasPension ? _rate(capped, r.pension) : Money.zero;
      kept.add(SlipLine('Provident fund', share, dues: 'pf'));
      if (!pension.isZero) employer.add(SlipLine('Pension scheme', pension, dues: 'pf'));
      employer
        ..add(SlipLine('Provident fund', share - pension, dues: 'pf'))
        ..add(SlipLine('PF insurance and charges', _rate(capped, r.pfCharges), dues: 'pf'));
    }
    if (plan.hasEsi && wages.isPositive) {
      final isLow = paid > 0 && wages.paise * 2 <= r.esiFreeDaily.paise * paid;
      if (!isLow) kept.add(SlipLine('ESI', _rateUp(wages, r.esiStaff), dues: 'esi'));
      employer.add(SlipLine('ESI', _rateUp(wages, r.esiEmployer), dues: 'esi'));
    }
    if (!plan.professionalTax.isZero && total.isPositive) kept.add(SlipLine('Professional tax', plan.professionalTax, dues: 'pt'));
    if (!extras.tds.isZero) kept.add(SlipLine('Income tax (TDS)', extras.tds, dues: 'tds'));
    if (!extras.otherDeduction.isZero) {
      kept.add(SlipLine(extras.deductionNote.trim().isEmpty ? 'Other deduction' : extras.deductionNote.trim(), extras.otherDeduction));
    }
    return Payslip(
      staffId: s.id, staffName: s.name, month: monthKey(month), paidHalves: paid, absentHalves: absent, notMarked: blank,
      overtimeMinutes: extraMinutes, earned: earned, kept: kept, employer: employer, wages: wages, //
    );
  }
}
