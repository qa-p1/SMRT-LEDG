import 'dart:math';

import '../constants/accounting_constants.dart';
import 'invoice.dart';
import 'money.dart';

/// Who the goods go to, as far as GST is concerned.
enum SupplyKind {
  regular('regular', 'Regular'),
  exportWithTax('export_with_tax', 'Export, IGST paid'),
  exportLut('export_lut', 'Export under LUT, no tax'),
  sezWithTax('sez_with_tax', 'SEZ, IGST paid'),
  sezLut('sez_lut', 'SEZ under LUT, no tax'),
  deemedExport('deemed_export', 'Deemed export');

  final String value;
  final String label;
  const SupplyKind(this.value, this.label);

  static SupplyKind fromValue(String? raw) =>
      values.firstWhere((e) => e.value == raw, orElse: () => regular);

  bool get isExport => this == exportWithTax || this == exportLut;
  bool get isSez => this == sezWithTax || this == sezLut;
  bool get isUnderLut => this == exportLut || this == sezLut;

  /// Exports and SEZ supplies count as interstate wherever the buyer is.
  bool get isAlwaysInterstate => isExport || isSez;
}

/// Why a line carries no GST. The returns list these separately.
enum LineTaxKind {
  taxable('taxable', 'Taxable'),
  nilRated('nil', 'Nil rated (0%)'),
  exempt('exempt', 'Exempt'),
  nonGst('non_gst', 'Outside GST');

  final String value;
  final String label;
  const LineTaxKind(this.value, this.label);

  static LineTaxKind fromValue(String? raw) =>
      values.firstWhere((e) => e.value == raw, orElse: () => taxable);
}

/// Whether the GST on a purchase can be set off against the GST on sales.
enum ItcStatus {
  eligible('eligible', 'Can be claimed'),
  ineligible('ineligible', 'Not claimed'),
  blocked('blocked', 'Blocked by law, section 17(5)');

  final String value;
  final String label;
  const ItcStatus(this.value, this.label);

  static ItcStatus fromValue(String? raw) =>
      values.firstWhere((e) => e.value == raw, orElse: () => eligible);
}

/// One line as the user enters it.
class BillLine {
  final String? itemId;
  final String name;
  final String description;
  final String hsn;
  final QtyMilli quantity;
  final String unit;
  final Money rate;
  final RateBps discountRate;
  final Money discountFlat;
  final RateBps gstRate;
  final RateBps cessRate;

  /// Cess in rupees per unit, as on some goods, on top of [cessRate].
  final Money cessPerUnit;
  final LineTaxKind taxKind;

  /// Freight, packing and the like. Taxed like any line, but not part of the bill discount.
  final bool isCharge;

  /// For items kept by batch or by serial number.
  final String batchNo;
  final DateTime? batchExpiry;
  final List<String> serials;

  const BillLine({
    this.itemId,
    required this.name,
    this.description = '',
    this.hsn = '',
    this.quantity = QtyMilli.one,
    this.unit = 'PCS',
    required this.rate,
    this.discountRate = RateBps.zero,
    this.discountFlat = Money.zero,
    this.gstRate = RateBps.zero,
    this.cessRate = RateBps.zero,
    this.cessPerUnit = Money.zero,
    this.taxKind = LineTaxKind.taxable,
    this.isCharge = false,
    this.batchNo = '',
    this.batchExpiry,
    this.serials = const [],
  });

  const BillLine.charge(this.name, this.rate, {this.gstRate = RateBps.zero, this.hsn = ''})
      : itemId = null,
        description = '',
        quantity = QtyMilli.one,
        unit = '',
        discountRate = RateBps.zero,
        discountFlat = Money.zero,
        cessRate = RateBps.zero,
        cessPerUnit = Money.zero,
        taxKind = LineTaxKind.taxable,
        isCharge = true,
        batchNo = '',
        batchExpiry = null,
        serials = const [];

