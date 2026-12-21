/// GST rates and the dates they apply to. A bill uses the rates of its own date, and what a saved
/// bill was charged is stored on the bill, so a new rate never changes an older bill.
///
/// When rates change: end the old period here and add a new line. Rates a user adds in the app
/// (`gst_custom_rates` table) work the same way and need no update of the app.
///
/// Sources, checked 21 Dec 2026:
/// - CBIC Notification 1/2017-Central Tax (Rate): the first set of rates.
/// - CBIC Notification 9/2025-Central Tax (Rate): 5%, 18% and 40% from 22 Sep 2025; 12% ends, and 28%
///   stays for tobacco only.
/// - CBIC Notification 19/2025-Central Tax (Rate): tobacco moves to 40% on 1 Feb 2026, so 28% ends.
/// - 57th GST Council (8 Oct 2026): some items move between the existing rates on 1 Nov 2026. No new rate.
library;

class GstRatePeriod {
  final int bps;
  final DateTime from;

  /// The last day it applies, or null while it still does.
  final DateTime? until;

  /// Only for a few goods, such as gold (3%) or diamonds (0.25%, 1.5%). Shown after the usual ones.
  final bool special;

  const GstRatePeriod(this.bps, this.from, {this.until, this.special = false});

  bool appliesOn(DateTime day) {
    final d = DateTime.utc(day.year, day.month, day.day);
    return !d.isBefore(from) && (until == null || !d.isAfter(until!));
  }
}

final DateTime _start = DateTime.utc(2017, 7, 1);
final DateTime _reform = DateTime.utc(2025, 9, 22);
final DateTime _beforeReform = DateTime.utc(2025, 9, 21);

final List<GstRatePeriod> kGstRateHistory = [
  GstRatePeriod(0, _start),
  GstRatePeriod(500, _start),
  GstRatePeriod(1200, _start, until: _beforeReform),
  GstRatePeriod(1800, _start),
  GstRatePeriod(2800, _start, until: DateTime.utc(2026, 1, 31)),
  GstRatePeriod(4000, _reform),
  GstRatePeriod(25, _start, special: true),
  GstRatePeriod(150, DateTime.utc(2022, 7, 18), special: true),
  GstRatePeriod(300, _start, special: true),
];

/// The rates to offer for a bill dated [day], usual ones first, then special ones.
List<GstRatePeriod> gstRatesOn(DateTime day, [List<GstRatePeriod> custom = const []]) {
  final seen = <int>{};
  final all = [...kGstRateHistory, ...custom].where((r) => r.appliesOn(day) && seen.add(r.bps)).toList();
  all.sort((a, b) => a.special == b.special ? a.bps.compareTo(b.bps) : (a.special ? 1 : -1));
  return all;
}

/// An interstate bill to someone without a GSTIN is listed one by one in GSTR-1 (table 5) when it is
/// above this amount. Notification 12/2024-Central Tax: ₹2.5 lakh until July 2024, ₹1 lakh since.
int b2cLargeLimitPaise(DateTime day) =>
    day.isBefore(DateTime(2024, 8)) ? 25000000 : 10000000;

/// Tax on turnover under the composition scheme (rule 7 of the CGST Rules), CGST and SGST together.
const Map<int, String> kCompositionRatesBps = {
  100: 'Traders and manufacturers, 1%',
  500: 'Restaurants, 5%',
  600: 'Other services, 6%',
};
