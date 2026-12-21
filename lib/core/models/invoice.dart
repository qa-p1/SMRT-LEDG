import '../constants/accounting_constants.dart';
import '../utils/indian_currency.dart';

class InvoiceLineItem {
  final String id;
  final String itemName;
  final String hsnSac;
  final double quantity;
  final String unit;
  final double unitPrice;
  final double discountPercent;
  final double gstRate;
  final double cessRate;
  final double taxableValue;
  final double cgstAmount;
  final double sgstAmount;
  final double igstAmount;
  final double cessAmount;
  final double lineTotal;

  const InvoiceLineItem({
    required this.id,
    required this.itemName,
    this.hsnSac = '',
    required this.quantity,
    this.unit = 'PCS',
    required this.unitPrice,
    this.discountPercent = 0,
    this.gstRate = 0,
    this.cessRate = 0,
    required this.taxableValue,
    required this.cgstAmount,
    required this.sgstAmount,
    required this.igstAmount,
    required this.cessAmount,
    required this.lineTotal,
  });

  double get totalTax => cgstAmount + sgstAmount + igstAmount + cessAmount;

  /// Precision Indian GST / Non-GST line calculation supporting both
  /// Tax Exclusive and Tax Inclusive pricing, plus Intra-State (CGST+SGST) vs Inter-State (IGST).
  static InvoiceLineItem calculate({
    required String id,
    required String itemName,
    String hsnSac = '',
    required double quantity,
    String unit = 'PCS',
    required double unitPrice,
    double discountPercent = 0,
    required double gstRate,
    double cessRate = 0,
    required bool gstApplied,
    required bool isInterstate,
    required bool isTaxInclusive,
  }) {
    final gross = quantity * unitPrice;
    final afterDiscount = gross * (1 - (discountPercent.clamp(0, 100) / 100));
    final effectiveGst = gstApplied ? gstRate : 0.0;
    final effectiveCess = gstApplied ? cessRate : 0.0;

    double taxable;
    if (gstApplied && isTaxInclusive && (effectiveGst + effectiveCess) > 0) {
      taxable = afterDiscount / (1 + (effectiveGst + effectiveCess) / 100);
    } else {
      taxable = afterDiscount;
    }

    taxable = IndianCurrency.roundMoney(taxable);
    double cgst = 0;
    double sgst = 0;
    double igst = 0;
    double cess = 0;

    if (gstApplied) {
      if (isInterstate) {
        igst = IndianCurrency.roundMoney(taxable * effectiveGst / 100);
      } else {
        cgst = IndianCurrency.roundMoney(taxable * (effectiveGst / 2) / 100);
        sgst = IndianCurrency.roundMoney(taxable * (effectiveGst / 2) / 100);
      }
      if (effectiveCess > 0) {
        cess = IndianCurrency.roundMoney(taxable * effectiveCess / 100);
      }
    }

    final total = IndianCurrency.roundMoney(taxable + cgst + sgst + igst + cess);

    return InvoiceLineItem(
      id: id,
      itemName: itemName,
      hsnSac: hsnSac,
      quantity: quantity,
      unit: unit,
      unitPrice: unitPrice,
      discountPercent: discountPercent,
      gstRate: effectiveGst,
      cessRate: effectiveCess,
      taxableValue: taxable,
      cgstAmount: cgst,
      sgstAmount: sgst,
      igstAmount: igst,
      cessAmount: cess,
      lineTotal: total,
    );
  }

  factory InvoiceLineItem.fromRow(Map<String, Object?> row) {
    return InvoiceLineItem(
      id: row['id'] as String,
      itemName: row['item_name'] as String,
      hsnSac: (row['hsn_sac'] as String?) ?? '',
      quantity: ((row['quantity'] as num?) ?? 1).toDouble(),
      unit: (row['unit'] as String?) ?? 'PCS',
      unitPrice: ((row['unit_price'] as num?) ?? 0).toDouble(),
      discountPercent: ((row['discount_percent'] as num?) ?? 0).toDouble(),
      gstRate: ((row['gst_rate'] as num?) ?? 0).toDouble(),
      cessRate: ((row['cess_rate'] as num?) ?? 0).toDouble(),
      taxableValue: ((row['taxable_value'] as num?) ?? 0).toDouble(),
      cgstAmount: ((row['cgst_amount'] as num?) ?? 0).toDouble(),
      sgstAmount: ((row['sgst_amount'] as num?) ?? 0).toDouble(),
      igstAmount: ((row['igst_amount'] as num?) ?? 0).toDouble(),
      cessAmount: ((row['cess_amount'] as num?) ?? 0).toDouble(),
      lineTotal: ((row['line_total'] as num?) ?? 0).toDouble(),
    );
  }
}