  factory BillLine.of(InvoiceLineItem i) => BillLine(
        itemId: i.itemId,
        name: i.itemName,
        description: i.description,
        hsn: i.hsnSac,
        quantity: i.quantity,
        unit: i.unit,
        rate: i.unitPrice,
        discountRate: i.discountRate,
        discountFlat: i.discountFlat,
        gstRate: i.gstRate,
        cessRate: i.cessRate,
        cessPerUnit: i.cessPerUnit,
        taxKind: i.taxKind,
        isCharge: i.isCharge,
        batchNo: i.batchNo,
        batchExpiry: i.batchExpiry,
        serials: i.serials,
      );

  BillLine copyWith({
    QtyMilli? quantity,
    Money? rate,
    RateBps? gstRate,
    RateBps? discountRate,
    Money? discountFlat,
    String? batchNo,
    DateTime? batchExpiry,
    List<String>? serials,
  }) =>
      BillLine(
        itemId: itemId,
        name: name,
        description: description,
        hsn: hsn,
        quantity: quantity ?? this.quantity,
        unit: unit,
        rate: rate ?? this.rate,
        discountRate: discountRate ?? this.discountRate,
        discountFlat: discountFlat ?? this.discountFlat,
        gstRate: gstRate ?? this.gstRate,
        cessRate: cessRate,
        cessPerUnit: cessPerUnit,
        taxKind: taxKind,
        isCharge: isCharge,
        batchNo: batchNo ?? this.batchNo,
        batchExpiry: batchExpiry ?? this.batchExpiry,
        serials: serials ?? this.serials,
      );

  /// Quantity × rate, less the line's own discount.
  Money get net {
    final gross = rate.multiplyMilliUnits(quantity.milli);
    final left = gross - gross.multiplyBps(discountRate.bps.clamp(0, 10000)) - discountFlat;
    return left.isNegative ? Money.zero : left;
  }

  Map<String, Object?> toJson() => {
        'itemId': itemId,
        'name': name,
        'description': description,
        'hsn': hsn,
        'qty': quantity.milli,
        'unit': unit,
        'rate': rate.paise,
        'discBps': discountRate.bps,
        'discFlat': discountFlat.paise,
        'gst': gstRate.bps,
        'cess': cessRate.bps,
        'cessPerUnit': cessPerUnit.paise,
        'kind': taxKind.value,
        'charge': isCharge,
        if (batchNo.isNotEmpty) 'batch': batchNo,
        if (batchExpiry != null) 'expiry': batchExpiry!.toIso8601String(),
        if (serials.isNotEmpty) 'serials': serials,
      };

  factory BillLine.fromJson(Map<String, Object?> j) => BillLine(
        itemId: j['itemId'] as String?,
        name: j['name'] as String? ?? '',
        description: j['description'] as String? ?? '',
        hsn: j['hsn'] as String? ?? '',
        quantity: QtyMilli(j['qty'] as int? ?? 1000),
        unit: j['unit'] as String? ?? 'PCS',
        rate: Money.paise(j['rate'] as int? ?? 0),
        discountRate: RateBps(j['discBps'] as int? ?? 0),
        discountFlat: Money.paise(j['discFlat'] as int? ?? 0),
        gstRate: RateBps(j['gst'] as int? ?? 0),
        cessRate: RateBps(j['cess'] as int? ?? 0),
        cessPerUnit: Money.paise(j['cessPerUnit'] as int? ?? 0),
        taxKind: LineTaxKind.fromValue(j['kind'] as String?),
        isCharge: j['charge'] as bool? ?? false,
        batchNo: j['batch'] as String? ?? '',
        batchExpiry: DateTime.tryParse(j['expiry'] as String? ?? ''),
        serials: ((j['serials'] as List?) ?? const []).cast<String>(),
      );
}

/// Everything on a bill (or quote, order, challan, credit note…) before it is saved.
class BillDraft {
  final VoucherType type;
  final String partyId;
  final DateTime date;
  final DateTime? dueDate;

  /// Empty means the party's state, or the business's own state when the party has none.
  final String placeOfSupply;
  final SupplyKind supplyKind;
  final bool isReverseCharge;
  final bool isTaxInclusive;
  final List<BillLine> lines;
  final RateBps discountRate;
  final Money discountFlat;
  final bool roundOff;
  final ItcStatus itc;

