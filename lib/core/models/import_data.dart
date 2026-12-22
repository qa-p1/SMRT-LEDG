import '../constants/accounting_constants.dart';
import 'item.dart';
import 'money.dart';

/// What a file from another app says, before anything is saved. Every reader makes one of these.
class ImportData {
  /// "Tally", or "a list" for Excel and CSV files.
  final String source;
  final List<ImportParty> parties;
  final List<ImportAccount> accounts;
  final List<ImportItem> items;
  final List<ImportEntry> entries;

  /// Lines that are left out, and why.
  final List<String> problems;

  /// Things worth knowing that leave nothing out.
  final List<String> notes;

  const ImportData({
    required this.source,
    this.parties = const [],
    this.accounts = const [],
    this.items = const [],
    this.entries = const [],
    this.problems = const [],
    this.notes = const [],
  });

  bool get isEmpty => parties.isEmpty && accounts.isEmpty && items.isEmpty && entries.isEmpty;

  /// What each party comes to in the file, to compare with the other app. Above zero: they owe.
  Map<String, Money> get partyTotals {
    final out = <String, Money>{for (final p in parties) p.name: p.opening};
    void add(String? name, Money m) {
      if (name != null) out[name] = (out[name] ?? Money.zero) + m;
    }

    final names = {for (final p in parties) p.name};
    for (final e in entries) {
      if (e.lines.isEmpty) {
        add(e.party, e.onParty);
      } else {
        for (final l in e.lines) {
          if (names.contains(l.ledger)) add(l.ledger, l.amount);
        }
      }
    }
    return out;
  }
}

class ImportParty {
  final String name;
  final PartyType type;
  final String phone;
  final String gstin;
  final String email;
  final String address;
  final String stateCode;

  /// Above zero: they owe the business.
  final Money opening;
  const ImportParty(
    this.name, {
    this.type = PartyType.customer,
    this.phone = '',
    this.gstin = '',
    this.email = '',
    this.address = '',
    this.stateCode = '',
    this.opening = Money.zero,
  });
}

/// An account of the other app's books.
class ImportAccount {
  final String name;
  final AccountGroup group;
  final String subGroup;

  /// Set for cash and bank accounts.
  final AccountType? moneyKind;

  /// Above zero: on the debit side.
  final Money opening;
  const ImportAccount(this.name, this.group, {this.subGroup = '', this.moneyKind, this.opening = Money.zero});
}

class ImportItem {
  final Item item;
  final QtyMilli? stock;

  /// What all of [stock] cost.
  final Money? stockValue;
  const ImportItem(this.item, {this.stock, this.stockValue});
}

enum ImportEntryKind {
  gave('You gave'),
  got('You got'),
  sale('Sale'),
  purchase('Purchase'),
  moneyIn('Money in'),
  moneyOut('Money out'),
  creditNote('Sales return'),
  debitNote('Purchase return'),

  /// What was owed before the first entry of the file.
  theyOwed('They owed before'),
  weOwed('You owed before');

  final String label;
  const ImportEntryKind(this.label);

  /// Whether the party owes more after it.
  bool get addsToParty => switch (this) {
        gave || sale || moneyOut || debitNote || theyOwed => true,
        got || purchase || moneyIn || creditNote || weOwed => false,
      };
}

/// One line of a ledger entry. [amount] is above zero on the debit side.
class ImportLine {
  final String ledger;
  final Money amount;
  const ImportLine(this.ledger, this.amount);
}

/// Goods that moved with an entry. [quantity] is above zero when they came in.
class ImportGoods {
  final String item;
  final QtyMilli quantity;
  final Money? cost;
  const ImportGoods(this.item, this.quantity, {this.cost});
}

class ImportEntry {
  final DateTime date;

  /// The number it had in the other app.
  final String number;
  final String narration;

  // A line of a list: one party or none, and one amount.
  final ImportEntryKind? kind;
  final String? party;
  final String phone;
  final Money amount;
  final PaymentMode mode;
  final String category;

  // An entry of real books: its lines, and what the other app calls it.
  final VoucherType? type;
  final List<ImportLine> lines;
  final List<ImportGoods> goods;

  const ImportEntry.simple({
    required this.date,
    required ImportEntryKind this.kind,
    required this.amount,
    this.party,
    this.phone = '',
    this.number = '',
    this.narration = '',
    this.mode = PaymentMode.cash,
    this.category = '',
  })  : type = null,
        lines = const [],
        goods = const [];

  const ImportEntry.withLines({
    required this.date,
    required VoucherType this.type,
    required this.lines,
    this.number = '',
    this.narration = '',
    this.goods = const [],
  })  : kind = null,
        party = null,
        phone = '',
        amount = Money.zero,
        mode = PaymentMode.cash,
        category = '';

  Money get onParty => kind!.addsToParty ? amount : -amount;

  Money get total => lines.isEmpty ? amount : lines.fold(Money.zero, (t, l) => l.amount.isPositive ? t + l.amount : t);
}

/// What the person chose for a list of entries.
class ImportChoices {
  /// The day before which nothing is known. Opening balances and stock are posted on it.
  final DateTime openingDate;

  /// Entries change only what parties owe. Cash, sales and profit start fresh in this app.
  final bool balancesOnly;

  /// Where money that came in or went out is booked.
  final String? moneyAccountId;
  const ImportChoices({required this.openingDate, this.balancesOnly = false, this.moneyAccountId});
}

/// One import, as it can be undone.
class ImportBatch {
  final String id;
  final DateTime at;
  final String by;
  final String source;
  final String fileName;
  final int parties;
  final int accounts;
  final int items;
  final int entries;
  final DateTime? undoneAt;
  const ImportBatch({
    required this.id,
    required this.at,
    required this.by,
    required this.source,
    required this.fileName,
    required this.parties,
    required this.accounts,
    required this.items,
    required this.entries,
    this.undoneAt,
  });

  static String _n(int n, String one, String more) => '$n ${n == 1 ? one : more}';

  String get summary => [
        if (parties > 0) _n(parties, 'party', 'parties'),
        if (accounts > 0) _n(accounts, 'account', 'accounts'),
        if (items > 0) _n(items, 'item', 'items'),
        if (entries > 0) _n(entries, 'entry', 'entries'),
      ].join(', ');
}

/// What an import did.
class ImportResult {
  final ImportBatch batch;

  /// Entries that an earlier import brought already.
  final int alreadyThere;
  final List<String> notes;
  const ImportResult(this.batch, {this.alreadyThere = 0, this.notes = const []});
}
