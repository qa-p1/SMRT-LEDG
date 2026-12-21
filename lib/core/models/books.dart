import '../constants/accounting_constants.dart';
import 'money.dart';

/// One line of an entry with several lines, as an accountant types it.
class EntryLine {
  final String accountId;
  final String? partyId;
  final Money debit;
  final Money credit;
  final String note;
  final String? costCentreId;

  const EntryLine({
    required this.accountId,
    this.partyId,
    this.debit = Money.zero,
    this.credit = Money.zero,
    this.note = '',
    this.costCentreId,
  });
}

class CostCentre {
  final String id;
  final String name;
  final bool isArchived;
  const CostCentre({required this.id, required this.name, this.isArchived = false});
}

/// A kind of expense or income the person added. "Travel" can have "Fuel" below it; entries then say
/// "Travel: Fuel".
class EntryCategory {
  final String id;
  final String name;
  final String? parentId;
  final String parentName;
  final bool isIncome;

  /// The account its entries go to. Null is the usual one.
  final String? accountId;
  final bool isArchived;

  const EntryCategory({
    this.id = '',
    required this.name,
    this.parentId,
    this.parentName = '',
    this.isIncome = false,
    this.accountId,
    this.isArchived = false,
  });

  String get fullName => parentName.isEmpty ? name : '$parentName: $name';
}

enum DepreciationMethod {
  wdv('wdv', 'On what is left each year (WDV)'),
  slm('slm', 'The same amount each year (SLM)');

  final String value;
  final String label;
  const DepreciationMethod(this.value, this.label);

  static DepreciationMethod fromValue(String? raw) => values.firstWhere((e) => e.value == raw, orElse: () => wdv);
}

/// Something the business uses for years: a van, a computer, a machine.
class FixedAsset {
  final String id;
  final String name;

  /// "Computers", "Furniture"…, for the register.
  final String kind;
  final String accountId;
  final DateTime boughtOn;
  final DateTime usedFrom;
  final Money cost;

  /// What it should still fetch at the end. Never written off below it.
  final Money scrap;
  final DepreciationMethod method;

  /// Per year: of the cost for SLM, of what is left for WDV.
  final RateBps rate;

  /// As in the income-tax rules: a full year's rate, or half of it when used for less than 180 days
  /// in the first year. Otherwise it is counted by days.
  final bool halfYearRule;

  /// For assets from before the file: what was written off already, and until when.
  final Money openingWrittenOff;
  final DateTime? openingOn;
  final DateTime? soldOn;
  final Money soldFor;
  final String serialNo;
  final String place;
  final String notes;

  /// Written off in the books so far, the opening amount included.
  final Money writtenOff;

  const FixedAsset({
    this.id = '',
    required this.name,
    this.kind = '',
    this.accountId = '',
    required this.boughtOn,
    required this.usedFrom,
    required this.cost,
    this.scrap = Money.zero,
    this.method = DepreciationMethod.wdv,
    required this.rate,
    this.halfYearRule = false,
    this.openingWrittenOff = Money.zero,
    this.openingOn,
    this.soldOn,
    this.soldFor = Money.zero,
    this.serialNo = '',
    this.place = '',
    this.notes = '',
    this.writtenOff = Money.zero,
  });

  bool get isSold => soldOn != null;
  Money get bookValue => isSold ? Money.zero : cost - writtenOff;
}

/// How an asset came into the books.
enum AssetSource {
  opening('We had it before this file'),
  paid('Bought and paid now'),
  bill('It is on a purchase bill I entered');

  final String label;
  const AssetSource(this.label);
}

enum LoanMethod {
  reducing('reducing', 'On what is left (usual for banks)'),
  flat('flat', 'Flat, on the whole loan'),
  interestOnly('interest_only', 'Interest each month, the loan at the end');

  final String value;
  final String label;
  const LoanMethod(this.value, this.label);

  static LoanMethod fromValue(String? raw) => values.firstWhere((e) => e.value == raw, orElse: () => reducing);
}

/// Money borrowed or lent, paid back in instalments.
class Loan {
  final String id;
  final String name;

  /// We borrowed it. False: we lent it.
  final bool isTaken;
  final String accountId;

  /// Where the instalments are paid from or come in.
  final String? moneyAccountId;
  final Money principal;
  final RateBps rate;
  final LoanMethod method;
  final int months;
  final Money emi;
  final DateTime startedOn;
  final DateTime firstDue;

  /// Instalments paid before this file started. [principal] is then what was still left.
  final int paidBefore;
  final String notes;
  final bool isClosed;

  /// What is still owed, from the books.
  final Money outstanding;

  /// Instalments entered in this file, and the interest paid with them.
  final int paidCount;
  final Money interestSoFar;

