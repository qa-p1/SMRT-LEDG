import '../constants/accounting_constants.dart';

class PaymentAccount {
  final String id;
  final String name;
  final AccountType accountType;
  final String accountNumber;
  final String ifscCode;
  final String upiId;
  final double openingBalance;
  final double currentBalance;
  final bool isDefault;
  final bool isArchived;
  final DateTime createdAt;

  const PaymentAccount({
    required this.id,
    required this.name,
    required this.accountType,
    this.accountNumber = '',
    this.ifscCode = '',
    this.upiId = '',
    this.openingBalance = 0,
    this.currentBalance = 0,
    this.isDefault = false,
    this.isArchived = false,
    required this.createdAt,
  });

  PaymentAccount copyWith({
    String? name,
    AccountType? accountType,
    String? accountNumber,
    String? ifscCode,
    String? upiId,
    double? openingBalance,
    double? currentBalance,
    bool? isDefault,
    bool? isArchived,
  }) {
    return PaymentAccount(
      id: id,
      name: name ?? this.name,
      accountType: accountType ?? this.accountType,
      accountNumber: accountNumber ?? this.accountNumber,
      ifscCode: ifscCode ?? this.ifscCode,
      upiId: upiId ?? this.upiId,
      openingBalance: openingBalance ?? this.openingBalance,
      currentBalance: currentBalance ?? this.currentBalance,
      isDefault: isDefault ?? this.isDefault,
      isArchived: isArchived ?? this.isArchived,
      createdAt: createdAt,
    );
  }

  factory PaymentAccount.fromRow(
    Map<String, Object?> row, {
    double? computedBalance,
  }) {
    final opening = ((row['opening_balance'] as num?) ?? 0).toDouble();
    return PaymentAccount(
      id: row['id'] as String,
      name: row['name'] as String,
      accountType: AccountType.fromValue(row['account_type'] as String?),
      accountNumber: (row['account_number'] as String?) ?? '',
      ifscCode: (row['ifsc_code'] as String?) ?? '',
      upiId: (row['upi_id'] as String?) ?? '',
      openingBalance: opening,
      currentBalance: computedBalance ?? opening,
      isDefault: ((row['is_default'] as num?)?.toInt() ?? 0) == 1,
      isArchived: ((row['is_archived'] as num?)?.toInt() ?? 0) == 1,
      createdAt: DateTime.tryParse((row['created_at'] as String?) ?? '') ??
          DateTime.now(),
    );
  }
}
