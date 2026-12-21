import 'money.dart';

/// One line of a bank statement. Above zero is money that came in.
class BankLine {
  final String id;
  final DateTime day;
  final String description;
  final String reference;
  final Money amount;
  final Money? balance;
  final bool isIgnored;

  /// The entries in the books this line stands for.
  final List<BankMatch> matches;

  const BankLine({
    required this.id,
    required this.day,
    required this.description,
    this.reference = '',
    required this.amount,
    this.balance,
    this.isIgnored = false,
    this.matches = const [],
  });

  bool get isMatched => matches.isNotEmpty;
}

/// Money that moved on a bank account, in the books.
class BankMatch {
  final String voucherId;
  final String voucherNo;
  final DateTime day;
  final String about;
  final String reference;
  final Money amount;
  const BankMatch({
    required this.voucherId,
    required this.voucherNo,
    required this.day,
    required this.about,
    this.reference = '',
    required this.amount,
  });
}

/// What the app would do with a line that has no entry yet.
class BankSuggestion {
  final String lineId;

  /// An entry that fits.
  final BankMatch? entry;

  /// The number or name of the entry is in the line, or it is the only one that fits.
  final bool isSure;

  /// From what the person did with lines like this one.
  final String? partyId;
  final String category;

  const BankSuggestion(this.lineId, {this.entry, this.isSure = false, this.partyId, this.category = ''});
}

/// Books and bank side by side on one day.
class BankPosition {
  final DateTime day;

  /// What the books say.
  final Money books;

  /// In the books, but not on the statement yet.
  final Money moneyInNotAtBank;
  final Money moneyOutNotAtBank;

  /// On the statement, but not in the books.
  final Money notInBooks;

  /// The last balance on the statement up to that day.
  final Money? bank;

  const BankPosition({
    required this.day,
    required this.books,
    required this.moneyInNotAtBank,
    required this.moneyOutNotAtBank,
    required this.notInBooks,
    this.bank,
  });

  Money get expected => books - moneyInNotAtBank + moneyOutNotAtBank + notInBooks;

  /// Null when the statement has no balances.
  Money? get difference => bank == null ? null : bank! - expected;
}

/// A line learned from the person: "RENT" going out is rent.
class BankRule {
  final String id;
  final String words;
  final bool isDeposit;
  final String? partyId;
  final String category;
  const BankRule({required this.id, required this.words, required this.isDeposit, this.partyId, this.category = ''});
}
