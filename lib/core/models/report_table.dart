import '../utils/date_helpers.dart';
import 'money.dart';

enum ColumnKind { text, money, quantity, percent, number, date }

class ReportColumn {
  final String title;
  final ColumnKind kind;

  /// How wide next to the others.
  final double flex;
  const ReportColumn(this.title, {this.kind = ColumnKind.text, this.flex = 1});

  bool get isNumber => kind != ColumnKind.text && kind != ColumnKind.date;
}

/// A report as rows and columns. The screen, the PDF, the Excel and the CSV file are all made from it.
///
/// Cells are a [String], [Money], [QtyMilli], [RateBps], [num], [DateTime] or null.
class ReportTable {
  final String title;

  /// The period and what it was limited to.
  final String about;
  final List<ReportColumn> columns;
  final List<List<Object?>> rows;
  final List<Object?>? totals;

  /// What each row is about, to open it when tapped.
  final List<String?> ids;

  /// Rows that are a heading or a sum.
  final Set<int> bold;

  const ReportTable({
    required this.title,
    this.about = '',
    required this.columns,
    required this.rows,
    this.totals,
    this.ids = const [],
    this.bold = const {},
  });

  static String text(Object? v, {String Function(Money)? money}) => switch (v) {
        null => '',
        final Money m => money?.call(m) ?? m.format(),
        final QtyMilli q => q.format(),
        final RateBps r => r.format(),
        final DateTime d => DateHelpers.shortDate.format(d),
        _ => '$v',
      };
}