  /// The supplier's own number. For our documents the app gives the number.
  final String number;

  /// What this one was made from: the order of a bill, or the bill of a credit note.
  final String? sourceId;

  /// The bill a credit or debit note is about, when that bill is not in this file.
  final String againstNo;
  final DateTime? againstDate;
  final String reason;

  final RateBps tcsRate;
  final RateBps tdsRate;
  final String taxSection;

  final String vehicleNo, lrNo, transporter, ewayBillNo;
  final String irn, ackNo, einvoiceQr;
  final String portCode, shippingBillNo;
  final DateTime? shippingBillDate;
  final String shippingAddress;
  final Map<String, String> customFields;
  final String notes;
  final String? branchId;

  /// "2% off if paid within 10 days", printed on the bill and offered when the payment comes in.
  final RateBps earlyDiscountRate;
  final int earlyDiscountDays;

  /// Where the goods leave from or come to. Null is the usual place.
  final String? godownId;

  /// Made on the counter screen.
  final bool isCounterSale;

  const BillDraft({
    required this.type,
    required this.partyId,
    required this.date,
    this.dueDate,
    this.placeOfSupply = '',
    this.supplyKind = SupplyKind.regular,
    this.isReverseCharge = false,
    this.isTaxInclusive = false,
    required this.lines,
    this.discountRate = RateBps.zero,
    this.discountFlat = Money.zero,
    this.roundOff = true,
    this.itc = ItcStatus.eligible,
    this.number = '',
    this.sourceId,
    this.againstNo = '',
    this.againstDate,
    this.reason = '',
    this.tcsRate = RateBps.zero,
    this.tdsRate = RateBps.zero,
    this.taxSection = '',
    this.vehicleNo = '',
    this.lrNo = '',
    this.transporter = '',
    this.ewayBillNo = '',
    this.irn = '',
    this.ackNo = '',
    this.einvoiceQr = '',
    this.portCode = '',
    this.shippingBillNo = '',
    this.shippingBillDate,
    this.shippingAddress = '',
    this.customFields = const {},
    this.notes = '',
    this.branchId,
    this.earlyDiscountRate = RateBps.zero,
    this.earlyDiscountDays = 0,
    this.godownId,
    this.isCounterSale = false,
  });

  /// A saved bill, ready to be edited, repeated or turned into another document.
  factory BillDraft.of(Invoice i) => BillDraft(
        type: i.invoiceType,
        partyId: i.partyId,
        date: i.invoiceDate,
        dueDate: i.dueDate,
        placeOfSupply: i.placeOfSupplyCode,
        supplyKind: i.supplyKind,
        isReverseCharge: i.isReverseCharge,
        isTaxInclusive: i.isTaxInclusive,
        lines: [
          for (final l in i.items) BillLine.of(l),
          // Bills from before version 4 kept charges outside the lines.
          if (i.extraCharges.isPositive)
            BillLine.charge(
              'Other charges',
              i.extraCharges,
              gstRate: RateBps(
                (i.extraChargesTax.paise * 10000 / i.extraCharges.paise).round(),
              ),
            ),
        ],
        discountRate: i.discountRate,
        discountFlat: i.discountRate.bps > 0 ? Money.zero : i.discountAmount,
        roundOff: !i.roundOff.isZero || i.grandTotal.paise % 100 == 0,
        itc: i.itc,
        number: i.invoiceType == VoucherType.purchaseBill ? i.invoiceNo : '',
        sourceId: i.sourceDocId,
        againstNo: i.againstNo,
        againstDate: i.againstDate,
        reason: i.reason,
        tcsRate: i.tcsRate,
        tdsRate: i.tdsRate,
        taxSection: i.taxSection,
        vehicleNo: i.vehicleNo,
        lrNo: i.lrNo,
        transporter: i.transporterName,
        ewayBillNo: i.ewayBillNo,
        irn: i.irn,
        ackNo: i.ackNo,
        einvoiceQr: i.einvoiceQr,
        portCode: i.portCode,
        shippingBillNo: i.shippingBillNo,
        shippingBillDate: i.shippingBillDate,
        shippingAddress: i.shippingAddress,
        customFields: i.customFields,
        notes: i.notes,
        branchId: i.branchId,
        earlyDiscountRate: i.earlyDiscountRate,
        earlyDiscountDays: i.earlyDiscountDays,
        godownId: i.godownId,
        isCounterSale: i.isCounterSale,
      );

