import '../constants/accounting_constants.dart';
import 'money.dart';

/// Ledger Account inside the editable Indian Chart of Accounts (§3.7).
class LedgerAccount {
  final String id;
  final String code;
  final String name;
  final AccountGroup group;
  final String subGroup;
  final String normalSide; // 'debit' or 'credit'
  final bool isSystem;
  final AccountType? paymentAccountType; // non-null for Cash/Bank/UPI/Wallet/Petty Cash
  final String accountNumber;
  final String ifscCode;
  final String upiId;
  final Money overdraftLimit;
  final Money openingBalance;
  final Money currentBalance; // derived strictly from journal_lines!
  final bool isDefault;
  final bool isArchived;
  final DateTime createdAt;

  const LedgerAccount({
    required this.id,
    required this.code,
    required this.name,
    required this.group,
    required this.subGroup,
    required this.normalSide,
    this.isSystem = false,
    this.paymentAccountType,
    this.accountNumber = '',
    this.ifscCode = '',
    this.upiId = '',
    this.overdraftLimit = Money.zero,
    this.openingBalance = Money.zero,
    this.currentBalance = Money.zero,
    this.isDefault = false,
    this.isArchived = false,
    required this.createdAt,
  });

  bool get isPaymentAccount => paymentAccountType != null;

  factory LedgerAccount.fromRow(
    Map<String, Object?> row, {
    Money? computedBalance,
  }) {
    final patRaw = row['payment_account_type'] as String?;
    return LedgerAccount(
      id: row['id'] as String,
      code: (row['code'] as String?) ?? '',
      name: row['name'] as String,
      group: AccountGroup.fromLabel(row['account_group'] as String?),
      subGroup: (row['sub_group'] as String?) ?? '',
      normalSide: (row['normal_side'] as String?) ?? 'debit',
      isSystem: ((row['is_system'] as num?)?.toInt() ?? 0) == 1,
      paymentAccountType: patRaw != null && patRaw.isNotEmpty
          ? AccountType.fromValue(patRaw)
          : null,
      accountNumber: (row['account_number'] as String?) ?? '',
      ifscCode: (row['ifsc_code'] as String?) ?? '',
      upiId: (row['upi_id'] as String?) ?? '',
      overdraftLimit:
          Money.paise(((row['overdraft_limit_paise'] as num?) ?? 0).toInt()),
      openingBalance:
          Money.paise(((row['opening_balance_paise'] as num?) ?? 0).toInt()),
      currentBalance: computedBalance ?? Money.zero,
      isDefault: ((row['is_default'] as num?)?.toInt() ?? 0) == 1,
      isArchived: ((row['is_archived'] as num?)?.toInt() ?? 0) == 1,
      createdAt: DateTime.tryParse((row['created_at'] as String?) ?? '') ??
          DateTime.now(),
    );
  }
}

/// One balanced posting line in `journal_lines` (§3.7).
class JournalLine {
  final String id;
  final String voucherId;
  final String accountId;
  final String? accountName;
  final String? accountCode;
  final String? partyId;
  final Money debit;
  final Money credit;
  final String narration;

  const JournalLine({
    required this.id,
    required this.voucherId,
    required this.accountId,
    this.accountName,
    this.accountCode,
    this.partyId,
    required this.debit,
    required this.credit,
    this.narration = '',
  });

  factory JournalLine.fromRow(Map<String, Object?> row) {
    return JournalLine(
      id: row['id'] as String,
      voucherId: row['voucher_id'] as String,
      accountId: row['account_id'] as String,
      accountName: row['account_name'] as String?,
      accountCode: row['account_code'] as String?,
      partyId: row['party_id'] as String?,
      debit: Money.paise(((row['debit_paise'] as num?) ?? 0).toInt()),
      credit: Money.paise(((row['credit_paise'] as num?) ?? 0).toInt()),
      narration: (row['narration'] as String?) ?? '',
    );
  }
}
