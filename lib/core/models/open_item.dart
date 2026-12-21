import '../constants/accounting_constants.dart';
import '../utils/date_helpers.dart';
import 'money.dart';

/// A bill, entry or opening balance that is not fully paid yet, and how much of it is left.
class OpenItem {
  final String partyId;
  final String voucherId;
  final String voucherNo;
  final VoucherType voucherType;
  final DateTime entryDate;

  /// The due date given on the entry, or else the entry date plus the party's credit days.
  final DateTime dueDate;
  final Money amount;
  final Money unpaid;

  const OpenItem({
    required this.partyId,
    required this.voucherId,
    required this.voucherNo,
    required this.voucherType,
    required this.entryDate,
    required this.dueDate,
    required this.amount,
    required this.unpaid,
  });

  int get daysOverdue => DateHelpers.daysOverdue(dueDate);
}