  /// The same goods as another document, dated [on]. What belongs to one paper only (its number, its
  /// e-invoice and e-way bill) is not taken along.
  BillDraft turnInto(
    VoucherType newType, {
    required DateTime on,
    DateTime? due,
    String? source,
    List<BillLine>? newLines,
    String newReason = '',
  }) =>
      BillDraft(
        type: newType,
        partyId: partyId,
        date: on,
        dueDate: due,
        placeOfSupply: placeOfSupply,
        supplyKind: supplyKind,
        isReverseCharge: isReverseCharge,
        isTaxInclusive: isTaxInclusive,
        lines: newLines ?? lines,
        discountRate: discountRate,
        discountFlat: discountFlat,
        roundOff: roundOff,
        itc: itc,
        sourceId: source,
        reason: newReason,
        tcsRate: tcsRate,
        tdsRate: tdsRate,
        taxSection: taxSection,
        shippingAddress: shippingAddress,
        customFields: customFields,
        notes: notes,
        branchId: branchId,
        earlyDiscountRate: earlyDiscountRate,
        earlyDiscountDays: earlyDiscountDays,
        godownId: godownId,
      );

  BillDraft inBranch(String? id) => id == branchId
      ? this
      : BillDraft(
          type: type,
          partyId: partyId,
          date: date,
          dueDate: dueDate,
          placeOfSupply: placeOfSupply,
          supplyKind: supplyKind,
          isReverseCharge: isReverseCharge,
          isTaxInclusive: isTaxInclusive,
          lines: lines,
          discountRate: discountRate,
          discountFlat: discountFlat,
          roundOff: roundOff,
          itc: itc,
          number: number,
          sourceId: sourceId,
          againstNo: againstNo,
          againstDate: againstDate,
          reason: reason,
          tcsRate: tcsRate,
          tdsRate: tdsRate,
          taxSection: taxSection,
          vehicleNo: vehicleNo,
          lrNo: lrNo,
          transporter: transporter,
          ewayBillNo: ewayBillNo,
          irn: irn,
          ackNo: ackNo,
          einvoiceQr: einvoiceQr,
          portCode: portCode,
          shippingBillNo: shippingBillNo,
          shippingBillDate: shippingBillDate,
          shippingAddress: shippingAddress,
          customFields: customFields,
          notes: notes,
          branchId: id,
          earlyDiscountRate: earlyDiscountRate,
          earlyDiscountDays: earlyDiscountDays,
          godownId: godownId,
          isCounterSale: isCounterSale,
        );

  Map<String, Object?> toJson() => {
        'type': type.value,
        'partyId': partyId,
        'pos': placeOfSupply,
        'supply': supplyKind.value,
        'rcm': isReverseCharge,
        'inclusive': isTaxInclusive,
        'lines': [for (final l in lines) l.toJson()],
        'discBps': discountRate.bps,
        'discFlat': discountFlat.paise,
        'roundOff': roundOff,
        'itc': itc.value,
        'tcs': tcsRate.bps,
        'tds': tdsRate.bps,
        'section': taxSection,
        'shipTo': shippingAddress,
        'custom': customFields,
        'notes': notes,
        'branchId': branchId,
        'earlyBps': earlyDiscountRate.bps,
        'earlyDays': earlyDiscountDays,
        if (godownId != null) 'godown': godownId,
      };

