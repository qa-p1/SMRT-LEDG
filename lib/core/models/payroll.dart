import 'dart:convert';

import 'money.dart';

/// "2026-12" for any day of December 2026.
String monthKey(DateTime d) => '${d.year}-${'${d.month}'.padLeft(2, '0')}';
DateTime monthOf(String key) => DateTime(int.parse(key.substring(0, 4)), int.parse(key.substring(5, 7)));

enum AttendanceMark {
  present('P', 'Present'),
  half('H', 'Half day'),
  absent('A', 'Absent'),
  leave('L', 'Paid leave'),
  off('O', 'Day off');

  final String letter;
  final String label;
  const AttendanceMark(this.letter, this.label);

  static AttendanceMark? fromLetter(String? l) => values.where((m) => m.letter == l).firstOrNull;
}

/// What is paid besides the basic pay, such as a travel allowance.
class PayPart {
  final String name;
  final Money amount;

  /// Dearness allowance counts as wages for PF and ESI, like the basic pay. Rent and travel do not.
  final bool isWage;
  const PayPart(this.name, this.amount, {this.isWage = false});

  Map<String, Object?> toJson() => {'name': name, 'paise': amount.paise, if (isWage) 'wage': true};
  factory PayPart.fromJson(Map<String, Object?> j) =>
      PayPart(j['name'] as String, Money.paise(j['paise'] as int), isWage: j['wage'] == true);
}

/// What someone earns, from a day on.
class PayPlan {
  /// By the day; otherwise by the month.
  final bool isDaily;

  /// Basic pay for a month or a day.
  final Money basic;
  final List<PayPart> parts;
  final Money overtimePerHour;

  /// By how many days a month's pay is divided for a day off: 26 and 30 are common; 0 is the days
  /// the month has.
  final int daysInMonth;
  final bool hasPf;

  /// PF on the whole wages, also above the ceiling of the law.
  final bool pfOnAll;

  /// Part of the employer's PF goes to the pension scheme. Not for people over 58.
  final bool hasPension;
  final bool hasEsi;
  final Money professionalTax;

  const PayPlan({
    this.isDaily = false,
    this.basic = Money.zero,
    this.parts = const [],
    this.overtimePerHour = Money.zero,
    this.daysInMonth = 0,
    this.hasPf = false,
    this.pfOnAll = false,
    this.hasPension = true,
    this.hasEsi = false,
    this.professionalTax = Money.zero,
  });

  Money get total => parts.fold(basic, (t, p) => t + p.amount);

  String encode() => jsonEncode({
        'daily': isDaily, 'basic': basic.paise, 'parts': [for (final p in parts) p.toJson()], 'overtime': overtimePerHour.paise,
        'days': daysInMonth, 'pf': hasPf, 'pfAll': pfOnAll, 'pension': hasPension, 'esi': hasEsi, 'pt': professionalTax.paise, //
      });

  factory PayPlan.decode(String json) {
    final j = jsonDecode(json) as Map<String, Object?>;
    Money m(String k) => Money.paise((j[k] as num? ?? 0).toInt());
    return PayPlan(
      isDaily: j['daily'] == true,
      basic: m('basic'),
      parts: [for (final p in (j['parts'] as List? ?? const [])) PayPart.fromJson((p as Map).cast())],
      overtimePerHour: m('overtime'),
      daysInMonth: (j['days'] as num? ?? 0).toInt(),
      hasPf: j['pf'] == true,
      pfOnAll: j['pfAll'] == true,
      hasPension: j['pension'] != false,
      hasEsi: j['esi'] == true,
      professionalTax: m('pt'),
    );
  }
}

class Staff {
  final String id;
  final String name;
  final String phone;
  final String job;
  final DateTime joinedOn;
  final DateTime? leftOn;

  /// 1 is Monday and 7 is Sunday; 0 is none.
  final int weeklyOff;

  /// UPI ID or bank account, as it is typed on the payslip.
  final String payTo;
  final String pfNo;
  final String esiNo;
  final String note;
  final bool isArchived;
  final PayPlan plan;

  /// What we owe them. Below zero, they took an advance.
  final Money owed;

  const Staff({
    this.id = '',
    required this.name,
    this.phone = '',
    this.job = '',
    required this.joinedOn,
    this.leftOn,
    this.weeklyOff = 7,
    this.payTo = '',
    this.pfNo = '',
    this.esiNo = '',
    this.note = '',
    this.isArchived = false,
    this.plan = const PayPlan(),
    this.owed = Money.zero,
  });

  bool worksIn(DateTime month) =>
      !joinedOn.isAfter(DateTime(month.year, month.month + 1, 0)) && !(leftOn?.isBefore(DateTime(month.year, month.month)) ?? false);
}

/// The rates of the law, from a month on. Kept in the file, so that a new rate can be typed in
/// without a new version of the app.
class PayRates {
  /// The first day these hold.
  final DateTime from;
  final RateBps pf;
  final RateBps pension;
  final Money pfCeiling;

  /// Insurance (EDLI) and the charges for running the PF, paid by the employer.
  final RateBps pfCharges;
  final RateBps esiStaff;
  final RateBps esiEmployer;
  final Money esiCeiling;

  /// Who earns no more than this a day pays no share of the ESI; the employer still does.
  final Money esiFreeDaily;

  const PayRates({
    required this.from,
    this.pf = const RateBps(1200),
    this.pension = const RateBps(833),
    required this.pfCeiling,
    this.pfCharges = const RateBps(100),
    this.esiStaff = const RateBps(75),
    this.esiEmployer = const RateBps(325),
    this.esiCeiling = const Money.rupees(21000),
    this.esiFreeDaily = const Money.rupees(176),
  });

