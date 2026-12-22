/// Reads a date the way people type it into a book: "5" is the last 5th, "5/4" the last 5 April,
/// "5/4/25" is exact, "-1" is yesterday and nothing is [today]. Null if it is not a date.
DateTime? readTypedDate(String text, DateTime today) {
  final t = text.trim();
  final day = DateTime(today.year, today.month, today.day);
  if (t.isEmpty || t == '.') return day;
  final away = RegExp(r'^([+-])(\d{1,3})$').firstMatch(t);
  if (away != null) {
    final n = int.parse(away[2]!) * (away[1] == '-' ? -1 : 1);
    return DateTime(day.year, day.month, day.day + n);
  }
  final m = RegExp(r'^(\d{1,2})(?:[/.\- ](\d{1,2})(?:[/.\- ](\d{4}|\d{2}))?)?$').firstMatch(t);
  if (m == null) return null;
  final d = int.parse(m[1]!);
  DateTime? exact(int year, int month) {
    final x = DateTime(year, month, d);
    return month >= 1 && month <= 12 && x.day == d && d > 0 ? x : null;
  }

  if (m[3] != null) return exact(int.parse(m[3]!) + (m[3]!.length == 2 ? 2000 : 0), int.parse(m[2]!));
  if (m[2] != null) {
    final month = int.parse(m[2]!);
    // 29 February is only in some years.
    for (var back = 0; back <= 4; back++) {
      final x = exact(day.year - back, month);
      if (x != null && !x.isAfter(day)) return x;
    }
    return null;
  }
  for (var back = 0; back <= 2; back++) {
    final first = DateTime(day.year, day.month - back);
    final x = exact(first.year, first.month);
    if (x != null && !x.isAfter(day)) return x;
  }
  return null;
}