  const Loan({
    this.id = '',
    required this.name,
    this.isTaken = true,
    this.accountId = '',
    this.moneyAccountId,
    required this.principal,
    required this.rate,
    this.method = LoanMethod.reducing,
    required this.months,
    required this.emi,
    required this.startedOn,
    required this.firstDue,
    this.paidBefore = 0,
    this.notes = '',
    this.isClosed = false,
    this.outstanding = Money.zero,
    this.paidCount = 0,
    this.interestSoFar = Money.zero,
  });

  /// The day instalment [number] is due, counted from 0. The 31st becomes the last day of short months.
  DateTime dueOn(int number) {
    final last = DateTime(firstDue.year, firstDue.month + number + 1, 0).day;
    return DateTime(firstDue.year, firstDue.month + number, firstDue.day < last ? firstDue.day : last);
  }

  DateTime? get nextDue => isClosed || outstanding.isZero ? null : dueOn(paidCount);
}

/// One instalment: what goes to interest, what makes the loan smaller, and what is left after it.
class Instalment {
  final DateTime due;
  final Money interest;
  final Money principal;
  final Money left;
  const Instalment({required this.due, required this.interest, required this.principal, required this.left});

  Money get total => interest + principal;
}

enum SpreadKind {
  prepaid('prepaid', 'Paid in advance', 'Insurance or rent paid for months to come. Each month gets its part.'),
  incomeInAdvance('income_in_advance', 'Received in advance', 'Money received for months to come. Each month gets its part.'),
  accrued('accrued', 'Owed, not billed yet', 'A cost of this month that is paid later, such as the electricity bill.');

  final String value;
  final String label;
  final String about;
  const SpreadKind(this.value, this.label, this.about);

  static SpreadKind fromValue(String? raw) => values.firstWhere((e) => e.value == raw, orElse: () => prepaid);
}

/// A cost or income that belongs to other months than the one it is paid in.
class SpreadCost {
  final String id;
  final String name;
  final SpreadKind kind;
  final String category;
  final Money total;
  final DateTime firstMonth;
  final int months;
  final String? partyId;
  final bool isStopped;

  /// The month ends already in the books. For [SpreadKind.accrued]: the day it was paid.
  final Set<DateTime> posted;

  const SpreadCost({
    this.id = '',
    required this.name,
    required this.kind,
    required this.category,
    required this.total,
    required this.firstMonth,
    this.months = 1,
    this.partyId,
    this.isStopped = false,
    this.posted = const {},
  });

  /// The part of month [number], counted from 0. The parts always add up to [total].
  Money part(int number) =>
      Money.paise(total.paise * (number + 1) ~/ months - total.paise * number ~/ months);

  /// The last day of month [number].
  DateTime endOf(int number) => DateTime(firstMonth.year, firstMonth.month + number + 1, 0);

  /// The months, counted from 0, that are not in the books.
  List<int> get open => [
        if (!isStopped)
          for (var i = 0; i < months; i++)
            if (!posted.contains(endOf(i))) i,
      ];

  Money get left => kind == SpreadKind.accrued
      ? (posted.isEmpty ? total : Money.zero)
      : open.fold(Money.zero, (t, i) => t + part(i));

  bool get isDone => isStopped || (kind == SpreadKind.accrued ? posted.isNotEmpty : open.isEmpty);
}

/// Something to post at the end of a month: part of a prepaid cost, or depreciation.
class DueWork {
  final String title;
  final DateTime day;
  final Money amount;
  const DueWork(this.title, this.day, this.amount);
}

/// An expense a staff member entered that waits until someone who may says yes.
class PendingExpense {
  final String id;
  final Money amount;
  final DateTime day;
  final String category;
  final String narration;
  final String askedBy;
  final String? askedById;

  /// "waiting", "approved" or "refused".
  final String status;
  final String answer;
  final String answeredBy;
  final String? voucherId;
  final DateTime createdAt;
  final PaymentMode mode;
  final String? partyId;
  final int photoCount;

  const PendingExpense({
    required this.id,
    required this.amount,
    required this.day,
    required this.category,
    required this.narration,
    required this.askedBy,
    this.askedById,
    required this.status,
    this.answer = '',
    this.answeredBy = '',
    this.voucherId,
    required this.createdAt,
    this.mode = PaymentMode.cash,
    this.partyId,
    this.photoCount = 0,
  });

  bool get isWaiting => status == 'waiting';
}

/// A bill of a small supplier that the law wants paid in time.
class MsmeBill {
  final String billId;
  final String billNo;
  final String partyId;
  final String partyName;
  final DateTime billDate;

  /// The last day: the agreed one but at most 45 days, or 15 days without a written agreement.
  final DateTime lastDay;
  final Money unpaid;
  const MsmeBill({
    required this.billId,
    required this.billNo,
    required this.partyId,
    required this.partyName,
    required this.billDate,
    required this.lastDay,
    required this.unpaid,
  });

  int daysLeft(DateTime today) =>
      DateTime.utc(lastDay.year, lastDay.month, lastDay.day)
          .difference(DateTime.utc(today.year, today.month, today.day))
          .inDays;
}
