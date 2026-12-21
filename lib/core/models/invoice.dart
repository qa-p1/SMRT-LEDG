import '../constants/accounting_constants.dart';
import 'money.dart';

/// Itemized Invoice / Bill line computed with exact integer paise, milli-units, and bps rates (§3.1).
///
/// Per-Line GST Rule:
/// 1. `gross = unitPrice.multiplyMilliUnits(quantityMilli)`
/// 2. `afterDiscount = gross - gross.multiplyBps(discountBps) - discountFlat` (clamped >= 0)
/// 3. If GST applied & tax inclusive: `taxable = afterDiscount.extractTaxableFromInclusive(gstRateBps + cessRateBps)`
///    Else: `taxable = afterDiscount`
/// 4. `gst = taxable.calculateGst(gstRateBps, cessRateBps, isInterstate)`
///    Guarantees `cgst + sgst == totalGst` to the exact paisa on intra-state supplies.
/// 5. `lineTotal = taxable + gst.totalTax`
class InvoiceLineItem {
  final String id;
  final String? itemId;
  final String itemName;
  final String hsnSac;
  final QtyMilli quantity;
  final String unit;
  final Money unitPrice;
  final RateBps discountRate;
  final Money discountFlat;
  final RateBps gstRate;
  final RateBps cessRate;
  final Money taxableValue;
  final Money cgstAmount;
  final Money sgstAmount;
  final Money igstAmount;
  final Money cessAmount;
  final Money lineTotal;

  const InvoiceLineItem({
    required this.id,
    this.itemId,
    required this.itemName,
    this.hsnSac = '',
    required this.quantity,
    this.unit = 'PCS',
    required this.unitPrice,
    this.discountRate = RateBps.zero,
    this.discountFlat = Money.zero,
    this.gstRate = RateBps.zero,
    this.cessRate = RateBps.zero,
    required this.taxableValue,
    required this.cgstAmount,
    required this.sgstAmount,
    required this.igstAmount,
    required this.cessAmount,
    required this.lineTotal,
  });

  Money get totalTax => cgstAmount + sgstAmount + igstAmount + cessAmount;

  static InvoiceLineItem calculate({
    required String id,
    String? itemId,
    required String itemName,
    String hsnSac = '',
    required QtyMilli quantity,
    String unit = 'PCS',
    required Money unitPrice,
    RateBps discountRate = RateBps.zero,
    Money discountFlat = Money.zero,
    required RateBps gstRate,
    RateBps cessRate = RateBps.zero,
    required bool gstApplied,
    required bool isInterstate,
    required bool isTaxInclusive,
  }) {
    final gross = unitPrice.multiplyMilliUnits(quantity.milli);
    final pctDiscount = gross.multiplyBps(discountRate.bps.clamp(0, 10000));
    final netAfterDiscPaise = (gross.paise - pctDiscount.paise - discountFlat.paise);
    final afterDiscount = Money.paise(netAfterDiscPaise < 0 ? 0 : netAfterDiscPaise);

    final effGstBps = gstApplied ? gstRate.bps : 0;
    final effCessBps = gstApplied ? cessRate.bps : 0;

    final Money taxable;
    if (gstApplied && isTaxInclusive && (effGstBps + effCessBps) > 0) {
      taxable = afterDiscount.extractTaxableFromInclusive(effGstBps + effCessBps);
    } else {
      taxable = afterDiscount;
    }

    final breakdown = gstApplied
        ? taxable.calculateGst(
            gstRateBps: effGstBps,
            cessRateBps: effCessBps,
            isInterstate: isInterstate,
          )
        : const GstTaxBreakdown(
            cgst: Money.zero,
            sgst: Money.zero,
            igst: Money.zero,
            cess: Money.zero,
          );

    final total = taxable + breakdown.totalTax;

    return InvoiceLineItem(
      id: id,
      itemId: itemId,
      itemName: itemName,
      hsnSac: hsnSac,
      quantity: quantity,
      unit: unit,
      unitPrice: unitPrice,
      discountRate: discountRate,
      discountFlat: discountFlat,
      gstRate: RateBps(effGstBps),
      cessRate: RateBps(effCessBps),
      taxableValue: taxable,
      cgstAmount: breakdown.cgst,
      sgstAmount: breakdown.sgst,
      igstAmount: breakdown.igst,
      cessAmount: breakdown.cess,
      lineTotal: total,
    );
  }