  /// What a recurring bill repeats. The dates are given for each new bill.
  factory BillDraft.fromJson(Map<String, Object?> j, {required DateTime date, DateTime? dueDate}) =>
      BillDraft(
        type: VoucherType.fromValue(j['type'] as String?),
        partyId: j['partyId'] as String,
        date: date,
        dueDate: dueDate,
        placeOfSupply: j['pos'] as String? ?? '',
        supplyKind: SupplyKind.fromValue(j['supply'] as String?),
        isReverseCharge: j['rcm'] as bool? ?? false,
        isTaxInclusive: j['inclusive'] as bool? ?? false,
        lines: [
          for (final l in j['lines'] as List) BillLine.fromJson((l as Map).cast<String, Object?>()),
        ],
        discountRate: RateBps(j['discBps'] as int? ?? 0),
        discountFlat: Money.paise(j['discFlat'] as int? ?? 0),
        roundOff: j['roundOff'] as bool? ?? true,
        itc: ItcStatus.fromValue(j['itc'] as String?),
        tcsRate: RateBps(j['tcs'] as int? ?? 0),
        tdsRate: RateBps(j['tds'] as int? ?? 0),
        taxSection: j['section'] as String? ?? '',
        shippingAddress: j['shipTo'] as String? ?? '',
        customFields: ((j['custom'] as Map?) ?? const {}).cast<String, String>(),
        notes: j['notes'] as String? ?? '',
        branchId: j['branchId'] as String?,
        earlyDiscountRate: RateBps(j['earlyBps'] as int? ?? 0),
        earlyDiscountDays: j['earlyDays'] as int? ?? 0,
        godownId: j['godown'] as String?,
      );
}

/// The worked-out amounts of a [BillDraft].
///
/// The one rounding rule (spec §5): every line is worked out on its own and rounded to the paisa;
/// the bill adds up those rounded lines. Only the grand total is rounded to a rupee, and the
/// difference is shown as round-off.
///
/// 1. Line net = quantity × rate − the line's discount.
/// 2. The bill discount is shared over the goods lines in proportion to their net, to the paisa.
///    GST is charged on what is left (section 15(3) of the CGST Act), so the discount lowers the tax.
/// 3. If prices include tax, the taxable value is taken out of the line; otherwise tax is added.
/// 4. Under reverse charge the tax is worked out but not charged: the buyer pays it to the government.
class BillTotals {
  final List<InvoiceLineItem> lines;
  final Money subtotal;
  final Money discount;
  final Money taxable;
  final Money cgst;
  final Money sgst;
  final Money igst;
  final Money cess;
  final Money tcs;
  final Money tds;
  final Money roundOff;
  final Money grandTotal;
  final bool gstApplied;
  final bool isInterstate;

  const BillTotals._({
    required this.lines,
    required this.subtotal,
    required this.discount,
    required this.taxable,
    required this.cgst,
    required this.sgst,
    required this.igst,
    required this.cess,
    required this.tcs,
    required this.tds,
    required this.roundOff,
    required this.grandTotal,
    required this.gstApplied,
    required this.isInterstate,
  });

  Money get tax => cgst + sgst + igst + cess;

