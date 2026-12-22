/// What the health check looks for.
enum HealthKind {
  storage('The file itself is readable from start to end'),
  links('Every line belongs to an entry, and every entry to a party and account that exist'),
  unbalanced('Debit and credit are the same in every entry'),
  entryTotals('What an entry says is what its lines say'),
  withoutParty('Everything owed has a name'),
  openings('Opening balances are posted as they were typed'),
  billsPaid('Bills are marked paid or unpaid as their payments say'),
  stock('No item is below zero'),
  numbers('No bill number is missing'),
  dates('No entry has a date that cannot be right');

  /// Said when nothing was found.
  final String good;
  const HealthKind(this.good);
}

/// One kind of problem in the file.
class HealthFinding {
  final HealthKind kind;
  final String title;

  /// What it means and what to do about it.
  final String detail;

  /// The app can put it right by itself.
  final bool canRepair;

  /// The entries or items it is about, to open them.
  final List<({String id, String name})> entries;
  final List<({String id, String name})> items;
  const HealthFinding(
    this.kind,
    this.title,
    this.detail, {
    this.canRepair = false,
    this.entries = const [],
    this.items = const [],
  });
}
