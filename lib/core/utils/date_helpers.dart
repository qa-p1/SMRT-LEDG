import 'package:intl/intl.dart';

class DateHelpers {
  static final DateFormat shortDate = DateFormat('dd MMM yyyy');
  static final DateFormat compactDate = DateFormat('dd MMM');
  static final DateFormat dateTime = DateFormat('dd MMM yyyy, hh:mm a');
  static final DateFormat monthYear = DateFormat('MMM yyyy');
  static final DateFormat isoDate = DateFormat('yyyy-MM-dd');

  /// Returns current Indian Financial Year label like "2026-27".
  static String currentFinancialYear([DateTime? now]) {
    final d = now ?? DateTime.now();
    final startYear = d.month >= 4 ? d.year : d.year - 1;
    final endYearShort = (startYear + 1) % 100;
    return '$startYear-${endYearShort.toString().padLeft(2, '0')}';
  }

  static (DateTime start, DateTime end) financialYearBounds(String fyLabel) {
    final startYear = int.tryParse(fyLabel.split('-').first) ?? DateTime.now().year;
    return (
      DateTime(startYear, 4, 1),
      DateTime(startYear + 1, 3, 31, 23, 59, 59),
    );
  }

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

  static int daysOverdue(DateTime? dueDate) {
    if (dueDate == null) return 0;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final d = DateTime(dueDate.year, dueDate.month, dueDate.day);
    final diff = today.difference(d).inDays;
    return diff > 0 ? diff : 0;
  }

  static String formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }
}
