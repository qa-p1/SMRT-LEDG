import 'dart:convert';

import '../constants/accounting_constants.dart';
import 'money.dart';

/// One way a counter bill was paid. A bill can have several: part cash, part UPI.
class Tender {
  final PaymentMode mode;
  final Money amount;
  final String reference;
  const Tender(this.mode, this.amount, {this.reference = ''});
}

/// Notes and coins in use, in rupees. The 2000 note is still legal tender, though rarely seen.
const kCashDenominations = [2000, 500, 200, 100, 50, 20, 10, 5, 2, 1];

/// How many of each note and coin were counted.
typedef CashCount = Map<int, int>;

Money cashCountTotal(CashCount c) =>
    Money.rupees(c.entries.fold(0, (t, e) => t + e.key * e.value));

String encodeCashCount(CashCount c) =>
    jsonEncode({for (final e in c.entries) if (e.value > 0) '${e.key}': e.value});

CashCount decodeCashCount(String raw) => {
      for (final e in (jsonDecode(raw) as Map).entries) int.parse(e.key as String): e.value as int,
    };

/// One day (or shift) at a cash drawer, from counting it in the morning to counting it at night.
class CounterDay {
  final String id;
  final String accountId;
  final DateTime openedAt;
  final String openedBy;
  final Money opening;
  final CashCount openingCount;
  final DateTime? closedAt;
  final String closedBy;
  final Money? closing;
  final CashCount closingCount;

  /// What should be in the drawer: the opening amount and all cash in and out since.
  final Money expected;

  /// Counter bills since opening, and what came in by each way of paying.
  final int billCount;
  final Money sales;
  final Map<PaymentMode, Money> received;
  final String note;

  const CounterDay({
    required this.id,
    required this.accountId,
    required this.openedAt,
    this.openedBy = '',
    required this.opening,
    this.openingCount = const {},
    this.closedAt,
    this.closedBy = '',
    this.closing,
    this.closingCount = const {},
    required this.expected,
    this.billCount = 0,
    this.sales = Money.zero,
    this.received = const {},
    this.note = '',
  });

  bool get isOpen => closedAt == null;

  /// Above zero: too much in the drawer.
  Money get difference => (closing ?? expected) - expected;
}