  factory InvoiceLineItem.fromRow(Map<String, Object?> row) {
    return InvoiceLineItem(
      id: row['id'] as String,
      itemId: row['item_id'] as String?,
      itemName: row['item_name'] as String,
      hsnSac: (row['hsn_sac'] as String?) ?? '',
      quantity: QtyMilli(((row['quantity_milli'] as num?) ?? 1000).toInt()),
      unit: (row['unit'] as String?) ?? 'PCS',
      unitPrice: Money.paise(((row['unit_price_paise'] as num?) ?? 0).toInt()),
      discountRate: RateBps(((row['discount_bps'] as num?) ?? 0).toInt()),
      discountFlat:
          Money.paise(((row['discount_flat_paise'] as num?) ?? 0).toInt()),
      gstRate: RateBps(((row['gst_rate_bps'] as num?) ?? 0).toInt()),
      cessRate: RateBps(((row['cess_rate_bps'] as num?) ?? 0).toInt()),
      taxableValue: Money.paise(((row['taxable_paise'] as num?) ?? 0).toInt()),
      cgstAmount: Money.paise(((row['cgst_paise'] as num?) ?? 0).toInt()),
      sgstAmount: Money.paise(((row['sgst_paise'] as num?) ?? 0).toInt()),
      igstAmount: Money.paise(((row['igst_paise'] as num?) ?? 0).toInt()),
      cessAmount: Money.paise(((row['cess_paise'] as num?) ?? 0).toInt()),
      lineTotal: Money.paise(((row['line_total_paise'] as num?) ?? 0).toInt()),
    );
  }
}

class Invoice {
  final String id;
  final String invoiceNo;
  final VoucherType invoiceType;
  final InvoiceStatus status;
  final String? sourceDocId;
  final String partyId;
  final String partyName;
  final String partyGstin;
  final DateTime invoiceDate;
  final DateTime? dueDate;
  final String fyLabel;
  final String placeOfSupplyCode;
  final bool gstApplied;
  final bool isInterstate;
  final bool isUnionTerritory;
  final bool isReverseCharge;
  final bool isComposition;
  final bool isExportLut;
  final bool isTaxInclusive;
  final Money subtotal;
  final Money discountAmount;
  final Money extraCharges;
  final Money extraChargesTax;
  final Money taxableAmount;
  final Money cgstTotal;
  final Money sgstTotal;
  final Money igstTotal;
  final Money cessTotal;
  final Money roundOff;
  final Money grandTotal;
  final Money paidAmount;
  final PaymentMode paymentMode;
  final String? accountId;
  final String irn;
  final String ackNo;
  final String ewayBillNo;
  final String einvoiceQr;
  final String vehicleNo;
  final String lrNo;
  final String transporterName;
  final Money tdsAmount;
  final Money tcsAmount;
  final String notes;
  final String? ledgerEntryId;
  final int version;
  final DateTime? deletedAt;
  final String? cancelReason;
  final List<InvoiceLineItem> items;
  final DateTime createdAt;

  const Invoice({
    required this.id,
    required this.invoiceNo,
    required this.invoiceType,
    this.status = InvoiceStatus.sent,
    this.sourceDocId,
    required this.partyId,
    required this.partyName,
    this.partyGstin = '',
    required this.invoiceDate,
    this.dueDate,
    this.fyLabel = '',
    required this.placeOfSupplyCode,
    required this.gstApplied,
    required this.isInterstate,
    this.isUnionTerritory = false,
    this.isReverseCharge = false,
    this.isComposition = false,
    this.isExportLut = false,
    this.isTaxInclusive = false,
    required this.subtotal,
    required this.discountAmount,
    this.extraCharges = Money.zero,
    this.extraChargesTax = Money.zero,
    required this.taxableAmount,
    required this.cgstTotal,
    required this.sgstTotal,
    required this.igstTotal,
    required this.cessTotal,
    required this.roundOff,
    required this.grandTotal,
    this.paidAmount = Money.zero,
    this.paymentMode = PaymentMode.credit,
    this.accountId,
    this.irn = '',
    this.ackNo = '',
    this.ewayBillNo = '',
    this.einvoiceQr = '',
    this.vehicleNo = '',
    this.lrNo = '',
    this.transporterName = '',
    this.tdsAmount = Money.zero,
    this.tcsAmount = Money.zero,
    this.notes = '',
    this.ledgerEntryId,
    this.version = 1,
    this.deletedAt,
    this.cancelReason,
    this.items = const [],
    required this.createdAt,
  });

  Money get totalTax => cgstTotal + sgstTotal + igstTotal + cessTotal;
  Money get balanceDue => grandTotal - paidAmount;
  bool get isSale =>
      invoiceType == VoucherType.saleInvoice ||
      invoiceType == VoucherType.estimate ||
      invoiceType == VoucherType.proforma ||
      invoiceType == VoucherType.salesOrder ||
      invoiceType == VoucherType.deliveryChallan;
  bool get isCancelled => status == InvoiceStatus.cancelled;

