import '../models/books.dart';
import '../models/money.dart';

/// What an asset loses in each financial year.
class AssetYear {
  final DateTime from;
  final DateTime to;
  final Money opening;
  final Money charge;
  Money get closing => opening - charge;
  const AssetYear({required this.from, required this.to, required this.opening, required this.charge});
}

/// Depreciation and loan arithmetic, without a database.
abstract final class Schedules {
  static DateTime _day(DateTime d) => DateTime.utc(d.year, d.month, d.day);
  static int _days(DateTime from, DateTime to) => _day(to).difference(_day(from)).inDays + 1;

  /// Year by year until [until], the last year being a part when [until] is inside it.
  ///
  /// By days, a year's charge is its rate × the days it was used ÷ the days in that year. With the
  /// half-year rule the first year has the full rate, or half of it below 180 days, and a part of a
  /// year is that year's charge by the days that have passed.
  static List<AssetYear> depreciation(FixedAsset a, DateTime until, {int fyStartMonth = 4}) {
    final start = a.openingOn == null
        ? _day(a.usedFrom)
        : _day(a.openingOn!).add(const Duration(days: 1)).isAfter(_day(a.usedFrom))
            ? _day(a.openingOn!).add(const Duration(days: 1))
            : _day(a.usedFrom);
    final end = _day(until);
    final out = <AssetYear>[];
    var value = a.cost - a.openingWrittenOff;
    var from = start;
    while (!from.isAfter(end) && value > a.scrap) {
      final startYear = from.month >= fyStartMonth ? from.year : from.year - 1;
      final fyFrom = DateTime.utc(startYear, fyStartMonth), fyTo = DateTime.utc(startYear + 1, fyStartMonth, 0);
      final to = fyTo.isAfter(end) ? end : fyTo;
      final base = a.method == DepreciationMethod.slm ? a.cost - a.scrap : value;
      final full = BigInt.from(base.paise) * BigInt.from(a.rate.bps);
      var top = full, bottom = BigInt.from(10000);
      if (a.halfYearRule) {
        final used = _days(from, fyTo);
        if (from == _day(a.usedFrom) && used < 180) bottom *= BigInt.two;
        if (to != fyTo) {
          top *= BigInt.from(_days(from, to));
          bottom *= BigInt.from(used);
        }
      } else {
        top *= BigInt.from(_days(from, to));
        bottom *= BigInt.from(_days(fyFrom, fyTo));
      }
      var charge = Money.paise(((top * BigInt.two + bottom) ~/ (bottom * BigInt.two)).toInt());
      if (charge > value - a.scrap) charge = value - a.scrap;
      out.add(AssetYear(from: from, to: to, opening: value, charge: charge));
      value -= charge;
      from = fyTo.add(const Duration(days: 1));
    }
    return out;
  }

  /// One month's interest on [left].
  static Money monthlyInterest(Money left, RateBps rate) =>
      Money.paise(((BigInt.from(left.paise) * BigInt.from(rate.bps) * BigInt.two + BigInt.from(120000)) ~/
              BigInt.from(240000))
          .toInt());

  /// The equal instalment that pays [principal] back in [months], to the next whole rupee as banks do.
  static Money emi(Money principal, RateBps rate, int months, LoanMethod method) {
    Money roundUp(Money m) => Money.paise((m.paise + 99) ~/ 100 * 100);
    if (method == LoanMethod.interestOnly) return monthlyInterest(principal, rate);
    if (method == LoanMethod.flat || rate.bps == 0) {
      final interest = rate.bps == 0 ? Money.zero : _flatInterest(principal, rate, months);
      return roundUp(Money.paise(((principal + interest).paise + months - 1) ~/ months));
    }
    // The smallest whole-rupee amount with which nothing is left: found by halving, so no floating
    // point rounding gets into the books.
    var low = monthlyInterest(principal, rate).paise ~/ 100, high = principal.paise ~/ 100 + low + 2;
    bool pays(int rupees) {
      var left = principal;
      for (var i = 0; i < months; i++) {
        left = left + monthlyInterest(left, rate) - Money.rupees(rupees);
        if (!left.isPositive) return true;
      }
      return false;
    }

    while (low < high) {
      final mid = (low + high) ~/ 2;
      pays(mid) ? high = mid : low = mid + 1;
    }
    return Money.rupees(low);
  }

  static Money _flatInterest(Money principal, RateBps rate, int months) =>
      Money.paise((BigInt.from(principal.paise) * BigInt.from(rate.bps) * BigInt.from(months) ~/ BigInt.from(120000)).toInt());

  /// The instalments still to come, from what is left now.
  static List<Instalment> plan(Loan l) {
    final out = <Instalment>[];
    var left = l.outstanding;
    var flatPart = Money.zero;
    if (l.method == LoanMethod.flat) {
      // Of a loan from before this file only what was left is known, not what it was at the start.
      flatPart = l.paidBefore > 0
          ? l.emi - Money.paise(l.principal.paise ~/ l.months)
          : Money.paise(_flatInterest(l.principal, l.rate, l.months).paise ~/ l.months);
      if (flatPart.isNegative) flatPart = Money.zero;
    }
    // An early part payment ends the loan sooner; one that is too small ends it later.
    for (var i = l.paidCount; left.isPositive && i < l.months + 600; i++) {
      final isLast = i >= l.months - 1;
      final interest = l.method == LoanMethod.flat ? flatPart : monthlyInterest(left, l.rate);
      var principal = l.method == LoanMethod.interestOnly ? (isLast ? left : Money.zero) : l.emi - interest;
      if (principal > left || (isLast && l.method != LoanMethod.interestOnly && principal.isPositive && left - principal < l.emi)) {
        principal = left;
      }
      if (principal.isNegative) principal = Money.zero;
      left -= principal;
      out.add(Instalment(due: l.dueOn(i), interest: interest, principal: principal, left: left));
      if (principal.isZero && l.method == LoanMethod.reducing) break; // The EMI does not cover the interest.
    }
    return out;
  }
}
