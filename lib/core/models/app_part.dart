/// Parts of the app that a business may not need. A part that is hidden keeps its data.
enum AppPart {
  bills('Bills', 'Sale and purchase bills, quotes, orders and notes'),
  items('Items and stock', 'Prices, what is left, godowns, labels'),
  counter('Counter', 'Quick sales over the counter and the cash of the day'),
  accounts('Accounts', 'Bank statements, assets, loans, month end and journal'),
  staff('Staff and pay', 'Attendance, advances, payslips, PF and ESI', isOnFromStart: false);

  final String label;
  final String about;
  final bool isOnFromStart;
  const AppPart(this.label, this.about, {this.isOnFromStart = true});

  /// The counter sells items on bills.
  List<AppPart> get needs => this == counter ? const [bills, items] : const [];
}
