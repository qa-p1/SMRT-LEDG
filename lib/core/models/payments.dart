import 'dart:convert';

import 'money.dart';

enum ChequeStatus {
  inHand('in_hand', 'Not deposited'),
  deposited('deposited', 'Deposited'),
  cleared('cleared', 'Cleared'),
  returned('returned', 'Returned'),
  cancelled('cancelled', 'Cancelled');

  final String value;
  final String label;
  const ChequeStatus(this.value, this.label);

  static ChequeStatus fromValue(String? raw) =>
      values.firstWhere((e) => e.value == raw, orElse: () => inHand);
}

/// A cheque received or given. While it is [ChequeStatus.inHand] no money has moved and nothing is in
/// the books; depositing it adds the payment, and a returned cheque undoes that payment again.
class Cheque {
  final String id;
  final bool isReceived;
  final String partyId;
  final String partyName;
  final String? voucherId;
  final String chequeNo;
  final String bankName;
  final Money amount;
  final DateTime chequeDate;
  final ChequeStatus status;
  final DateTime statusDate;
  final String? accountId;

  /// The bills it is meant for, by bill id, until it is deposited.
  final Map<String, Money> bills;
  final String note;
  final String? branchId;

  const Cheque({
    required this.id,
    required this.isReceived,
    required this.partyId,
    required this.partyName,
    this.voucherId,
    this.chequeNo = '',
    this.bankName = '',
    required this.amount,
    required this.chequeDate,
    required this.status,
    required this.statusDate,
    this.accountId,
    this.bills = const {},
    this.note = '',
    this.branchId,
  });

  /// For a cheque we gave, the words are the other way round.
  String get statusLabel => isReceived
      ? status.label
      : switch (status) {
          ChequeStatus.inHand => 'Given, not presented',
          ChequeStatus.deposited => 'Presented',
          _ => status.label,
        };

  factory Cheque.fromRow(Map<String, Object?> r) => Cheque(
        id: r['id'] as String,
        isReceived: r['is_received'] == 1,
        partyId: r['party_id'] as String,
        partyName: (r['party_name'] as String?) ?? '',
        voucherId: r['voucher_id'] as String?,
        chequeNo: r['cheque_no'] as String,
        bankName: r['bank_name'] as String,
        amount: Money.paise(r['amount_paise'] as int),
        chequeDate: DateTime.parse(r['cheque_date'] as String),
        status: ChequeStatus.fromValue(r['status'] as String?),
        statusDate: DateTime.parse(r['status_date'] as String),
        accountId: r['account_id'] as String?,
        bills: billsFromJson(r['links_json'] as String),
        note: r['note'] as String,
        branchId: r['branch_id'] as String?,
      );

  static String billsToJson(Map<String, Money> bills) =>
      jsonEncode({for (final e in bills.entries) e.key: e.value.paise});

  static Map<String, Money> billsFromJson(String raw) {
    final j = jsonDecode(raw);
    return j is Map ? {for (final e in j.entries) e.key as String: Money.paise(e.value as int)} : const {};
  }
}

/// A bill made again every day, week or month, such as rent or a maintenance contract.
class RecurringBill {
  final String id;
  final String title;
  final String partyId;
  final String partyName;
  final Map<String, Object?> draft;
  final String frequency;
  final DateTime nextRunDate;
  final int anchorDay;
  final DateTime? endDate;

  /// Days until each new bill is due.
  final int dueDays;
  final bool isActive;

  const RecurringBill({
    required this.id,
    required this.title,
    required this.partyId,
    required this.partyName,
    required this.draft,
    required this.frequency,
    required this.nextRunDate,
    required this.anchorDay,
    this.endDate,
    this.dueDays = 0,
    this.isActive = true,
  });

  bool isDueOn(DateTime day) =>
      isActive && !nextRunDate.isAfter(DateTime(day.year, day.month, day.day, 23, 59, 59));

  factory RecurringBill.fromRow(Map<String, Object?> r) => RecurringBill(
        id: r['id'] as String,
        title: r['title'] as String,
        partyId: r['party_id'] as String,
        partyName: (r['party_name'] as String?) ?? '',
        draft: (jsonDecode(r['draft_json'] as String) as Map).cast<String, Object?>(),
        frequency: r['frequency'] as String,
        nextRunDate: DateTime.parse(r['next_run_date'] as String),
        anchorDay: r['anchor_day'] as int,
        endDate: DateTime.tryParse((r['end_date'] as String?) ?? ''),
        dueDays: r['due_days'] as int,
        isActive: r['is_active'] == 1,
      );
}