  factory Invoice.fromRow(
    Map<String, Object?> row, {
    List<InvoiceLineItem> items = const [],
  }) {
    return Invoice(
      id: row['id'] as String,
      invoiceNo: row['invoice_no'] as String,
      invoiceType: VoucherType.fromValue(row['doc_type'] as String?),
      status: InvoiceStatus.fromValue(row['status'] as String?),
      sourceDocId: row['source_doc_id'] as String?,
      partyId: row['party_id'] as String,
      partyName: (row['party_name'] as String?) ?? '',
      partyGstin: (row['party_gstin'] as String?) ?? '',
      invoiceDate: DateTime.tryParse((row['invoice_date'] as String?) ?? '') ??
          DateTime.now(),
      dueDate: row['due_date'] != null && (row['due_date'] as String).isNotEmpty
          ? DateTime.tryParse(row['due_date'] as String)
          : null,
      fyLabel: (row['fy_label'] as String?) ?? '',
      placeOfSupplyCode: (row['place_of_supply_code'] as String?) ?? '',
      gstApplied: ((row['gst_applied'] as num?)?.toInt() ?? 0) == 1,
      isInterstate: ((row['is_interstate'] as num?)?.toInt() ?? 0) == 1,
      isUnionTerritory: ((row['is_union_territory'] as num?)?.toInt() ?? 0) == 1,
      isReverseCharge: ((row['is_reverse_charge'] as num?)?.toInt() ?? 0) == 1,
      isComposition: ((row['is_composition'] as num?)?.toInt() ?? 0) == 1,
      isExportLut: ((row['is_export_lut'] as num?)?.toInt() ?? 0) == 1,
      isTaxInclusive: ((row['is_tax_inclusive'] as num?)?.toInt() ?? 0) == 1,
      subtotal: Money.paise(((row['subtotal_paise'] as num?) ?? 0).toInt()),
      discountAmount:
          Money.paise(((row['discount_paise'] as num?) ?? 0).toInt()),
      extraCharges:
          Money.paise(((row['extra_charges_paise'] as num?) ?? 0).toInt()),
      extraChargesTax:
          Money.paise(((row['extra_charges_tax_paise'] as num?) ?? 0).toInt()),
      taxableAmount: Money.paise(((row['taxable_paise'] as num?) ?? 0).toInt()),
      cgstTotal: Money.paise(((row['cgst_paise'] as num?) ?? 0).toInt()),
      sgstTotal: Money.paise(((row['sgst_paise'] as num?) ?? 0).toInt()),
      igstTotal: Money.paise(((row['igst_paise'] as num?) ?? 0).toInt()),
      cessTotal: Money.paise(((row['cess_paise'] as num?) ?? 0).toInt()),
      roundOff: Money.paise(((row['round_off_paise'] as num?) ?? 0).toInt()),
      grandTotal: Money.paise(((row['grand_total_paise'] as num?) ?? 0).toInt()),
      paidAmount: Money.paise(((row['paid_paise'] as num?) ?? 0).toInt()),
      paymentMode: PaymentMode.fromValue(row['payment_mode'] as String?),
      accountId: row['account_id'] as String?,
      irn: (row['irn'] as String?) ?? '',
      ackNo: (row['ack_no'] as String?) ?? '',
      ewayBillNo: (row['eway_bill_no'] as String?) ?? '',
      einvoiceQr: (row['einvoice_qr'] as String?) ?? '',
      vehicleNo: (row['vehicle_no'] as String?) ?? '',
      lrNo: (row['lr_no'] as String?) ?? '',
      transporterName: (row['transporter_name'] as String?) ?? '',
      tdsAmount: Money.paise(((row['tds_paise'] as num?) ?? 0).toInt()),
      tcsAmount: Money.paise(((row['tcs_paise'] as num?) ?? 0).toInt()),
      notes: (row['notes'] as String?) ?? '',
      ledgerEntryId: row['ledger_entry_id'] as String?,
      version: ((row['version'] as num?) ?? 1).toInt(),
      deletedAt:
          row['deleted_at'] != null && (row['deleted_at'] as String).isNotEmpty
              ? DateTime.tryParse(row['deleted_at'] as String)
              : null,
      cancelReason: row['cancel_reason'] as String?,
      items: items,
      createdAt: DateTime.tryParse((row['created_at'] as String?) ?? '') ??
          DateTime.now(),
    );
  }
}
