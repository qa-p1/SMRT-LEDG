import 'money.dart';

/// Money expected in one stretch of days, from what is due.
class ForecastStep {
  final String label;
  final DateTime until;
  final Money moneyIn;
  final Money moneyOut;

  /// Cash and bank at the end, if everything happens on its day.
  final Money left;
  const ForecastStep({required this.label, required this.until, required this.moneyIn, required this.moneyOut, required this.left});
}

/// Something worth a look today.
class BookAlert {
  /// "overdue", "to_pay", "credit_limit", "low_stock", "gst", "msme", "loan", "month_end",
  /// "approval", "overdraft".
  final String kind;
  final String title;
  final String about;

  /// Late already, or about to cost money.
  final bool isUrgent;
  const BookAlert(this.kind, this.title, this.about, {this.isUrgent = false});
}
