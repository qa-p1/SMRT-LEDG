import '../constants/accounting_constants.dart';
import 'money.dart';

/// Unified Voucher / Ledger Entry record backed strictly by integer paise and
/// balanced double-entry `journal_lines` (§3.1, §3.2, §3.7).
class LedgerEntry {
  final String id;
  final int entrySeq; // Monotonic sequence independent of device clock (§5 #12)
  final String voucherNo;
  final VoucherType voucherType;
  final String fyLabel;
  final DateTime entryDate;
  final DateTime? dueDate;
  final String? partyId;
  final String? partyName;
  final String? accountId;
  final String? accountName;
  final String? toAccountId;
  final String? toAccountName;
  /// Party/Primary Debit side in paise
  final Money debitAmount;
  /// Party/Primary Credit side in paise
  final Money creditAmount;
  /// Gross voucher amount in paise
  final Money amount;
  final Money taxableAmount;
  final Money cgstAmount;
  final Money sgstAmount;
  final Money igstAmount;
  final Money cessAmount;
  final RateBps gstRate;
  final bool isInterstate;
  final bool gstApplied;
  final PaymentMode paymentMode;
  final String referenceNo;
  final String category;
  final String narration;
  final String? invoiceId;
  final String? branchId;
  final QtyMilli? quantity;
  final String unit;
  final Money? unitRate;
  final int attachmentCount;
  final String status; // 'active' or 'cancelled'
  final int version;
  final String? createdByProfileId;

  /// Project, shop or person the entry counts for, and words to find it by.
  final String? costCentreId;
  final String tags;

  /// "asset:…", "loan:…" or "spread:…" when another part of the app made it and keeps it.
  final String? madeFor;

  /// Its lines were typed one by one.
  final bool hasOwnLines;
  final DateTime? deletedAt;
  final String? deletedBy;
  final String? deleteReason;
  final DateTime createdAt;
  final DateTime updatedAt;

  const LedgerEntry({
    required this.id,
    this.entrySeq = 0,
    required this.voucherNo,
    required this.voucherType,
    this.fyLabel = '',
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
    this.taxableAmount = Money.zero,
    this.cgstAmount = Money.zero,
    this.sgstAmount = Money.zero,
    this.igstAmount = Money.zero,
    this.cessAmount = Money.zero,
    this.gstRate = RateBps.zero,
    this.isInterstate = false,
    this.gstApplied = false,
    this.paymentMode = PaymentMode.cash,
    this.referenceNo = '',
    this.category = 'General',
    this.narration = '',
    this.invoiceId,
    this.branchId,
    this.quantity,
    this.unit = '',
    this.unitRate,
    this.attachmentCount = 0,
    this.status = 'active',
    this.version = 1,
    this.createdByProfileId,
    this.costCentreId,
    this.tags = '',
    this.madeFor,
    this.hasOwnLines = false,
    this.deletedAt,
    this.deletedBy,
    this.deleteReason,
    required this.createdAt,
    required this.updatedAt,
  });

  Money get totalTax => cgstAmount + sgstAmount + igstAmount + cessAmount;
  bool get isDebit => debitAmount.isPositive;
  bool get isCredit => creditAmount.isPositive;
  bool get isDeleted => deletedAt != null;
  bool get isCancelled => status == 'cancelled';
  bool get hasEditHistory => version > 1;
  bool get hasQuantityDetails => quantity != null && quantity!.milli > 0 && unitRate != null;

  factory LedgerEntry.fromRow(Map<String, Object?> row) {
    final amt = Money.paise(((row['amount_paise'] as num?) ?? 0).toInt());
    final dr = Money.paise(((row['debit_paise'] as num?) ?? 0).toInt());
    final cr = Money.paise(((row['credit_paise'] as num?) ?? 0).toInt());
    final q = (row['qty_milli'] as num?)?.toInt();
    final r = (row['rate_paise'] as num?)?.toInt();
    return LedgerEntry(
      id: row['id'] as String,
      entrySeq: ((row['entry_seq'] as num?) ?? 0).toInt(),
      voucherNo: (row['voucher_no'] as String?) ?? '',
      voucherType: VoucherType.fromValue(row['voucher_type'] as String?),
      fyLabel: (row['fy_label'] as String?) ?? '',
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
      debitAmount: dr,
      creditAmount: cr,
      amount: amt,
      taxableAmount: Money.paise(((row['taxable_paise'] as num?) ?? 0).toInt()),
      cgstAmount: Money.paise(((row['cgst_paise'] as num?) ?? 0).toInt()),
      sgstAmount: Money.paise(((row['sgst_paise'] as num?) ?? 0).toInt()),
      igstAmount: Money.paise(((row['igst_paise'] as num?) ?? 0).toInt()),
      cessAmount: Money.paise(((row['cess_paise'] as num?) ?? 0).toInt()),
      gstRate: RateBps(((row['gst_rate_bps'] as num?) ?? 0).toInt()),
      isInterstate: ((row['is_interstate'] as num?)?.toInt() ?? 0) == 1,
      gstApplied: ((row['gst_applied'] as num?)?.toInt() ?? 0) == 1,
      paymentMode: PaymentMode.fromValue(row['payment_mode'] as String?),
      referenceNo: (row['reference_no'] as String?) ?? '',
      category: (row['category'] as String?) ?? 'General',
      narration: (row['narration'] as String?) ?? '',
      invoiceId: row['invoice_id'] as String?,
      branchId: row['branch_id'] as String?,
      quantity: q != null && q > 0 ? QtyMilli(q) : null,
      unit: (row['unit'] as String?) ?? '',
      unitRate: r != null && r > 0 ? Money.paise(r) : null,
      attachmentCount: ((row['attachment_count'] as num?) ?? 0).toInt(),
      status: (row['status'] as String?) ?? 'active',
      version: ((row['version'] as num?) ?? 1).toInt(),
      createdByProfileId: row['created_by_profile_id'] as String?,
      costCentreId: row['cost_centre_id'] as String?,
      tags: (row['tags'] as String?) ?? '',
      madeFor: row['made_for'] as String?,
      hasOwnLines: row['has_own_lines'] == 1,
      deletedAt:
          row['deleted_at'] != null && (row['deleted_at'] as String).isNotEmpty
              ? DateTime.tryParse(row['deleted_at'] as String)
              : null,
      deletedBy: row['deleted_by'] as String?,
      deleteReason: row['delete_reason'] as String?,
      createdAt: DateTime.tryParse((row['created_at'] as String?) ?? '') ??
          DateTime.now(),
      updatedAt: DateTime.tryParse((row['updated_at'] as String?) ?? '') ??
          DateTime.now(),
    );
  }
}

/// Ledger row paired with chronological running balance (computed dynamically from journal_lines).
class RunningLedgerRow {
  final LedgerEntry entry;
  /// Running balance AFTER this entry (>0 = Dr/Receivable, <0 = Cr/Payable).
  final Money runningBalance;

  const RunningLedgerRow({
    required this.entry,
    required this.runningBalance,
  });
}
