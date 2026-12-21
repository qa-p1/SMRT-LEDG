import '../constants/accounting_constants.dart';
import 'account.dart';
import 'money.dart';

/// Payment account view (Cash, Bank, UPI, Wallet, Petty Cash) backed directly by
/// a real Asset account in the Chart of Accounts (`accounts` table).
class PaymentAccount {
  final String id;
  final String name;
  final AccountType accountType;
  final String accountNumber;
  final String ifscCode;
  final String upiId;
  final Money overdraftLimit;
  final Money openingBalance;
  final Money currentBalance;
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
    this.overdraftLimit = Money.zero,
    this.openingBalance = Money.zero,
    this.currentBalance = Money.zero,
    this.isDefault = false,
    this.isArchived = false,
    required this.createdAt,
  });

  factory PaymentAccount.fromLedgerAccount(LedgerAccount a) {
    return PaymentAccount(
      id: a.id,
      name: a.name,
      accountType: a.paymentAccountType ?? AccountType.cash,
      accountNumber: a.accountNumber,
      ifscCode: a.ifscCode,
      upiId: a.upiId,
      overdraftLimit: a.overdraftLimit,
      openingBalance: a.openingBalance,
      currentBalance: a.currentBalance,
      isDefault: a.isDefault,
      isArchived: a.isArchived,
      createdAt: a.createdAt,
    );
  }
}