class Invoice {
  final String id;
  final String invoiceNo;
  final VoucherType invoiceType; // saleInvoice or purchaseBill
  final String partyId;
  final String partyName;
  final String partyGstin;
  final DateTime invoiceDate;
  final DateTime? dueDate;
  final String placeOfSupplyCode;
  final bool gstApplied;
  final bool isInterstate;
  final bool isTaxInclusive;
  final double subtotal;
  final double discountAmount;
  final double taxableAmount;
  final double cgstTotal;
  final double sgstTotal;
  final double igstTotal;
  final double cessTotal;
  final double roundOff;
  final double grandTotal;
  final double paidAmount;
  final PaymentMode paymentMode;
  final String? accountId;
  final String notes;
  final String? ledgerEntryId;
  final List<InvoiceLineItem> items;
  final DateTime createdAt;

  const Invoice({
    required this.id,
    required this.invoiceNo,
    required this.invoiceType,
    required this.partyId,
    required this.partyName,
    this.partyGstin = '',
    required this.invoiceDate,
    this.dueDate,
    required this.placeOfSupplyCode,
    required this.gstApplied,
    required this.isInterstate,
    this.isTaxInclusive = false,
    required this.subtotal,
    required this.discountAmount,
    required this.taxableAmount,
    required this.cgstTotal,
    required this.sgstTotal,
    required this.igstTotal,
    required this.cessTotal,
    required this.roundOff,
    required this.grandTotal,
    this.paidAmount = 0,
    this.paymentMode = PaymentMode.credit,
    this.accountId,
    this.notes = '',
    this.ledgerEntryId,
    this.items = const [],
    required this.createdAt,
  });

  double get totalTax => cgstTotal + sgstTotal + igstTotal + cessTotal;
  double get balanceDue => IndianCurrency.roundMoney(grandTotal - paidAmount);
  bool get isSale => invoiceType == VoucherType.saleInvoice;

  factory Invoice.fromRow(
    Map<String, Object?> row, {
    List<InvoiceLineItem> items = const [],
  }) {
    return Invoice(
      id: row['id'] as String,
      invoiceNo: row['invoice_no'] as String,
      invoiceType: VoucherType.fromValue(row['invoice_type'] as String?),
      partyId: row['party_id'] as String,
      partyName: (row['party_name'] as String?) ?? '',
      partyGstin: (row['party_gstin'] as String?) ?? '',
      invoiceDate: DateTime.tryParse((row['invoice_date'] as String?) ?? '') ??
          DateTime.now(),
      dueDate: row['due_date'] != null && (row['due_date'] as String).isNotEmpty
          ? DateTime.tryParse(row['due_date'] as String)
          : null,
      placeOfSupplyCode: (row['place_of_supply_code'] as String?) ?? '27',
      gstApplied: ((row['gst_applied'] as num?)?.toInt() ?? 0) == 1,
      isInterstate: ((row['is_interstate'] as num?)?.toInt() ?? 0) == 1,
      isTaxInclusive: ((row['is_tax_inclusive'] as num?)?.toInt() ?? 0) == 1,
      subtotal: ((row['subtotal'] as num?) ?? 0).toDouble(),
      discountAmount: ((row['discount_amount'] as num?) ?? 0).toDouble(),
      taxableAmount: ((row['taxable_amount'] as num?) ?? 0).toDouble(),
      cgstTotal: ((row['cgst_total'] as num?) ?? 0).toDouble(),
      sgstTotal: ((row['sgst_total'] as num?) ?? 0).toDouble(),
      igstTotal: ((row['igst_total'] as num?) ?? 0).toDouble(),
      cessTotal: ((row['cess_total'] as num?) ?? 0).toDouble(),
      roundOff: ((row['round_off'] as num?) ?? 0).toDouble(),
      grandTotal: ((row['grand_total'] as num?) ?? 0).toDouble(),
      paidAmount: ((row['paid_amount'] as num?) ?? 0).toDouble(),
      paymentMode: PaymentMode.fromValue(row['payment_mode'] as String?),
      accountId: row['account_id'] as String?,
      notes: (row['notes'] as String?) ?? '',
      ledgerEntryId: row['ledger_entry_id'] as String?,
      items: items,
      createdAt: DateTime.tryParse((row['created_at'] as String?) ?? '') ??
          DateTime.now(),
    );
  }
}
