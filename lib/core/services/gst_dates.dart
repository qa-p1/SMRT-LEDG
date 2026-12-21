/// A return or a tax payment and its last day.
class GstDate {
  final String name;
  final String about;
  final DateTime lastDay;
  const GstDate(this.name, this.about, this.lastDay);

  int daysLeft(DateTime today) => DateTime.utc(lastDay.year, lastDay.month, lastDay.day)
      .difference(DateTime.utc(today.year, today.month, today.day))
      .inDays;
}

/// The usual last days for GST returns, as checked in December 2026. The government often moves single
/// dates, so the app shows them as a reminder.
abstract final class GstDates {
  /// States whose quarterly GSTR-3B is due on the 22nd. All others have until the 24th.
  static const _by22nd = {
    '22', '23', '24', '25', '26', '27', '29', '30', '31', '32', '33', '34', '35', '36', '37', //
  };

  static const _months = [
    'January', 'February', 'March', 'April', 'May', 'June',
    'July', 'August', 'September', 'October', 'November', 'December', //
  ];

  /// What is due from [from] (inclusive) until [days] later.
  static List<GstDate> upcoming(
    DateTime from, {
    int days = 10,
    required bool composition,
    required bool quarterly,
    required String stateCode,
  }) {
    final start = DateTime(from.year, from.month, from.day);
    final end = DateTime(from.year, from.month, from.day + days);
    final out = <GstDate>[];
    void add(String name, String about, DateTime day) {
      if (!day.isBefore(start) && !day.isAfter(end)) out.add(GstDate(name, about, day));
    }

    for (var m = DateTime(start.year, start.month); !m.isAfter(end); m = DateTime(m.year, m.month + 1)) {
      final last = DateTime(m.year, m.month - 1);
      final month = '${_months[last.month - 1]} ${last.year}';
      final afterQuarter = last.month % 3 == 0;
      final quarter = '${_months[(last.month - 3) % 12]} to $month';
      final fyEnd = m.month >= 4 ? m.year : m.year - 1;
      if (composition) {
        if (afterQuarter) add('CMP-08', 'Tax for $quarter', DateTime(m.year, m.month, 18));
        // Notification 12/2024: the 30th of June, from the year 2024-25.
        if (m.month == 6) add('GSTR-4', 'The year to March ${m.year}', DateTime(m.year, 6, 30));
        continue;
      }
      if (!quarterly) {
        add('GSTR-1', 'Sales of $month', DateTime(m.year, m.month, 11));
        add('GSTR-3B', 'Tax for $month', DateTime(m.year, m.month, 20));
      } else if (afterQuarter) {
        add('GSTR-1', 'Sales of $quarter', DateTime(m.year, m.month, 13));
        add('GSTR-3B', 'Tax for $quarter', DateTime(m.year, m.month, _by22nd.contains(stateCode) ? 22 : 24));
      } else {
        add('PMT-06', 'Tax for $month', DateTime(m.year, m.month, 25));
      }
      if (m.month == 12) add('GSTR-9', 'The year to March $fyEnd, if you have to file it', DateTime(m.year, 12, 31));
    }
    return out..sort((a, b) => a.lastDay.compareTo(b.lastDay));
  }
}
