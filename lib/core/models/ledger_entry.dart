import '../constants/accounting_constants.dart';

class LedgerEntry {
  final String id;
  final String voucherNo;
  final VoucherType voucherType;
  final DateTime entryDate;
  final DateTime? dueDate;
  final String? partyId;
  final String? partyName;
  final String? accountId;
  final String? accountName;
  final String? toAccountId;
  final String? toAccountName;
  /// Debit amount (Party Dr / You Gave / Sale / Cash Out)
  final double debitAmount;
  /// Credit amount (Party Cr / You Got / Purchase / Cash In)
  final double creditAmount;
  /// Gross voucher amount
  final double amount;
  final double taxableAmount;
  final double cgstAmount;
  final double sgstAmount;
  final double igstAmount;
  final double cessAmount;
  final double gstRate;
  final bool isInterstate;
  final bool gstApplied;
  final PaymentMode paymentMode;
  final String referenceNo;
  final String category;
  final String narration;
  final String? invoiceId;
  final DateTime createdAt;
  final DateTime updatedAt;

  const LedgerEntry({
    required this.id,
    required this.voucherNo,
    required this.voucherType,
    required this.entryDate,
    this.dueDate,
    this.partyId,
    this.partyName,
    this.accountId,
    this.accountName,
    this.toAccountId,
    this.toAccountName,
    required this.debitAmount,
    required this.creditAmount,
    required this.amount,
    this.taxableAmount = 0,
    this.cgstAmount = 0,
    this.sgstAmount = 0,
    this.igstAmount = 0,
    this.cessAmount = 0,
    this.gstRate = 0,
    this.isInterstate = false,
    this.gstApplied = false,
    this.paymentMode = PaymentMode.cash,
    this.referenceNo = '',
    this.category = 'General',
    this.narration = '',
    this.invoiceId,
    required this.createdAt,
    required this.updatedAt,
  });

  double get totalTax => cgstAmount + sgstAmount + igstAmount + cessAmount;
  bool get isDebit => debitAmount > 0.004;
  bool get isCredit => creditAmount > 0.004;

  factory LedgerEntry.fromRow(Map<String, Object?> row) {
    return LedgerEntry(
      id: row['id'] as String,
      voucherNo: (row['voucher_no'] as String?) ?? '',
      voucherType: VoucherType.fromValue(row['voucher_type'] as String?),
      entryDate: DateTime.tryParse((row['entry_date'] as String?) ?? '') ??
          DateTime.now(),
      dueDate: row['due_date'] != null && (row['due_date'] as String).isNotEmpty
          ? DateTime.tryParse(row['due_date'] as String)
          : null,
      partyId: row['party_id'] as String?,
      partyName: row['party_name'] as String?,
      accountId: row['account_id'] as String?,
      accountName: row['account_name'] as String?,
      toAccountId: row['to_account_id'] as String?,
      toAccountName: row['to_account_name'] as String?,
      debitAmount: ((row['debit_amount'] as num?) ?? 0).toDouble(),
      creditAmount: ((row['credit_amount'] as num?) ?? 0).toDouble(),
      amount: ((row['amount'] as num?) ?? 0).toDouble(),
      taxableAmount: ((row['taxable_amount'] as num?) ?? 0).toDouble(),
      cgstAmount: ((row['cgst_amount'] as num?) ?? 0).toDouble(),
      sgstAmount: ((row['sgst_amount'] as num?) ?? 0).toDouble(),
      igstAmount: ((row['igst_amount'] as num?) ?? 0).toDouble(),
      cessAmount: ((row['cess_amount'] as num?) ?? 0).toDouble(),
      gstRate: ((row['gst_rate'] as num?) ?? 0).toDouble(),
      isInterstate: ((row['is_interstate'] as num?)?.toInt() ?? 0) == 1,
      gstApplied: ((row['gst_applied'] as num?)?.toInt() ?? 0) == 1,
      paymentMode: PaymentMode.fromValue(row['payment_mode'] as String?),
      referenceNo: (row['reference_no'] as String?) ?? '',
      category: (row['category'] as String?) ?? 'General',
      narration: (row['narration'] as String?) ?? '',
      invoiceId: row['invoice_id'] as String?,
      createdAt: DateTime.tryParse((row['created_at'] as String?) ?? '') ??
          DateTime.now(),
      updatedAt: DateTime.tryParse((row['updated_at'] as String?) ?? '') ??
          DateTime.now(),
    );
  }
}

/// Ledger row paired with chronological running balance for Party Khata statements.
class RunningLedgerRow {
  final LedgerEntry entry;
  /// Running balance AFTER this entry (>0 = Dr/Receivable, <0 = Cr/Payable).
  final double runningBalance;

  const RunningLedgerRow({
    required this.entry,
    required this.runningBalance,
  });
}