  /// PF: 12% from each side, 8.33% of it to the pension scheme. The ceiling rose from 15,000 to
  /// 25,000 on 17 September 2026 (S.O. 5109(E), Press Information Bureau release 2310973).
  /// ESI: 0.75% and 3.25% on wages up to 21,000. Looked up in December 2026.
  static final List<PayRates> law = [
    PayRates(from: DateTime(2019, 7), pfCeiling: const Money.rupees(15000)),
    PayRates(from: DateTime(2026, 9, 17), pfCeiling: const Money.rupees(25000)),
  ];

  Map<String, Object?> toJson() => {
        'from': from.toIso8601String().substring(0, 10), 'pf': pf.bps, 'pension': pension.bps, 'pfCeiling': pfCeiling.paise,
        'pfCharges': pfCharges.bps, 'esiStaff': esiStaff.bps, 'esiEmployer': esiEmployer.bps, 'esiCeiling': esiCeiling.paise,
        'esiFreeDaily': esiFreeDaily.paise, //
      };

  factory PayRates.fromJson(Map<String, Object?> j) {
    int n(String k) => (j[k] as num).toInt();
    return PayRates(
      from: DateTime.parse(j['from'] as String), pf: RateBps(n('pf')), pension: RateBps(n('pension')), pfCeiling: Money.paise(n('pfCeiling')),
      pfCharges: RateBps(n('pfCharges')), esiStaff: RateBps(n('esiStaff')), esiEmployer: RateBps(n('esiEmployer')),
      esiCeiling: Money.paise(n('esiCeiling')), esiFreeDaily: Money.paise(n('esiFreeDaily')), //
    );
  }
}

/// What is typed in for one month only.
class SlipExtras {
  final Money bonus;
  final Money otherDeduction;
  final String deductionNote;
  final Money tds;
  const SlipExtras({this.bonus = Money.zero, this.otherDeduction = Money.zero, this.deductionNote = '', this.tds = Money.zero});
}

/// One line of a payslip. [dues] says whom it is owed to: 'pf', 'esi', 'pt', 'tds', or empty.
class SlipLine {
  final String name;
  final Money amount;
  final String dues;
  const SlipLine(this.name, this.amount, {this.dues = ''});

  Map<String, Object?> toJson() => {'name': name, 'paise': amount.paise, if (dues.isNotEmpty) 'dues': dues};
  factory SlipLine.fromJson(Map<String, Object?> j) =>
      SlipLine(j['name'] as String, Money.paise(j['paise'] as int), dues: j['dues'] as String? ?? '');
}

class Payslip {
  final String id;
  final String staffId;
  final String staffName;
  final String month;
  final String voucherId;

  /// In half days, so that they stay whole numbers.
  final int paidHalves;
  final int absentHalves;
  final int notMarked;
  final int overtimeMinutes;
  final List<SlipLine> earned;
  final List<SlipLine> kept;

  /// What the employer pays on top.
  final List<SlipLine> employer;

  /// Wages that PF and ESI are worked out on.
  final Money wages;

  const Payslip({
    this.id = '',
    required this.staffId,
    this.staffName = '',
    required this.month,
    this.voucherId = '',
    required this.paidHalves,
    required this.absentHalves,
    this.notMarked = 0,
    this.overtimeMinutes = 0,
    required this.earned,
    required this.kept,
    required this.employer,
    this.wages = Money.zero,
  });

  static Money _sum(List<SlipLine> l) => l.fold(Money.zero, (t, x) => t + x.amount);
  Money get gross => _sum(earned);
  Money get deductions => _sum(kept);
  Money get net => gross - deductions;
  Money get employerShare => _sum(employer);
  Money get cost => gross + employerShare;
  Money of(String dues) => _sum([for (final l in kept) if (l.dues == dues) l]);

  static String days(int halves) => halves.isEven ? '${halves ~/ 2}' : '${halves ~/ 2}.5';

  String encode() => jsonEncode({
        'paid': paidHalves, 'absent': absentHalves, 'notMarked': notMarked, 'overtime': overtimeMinutes, 'wages': wages.paise,
        'earned': [for (final l in earned) l.toJson()], 'kept': [for (final l in kept) l.toJson()],
        'employer': [for (final l in employer) l.toJson()], //
      });

  factory Payslip.fromRow(Map<String, Object?> r) {
    final j = jsonDecode(r['slip_json'] as String) as Map<String, Object?>;
    List<SlipLine> lines(String k) => [for (final l in j[k] as List) SlipLine.fromJson((l as Map).cast())];
    int n(String k) => (j[k] as num? ?? 0).toInt();
    return Payslip(
      id: r['id'] as String, staffId: r['staff_id'] as String, staffName: r['staff_name'] as String? ?? '', month: r['month'] as String,
      voucherId: r['voucher_id'] as String, paidHalves: n('paid'), absentHalves: n('absent'), notMarked: n('notMarked'),
      overtimeMinutes: n('overtime'), wages: Money.paise(n('wages')), earned: lines('earned'), kept: lines('kept'), employer: lines('employer'), //
    );
  }
}

/// One line of what was earned by and paid to someone.
class StaffRow {
  final String voucherId;
  final DateTime day;
  final String title;
  final Money earned;
  final Money paid;

  /// What we owe after it.
  final Money owed;
  final String? slipId;
  const StaffRow({required this.voucherId, required this.day, required this.title, required this.earned, required this.paid, required this.owed, this.slipId});
}
