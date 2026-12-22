import 'package:intl/intl.dart';

class DateHelpers {
  /// How dates can be written, with an example.
  static const formats = {'dd MMM yyyy': '05 Apr 2026', 'dd/MM/yyyy': '05/04/2026', 'dd-MM-yyyy': '05-04-2026', 'yyyy-MM-dd': '2026-04-05'};

  static DateFormat _date = DateFormat(formats.keys.first);
  static DateFormat _dateTime = DateFormat('${formats.keys.first}, hh:mm a');

  /// The format of the open file. Everything that shows or prints a date follows it.
  static void use(String format) {
    final known = formats.containsKey(format) ? format : formats.keys.first;
    if (_date.pattern == known) return;
    _date = DateFormat(known);
    _dateTime = DateFormat('$known, hh:mm a');
  }

  static DateFormat get shortDate => _date;
  static DateFormat get dateTime => _dateTime;
  static final DateFormat compactDate = DateFormat('dd MMM');
  static final DateFormat monthYear = DateFormat('MMM yyyy');
  static final DateFormat weekday = DateFormat('EEEE');
  static final DateFormat isoDate = DateFormat('yyyy-MM-dd');

  /// Computes the Financial Year label (e.g. "2026-27") dynamically from [date]
  /// and configurable [startMonth] (1..12, default April = 4 for Indian FY).
  static String financialYearForDate(DateTime date, {int startMonth = 4}) {
    if (startMonth == 1) {
      return '${date.year}';
    }
    final startYear = date.month >= startMonth ? date.year : date.year - 1;
    final endYearShort = (startYear + 1) % 100;
    return '$startYear-${endYearShort.toString().padLeft(2, '0')}';
  }

  static String currentFinancialYear({DateTime? now, int startMonth = 4}) =>
      financialYearForDate(now ?? DateTime.now(), startMonth: startMonth);

  /// Short FY tag suitable for <= 16 char GST voucher numbers, e.g. "26-27".
  static String shortFyTag(String fyLabel) {
    if (fyLabel.contains('-')) {
      final parts = fyLabel.split('-');
      final a = parts[0].length >= 4 ? parts[0].substring(2, 4) : parts[0];
      final b = parts[1].length >= 2 ? parts[1].substring(0, 2) : parts[1];
      return '$a-$b';
    }
    return fyLabel.length >= 4 ? fyLabel.substring(2, 4) : fyLabel;
  }

  static (DateTime start, DateTime end) financialYearBounds(
    String fyLabel, {
    int startMonth = 4,
  }) {
    final startYear =
        int.tryParse(fyLabel.split('-').first) ?? DateTime.now().year;
    if (startMonth == 1) {
      return (
        DateTime(startYear, 1, 1),
        DateTime(startYear, 12, 31, 23, 59, 59),
      );
    }
    final endYear = startYear + 1;
    final endMonth = startMonth - 1;
    final lastDay = DateTime(endYear, endMonth + 1, 0).day;
    return (
      DateTime(startYear, startMonth, 1),
      DateTime(endYear, endMonth, lastDay, 23, 59, 59),
    );
  }

  static bool isSameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  static String relativeLabel(DateTime date) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final d = DateTime(date.year, date.month, date.day);
    final diff = today.difference(d).inDays;
    if (diff == 0) return 'Today';
    if (diff == 1) return 'Yesterday';
    if (diff > 1 && diff < 7) return '$diff days ago';
    if (diff < 0 && diff > -7) return 'In ${-diff}d';
    return shortDate.format(date);
  }

  static bool isOverdue(DateTime? dueDate) {
    if (dueDate == null) return false;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final d = DateTime(dueDate.year, dueDate.month, dueDate.day);
    return d.isBefore(today);
  }

  /// Calendar days from [from] to [to], ignoring the time of day and clock changes.
  static int daysBetween(DateTime from, DateTime to) =>
      DateTime.utc(to.year, to.month, to.day)
          .difference(DateTime.utc(from.year, from.month, from.day))
          .inDays;

  /// The next date of something that repeats 'daily', 'weekly' or 'monthly'. [anchorDay] is the day of
  /// the month it is meant for; shorter months use their last day.
  static DateTime nextOccurrence(DateTime date, String frequency, int anchorDay) {
    switch (frequency) {
      case 'daily':
        return DateTime(date.year, date.month, date.day + 1);
      case 'weekly':
        return DateTime(date.year, date.month, date.day + 7);
      default:
        final months = switch (frequency) { 'quarterly' => 3, 'yearly' => 12, _ => 1 };
        final lastDay = DateTime(date.year, date.month + months + 1, 0).day;
        return DateTime(date.year, date.month + months, anchorDay < lastDay ? anchorDay : lastDay);
    }
  }

  static int daysOverdue(DateTime? dueDate) {
    if (dueDate == null) return 0;
    final days = daysBetween(dueDate, DateTime.now());
    return days > 0 ? days : 0;
  }

  static String formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }
}