  static BillTotals of(BillDraft d, {required bool gstApplied, required bool isInterstate}) {
    final interstate = isInterstate || d.supplyKind.isAlwaysInterstate;
    final inclusive = d.isTaxInclusive && gstApplied && !d.isReverseCharge && !d.supplyKind.isUnderLut;
    final nets = [for (final l in d.lines) l.net];
    final goods = [for (var i = 0; i < nets.length; i++) d.lines[i].isCharge ? Money.zero : nets[i]];
    final goodsTotal = goods.fold(Money.zero, (t, m) => t + m);
    final wanted = d.discountRate.bps > 0
        ? goodsTotal.multiplyBps(d.discountRate.bps.clamp(0, 10000))
        : d.discountFlat;
    final discount = Money.paise(wanted.paise.clamp(0, goodsTotal.paise));
    final shares = share(discount, goods);

    final lines = <InvoiceLineItem>[];
    for (var i = 0; i < d.lines.length; i++) {
      final l = d.lines[i];
      final taxed = gstApplied && l.taxKind == LineTaxKind.taxable;
      final charged = taxed && !d.supplyKind.isUnderLut;
      final gstBps = taxed ? l.gstRate.bps : 0;
      final cessBps = taxed ? l.cessRate.bps : 0;
      final cessFlat =
          charged ? l.cessPerUnit.multiplyMilliUnits(l.quantity.milli) : Money.zero;
      final left = nets[i] - shares[i];
      final taxable = inclusive && charged
          ? (left - cessFlat).extractTaxableFromInclusive(gstBps + cessBps)
          : left;
      var tax = charged
          ? taxable.calculateGst(gstRateBps: gstBps, cessRateBps: cessBps, isInterstate: interstate)
          : GstTaxBreakdown.none;
      if (inclusive && charged) {
        // The price the customer sees must come out exactly, so the tax is what is left of it.
        tax = taxable.splitTax(
          left - taxable - cessFlat,
          gstRateBps: gstBps,
          cessRateBps: cessBps,
          isInterstate: interstate,
        );
      }
      final cess = tax.cess + cessFlat;
      final lineTax = tax.cgst + tax.sgst + tax.igst + cess;
      lines.add(InvoiceLineItem(
        id: '',
        itemId: l.itemId,
        itemName: l.name.trim(),
        description: l.description.trim(),
        hsnSac: l.hsn.trim(),
        quantity: l.quantity,
        unit: l.unit,
        unitPrice: l.rate,
        discountRate: l.discountRate,
        discountFlat: l.discountFlat,
        billDiscount: shares[i],
        gstRate: RateBps(gstBps),
        cessRate: RateBps(cessBps),
        cessPerUnit: taxed ? l.cessPerUnit : Money.zero,
        taxKind: l.taxKind,
        isCharge: l.isCharge,
        batchNo: l.batchNo.trim(),
        batchExpiry: l.batchExpiry,
        serials: l.serials,
        taxableValue: taxable,
        cgstAmount: tax.cgst,
        sgstAmount: tax.sgst,
        igstAmount: tax.igst,
        cessAmount: cess,
        lineTotal: d.isReverseCharge ? taxable : taxable + lineTax,
      ));
    }

    Money sum(Money Function(InvoiceLineItem) of) => lines.fold(Money.zero, (t, l) => t + of(l));
    final taxable = sum((l) => l.taxableValue);
    final beforeTcs = sum((l) => l.lineTotal);
    final tcs = beforeTcs.multiplyBps(d.tcsRate.bps);
    final raw = beforeTcs + tcs;
    final grand = d.roundOff ? raw.roundToRupee() : raw;
    return BillTotals._(
      lines: lines,
      subtotal: nets.fold(Money.zero, (t, m) => t + m),
      discount: discount,
      taxable: taxable,
      cgst: sum((l) => l.cgstAmount),
      sgst: sum((l) => l.sgstAmount),
      igst: sum((l) => l.igstAmount),
      cess: sum((l) => l.cessAmount),
      tcs: tcs,
      // TDS is worked out on the value without GST (CBDT Circular 23/2017).
      tds: taxable.multiplyBps(d.tdsRate.bps),
      roundOff: grand - raw,
      grandTotal: grand,
      gstApplied: gstApplied,
      isInterstate: interstate,
    );
  }

  /// Shares [total] in proportion to [weights] so that the parts add up to it exactly.
  static List<Money> share(Money total, List<Money> weights) {
    final sum = weights.fold(BigInt.zero, (t, w) => t + BigInt.from(w.paise));
    if (total.isZero || sum == BigInt.zero) return List.filled(weights.length, Money.zero);
    final parts = <int>[];
    final rests = <(BigInt, int)>[];
    for (var i = 0; i < weights.length; i++) {
      final exact = BigInt.from(total.paise) * BigInt.from(weights[i].paise);
      parts.add((exact ~/ sum).toInt());
      rests.add((exact % sum, i));
    }
    rests.sort((a, b) => b.$1 != a.$1 ? b.$1.compareTo(a.$1) : a.$2.compareTo(b.$2));
    final missing = total.paise - parts.fold(0, (t, p) => t + p);
    for (var k = 0; k < min(missing, rests.length); k++) {
      parts[rests[k].$2]++;
    }
    return [for (final p in parts) Money.paise(p)];
  }
}
