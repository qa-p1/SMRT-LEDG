import 'dart:convert';
import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../constants/accounting_constants.dart';
import '../constants/indian_states.dart';
import '../models/bill_draft.dart';
import '../models/bill_settings.dart';
import '../models/business_profile.dart';
import '../models/invoice.dart';
import '../models/ledger_entry.dart';
import '../models/money.dart';
import '../models/party.dart';
import '../utils/date_helpers.dart';
import 'pdf_export_service.dart';

/// Opens a UPI app with the amount filled in.
String upiLink(BusinessProfile b, {required Money amount, required String note}) =>
    'upi://pay?pa=${Uri.encodeComponent(b.upiId)}&pn=${Uri.encodeComponent(b.businessName)}'
    '&am=${amount.toInputString()}&cu=INR&tn=${Uri.encodeComponent(note)}';

/// What a document is called on paper (rules 46, 46A, 49 and 53 of the CGST Rules).
String billTitle(Invoice d) {
  final untaxed = d.items.where((l) => l.taxKind != LineTaxKind.taxable).length;
  final title = switch (d.invoiceType) {
    VoucherType.saleInvoice when d.isComposition => 'BILL OF SUPPLY',
    VoucherType.saleInvoice when !d.gstApplied => 'INVOICE',
    VoucherType.saleInvoice when d.items.isNotEmpty && untaxed == d.items.length => 'BILL OF SUPPLY',
    VoucherType.saleInvoice when untaxed > 0 && d.partyGstin.isEmpty => 'INVOICE-CUM-BILL OF SUPPLY',
    VoucherType.saleInvoice => 'TAX INVOICE',
    VoucherType.salesReturn => 'CREDIT NOTE (GOODS RETURNED)',
    VoucherType.purchaseReturn => 'DEBIT NOTE (GOODS RETURNED)',
    VoucherType.saleDebitNote => 'DEBIT NOTE',
    VoucherType.estimate => 'QUOTATION',
    _ => d.invoiceType.label.toUpperCase(),
  };
  if (d.isCancelled) return '$title, CANCELLED';
  return d.isDraft ? '$title, DRAFT' : title;
}

/// Sentences the law wants on some bills.
List<String> billStatements(Invoice d, BillSettings s) => [
      if (d.isComposition && d.invoiceType == VoucherType.saleInvoice)
        'Composition taxable person, not eligible to collect tax on supplies',
      if (d.isReverseCharge && d.isSale) 'Tax is payable by the buyer on reverse charge',
      if (d.isSale)
        ?switch (d.supplyKind) {
          SupplyKind.exportWithTax => 'SUPPLY MEANT FOR EXPORT ON PAYMENT OF INTEGRATED TAX',
          SupplyKind.exportLut =>
            'SUPPLY MEANT FOR EXPORT UNDER BOND OR LETTER OF UNDERTAKING WITHOUT PAYMENT OF INTEGRATED TAX'
                '${s.lutNumber.isEmpty ? '' : ' (LUT ${s.lutNumber})'}',
          SupplyKind.sezWithTax =>
            'SUPPLY TO SEZ UNIT OR SEZ DEVELOPER FOR AUTHORISED OPERATIONS ON PAYMENT OF INTEGRATED TAX',
          SupplyKind.sezLut =>
            'SUPPLY TO SEZ UNIT OR SEZ DEVELOPER FOR AUTHORISED OPERATIONS UNDER BOND OR LETTER OF '
                'UNDERTAKING WITHOUT PAYMENT OF INTEGRATED TAX${s.lutNumber.isEmpty ? '' : ' (LUT ${s.lutNumber})'}',
          _ => null,
        },
    ];

/// The small facts next to the address: only those that are filled in.
List<(String, String)> billFacts(Invoice d, {String? against}) {
  String day(DateTime v) => DateHelpers.shortDate.format(v);
  final pos = findIndianStateByCode(d.placeOfSupplyCode);
  return [
    if (d.gstApplied && d.isSale)
      ('Place of supply', d.supplyKind.isExport ? 'Outside India' : pos?.displayLabel ?? d.placeOfSupplyCode),
    if (d.gstApplied && d.isReverseCharge) ('Reverse charge', 'Yes'),
    if (against != null || d.againstNo.isNotEmpty)
      (
        d.invoiceType.isReturnOrNote || d.invoiceType == VoucherType.saleDebitNote ? 'Against bill' : 'Made from',
        against ?? [d.againstNo, if (d.againstDate != null) day(d.againstDate!)].join(', '),
      ),
    if (d.reason.isNotEmpty) ('Reason', d.reason),
    for (final e in d.customFields.entries) (e.key, e.value),
    if (d.vehicleNo.isNotEmpty) ('Vehicle no.', d.vehicleNo),
    if (d.lrNo.isNotEmpty) ('LR no.', d.lrNo),
    if (d.transporterName.isNotEmpty) ('Transporter', d.transporterName),
    if (d.ewayBillNo.isNotEmpty) ('E-way bill', d.ewayBillNo),
    if (d.portCode.isNotEmpty) ('Port code', d.portCode),
    if (d.shippingBillNo.isNotEmpty)
      ('Shipping bill', [d.shippingBillNo, if (d.shippingBillDate != null) day(d.shippingBillDate!)].join(', ')),
    if (d.earlyDiscountRate.bps > 0)
      ('Early payment', '${d.earlyDiscountRate.format()} off if paid within ${d.earlyDiscountDays} days'),
  ];
}

/// Everything one document needs to be printed.
class BillPrintData {
  final BusinessProfile business;
  final BillSettings settings;
  final Invoice bill;
  final Party? party;

  /// The bill or order this one was made from, as text.
  final String? against;

  /// What the party owes in all, when it should be printed.
  final Money? partyBalance;
  final String? branchAddress;

  /// The person's own fields of the party that belong on paper, as "Name: value".
  final List<String> partyFields;

  const BillPrintData({
    required this.business,
    required this.settings,
    required this.bill,
    this.party,
    this.against,
    this.partyBalance,
    this.branchAddress,
    this.partyFields = const [],
  });
}

/// A payment, for its receipt.
class ReceiptPrintData {
  final BusinessProfile business;
  final BillSettings settings;
  final LedgerEntry entry;
  final Party? party;
  final List<(String billNo, Money amount)> bills;
  final Money? partyBalance;

  const ReceiptPrintData({
    required this.business,
    required this.settings,
    required this.entry,
    this.party,
    this.bills = const [],
    this.partyBalance,
  });
}

/// Bills and receipts on A4, A5, letterhead and receipt-printer rolls.
class BillPdf {
  static final _teal = PdfColor.fromHex('#0F3D3E');
  static final _muted = PdfColor.fromHex('#5A6562');
  static final _line = PdfColor.fromHex('#DCDAD0');
  static final _tint = PdfColor.fromHex('#F6F5F1');
  static const _mm = PdfPageFormat.mm;

  static PdfPageFormat formatOf(BillPaper paper) => switch (paper) {
        BillPaper.a5 => PdfPageFormat.a5,
        BillPaper.thermal80 => const PdfPageFormat(80 * _mm, double.infinity, marginAll: 4 * _mm),
        BillPaper.thermal58 =>
          const PdfPageFormat(58 * _mm, double.infinity, marginAll: 4 * _mm),
        _ => PdfPageFormat.a4,
      };

  static Future<Uint8List> bill(BillPrintData d) async {
    final pdf = pw.Document(
      theme: await PdfExportService.theme(),
      title: d.bill.invoiceNo,
      author: d.business.businessName,
      creator: 'SMRT Ledger',
    );
    final paper = d.settings.paper;
    if (paper.isThermal) {
      pdf.addPage(pw.Page(
        pageFormat: formatOf(paper),
        build: (_) => _Slip(d.business, narrow: paper == BillPaper.thermal58).bill(d),
      ));
      return pdf.save();
    }
    final withCopies = d.bill.invoiceType == VoucherType.saleInvoice && !d.bill.isDraft;
    final copies = !withCopies || d.settings.copies < 2
        ? const ['']
        : d.settings.copies == 2
            ? const ['Original for recipient', 'Duplicate for supplier']
            : const ['Original for recipient', 'Duplicate for transporter', 'Triplicate for supplier'];
    for (final copy in copies) {
      _Sheet(d.business, d.settings).addBill(pdf, d, copy);
    }
    return pdf.save();
  }

  static Future<Uint8List> receipt(ReceiptPrintData d) async {
    final pdf = pw.Document(
      theme: await PdfExportService.theme(),
      title: d.entry.voucherNo,
      author: d.business.businessName,
      creator: 'SMRT Ledger',
    );
    final paper = d.settings.paper;
    if (paper.isThermal) {
      pdf.addPage(pw.Page(
        pageFormat: formatOf(paper),
        build: (_) => _Slip(d.business, narrow: paper == BillPaper.thermal58).receipt(d),
      ));
    } else {
      _Sheet(d.business, d.settings).addReceipt(pdf, d);
    }
    return pdf.save();
  }

  static pw.Widget qr(String data, double size) => pw.BarcodeWidget(
        barcode: pw.Barcode.qrCode(errorCorrectLevel: pw.BarcodeQRCorrectionLevel.medium),
        data: data,
        width: size,
        height: size,
        drawText: false,
      );

  static pw.MemoryImage? picture(String base64) {
    if (base64.isEmpty) return null;
    try {
      return pw.MemoryImage(base64Decode(base64));
    } catch (_) {
      return null; // A damaged picture must not stop a bill from being printed.
    }
  }

  /// UPI pays rupees, so a bill in another currency has no UPI code.
  static bool paysByUpi(BusinessProfile b, BillSettings s, Invoice i) =>
      s.showUpiQr &&
      b.upiId.isNotEmpty &&
      b.currencySymbol == '₹' &&
      i.isSale &&
      !i.isCancelled &&
      !i.invoiceType.isReturnOrNote &&
      i.invoiceType != VoucherType.deliveryChallan &&
      i.balanceDue.isPositive;
}

String Function(Money) _money(BusinessProfile b) =>
    (v) => v.format(symbol: b.currencySymbol, indianGrouping: b.indianNumbering);

/// Amounts inside a table, where the currency sign would only repeat.
String Function(Money) _plain(BusinessProfile b) =>
    (v) => v.format(symbol: '', indianGrouping: b.indianNumbering).trim();

/// A4, A5 and letterhead.
class _Sheet {
  final BusinessProfile b;
  final BillSettings s;
  _Sheet(this.b, this.s);

  bool get _small => s.paper == BillPaper.a5;
  bool get _letterhead => s.paper == BillPaper.letterhead;
  double _pt(double v) => _small ? v * 0.82 : v;
  pw.TextStyle _text(double size, {bool bold = false, PdfColor? color}) => pw.TextStyle(
        fontSize: _pt(size),
        fontWeight: bold ? pw.FontWeight.bold : null,
        color: color,
      );

  pw.PageTheme _page({String watermark = ''}) => pw.PageTheme(
        pageFormat: BillPdf.formatOf(s.paper),
        margin: _letterhead
            ? pw.EdgeInsets.fromLTRB(
                28, s.letterheadTopMm * BillPdf._mm, 28, s.letterheadBottomMm * BillPdf._mm)
            : pw.EdgeInsets.all(_small ? 18 : 28),
        buildForeground: watermark.isEmpty
            ? null
            : (_) => pw.Center(
                  child: pw.Transform.rotate(
                    angle: 0.7,
                    child: pw.Opacity(
                      opacity: 0.12,
                      child: pw.Text(
                        watermark,
                        softWrap: false,
                        style: pw.TextStyle(fontSize: _pt(72), fontWeight: pw.FontWeight.bold),
                      ),
                    ),
                  ),
                ),
      );

  pw.Widget _header(String title, String number, DateTime date, {DateTime? due, String copy = '', bool gst = false, String? address}) {
    final logo = s.showLogo ? BillPdf.picture(b.logoBase64) : null;
    final ink = _letterhead ? PdfColors.black : PdfColors.white;
    final soft = _letterhead ? BillPdf._muted : PdfColors.grey200;
    final where = address ?? [b.address, b.city, b.stateName].where((e) => e.isNotEmpty).join(', ');
    final about = pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.end,
      children: [
        pw.Text(title, textAlign: pw.TextAlign.right, style: _text(13, bold: true, color: ink)),
        pw.SizedBox(height: 3),
        pw.Text(number, style: _text(10, bold: true, color: _letterhead ? BillPdf._teal : PdfColors.amber200)),
        pw.Text('Date: ${DateHelpers.shortDate.format(date)}', style: _text(8.5, color: soft)),
        if (due != null) pw.Text('Due: ${DateHelpers.shortDate.format(due)}', style: _text(8.5, color: soft)),
        if (copy.isNotEmpty) pw.Text(copy, style: _text(7.5, color: soft)),
      ],
    );
    if (_letterhead) {
      return pw.Container(
        padding: const pw.EdgeInsets.only(bottom: 8),
        decoration: pw.BoxDecoration(border: pw.Border(bottom: pw.BorderSide(color: BillPdf._line))),
        child: pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Text(gst && b.gstin.isNotEmpty ? 'GSTIN: ${b.gstin}' : '', style: _text(9, bold: true)),
            about,
          ],
        ),
      );
    }
    return pw.Container(
      padding: pw.EdgeInsets.all(_pt(16)),
      decoration: pw.BoxDecoration(color: BillPdf._teal, borderRadius: pw.BorderRadius.circular(8)),
      child: pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          if (logo != null) ...[
            pw.Container(
              width: _pt(52),
              height: _pt(52),
              padding: const pw.EdgeInsets.all(3),
              decoration: pw.BoxDecoration(color: PdfColors.white, borderRadius: pw.BorderRadius.circular(5)),
              child: pw.Image(logo, fit: pw.BoxFit.contain),
            ),
            pw.SizedBox(width: _pt(12)),
          ],
          pw.Expanded(
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Text(b.businessName, style: _text(16, bold: true, color: ink)),
                if (where.isNotEmpty) pw.Text(where, style: _text(8.5, color: soft)),
                if (gst && b.gstin.isNotEmpty) pw.Text('GSTIN: ${b.gstin}', style: _text(9, bold: true, color: soft)),
                pw.Text(
                  [
                    if (b.phone.isNotEmpty) 'Ph: ${b.phone}',
                    if (b.email.isNotEmpty) b.email,
                    if (gst && b.pan.isNotEmpty) 'PAN: ${b.pan}',
                    if (b.udyamNo.isNotEmpty) b.udyamNo,
                  ].join('   '),
                  style: _text(8, color: soft),
                ),
              ],
            ),
          ),
          pw.SizedBox(width: 10),
          pw.ConstrainedBox(constraints: pw.BoxConstraints(maxWidth: _pt(190)), child: about),
        ],
      ),
    );
  }

  pw.Widget _box(String title, List<pw.Widget> children, {bool tint = true}) => pw.Container(
        padding: pw.EdgeInsets.all(_pt(9)),
        decoration: pw.BoxDecoration(
          color: tint ? BillPdf._tint : null,
          borderRadius: pw.BorderRadius.circular(6),
          border: pw.Border.all(color: BillPdf._line, width: 0.6),
        ),
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Text(title, style: _text(7.5, bold: true, color: BillPdf._muted)),
            pw.SizedBox(height: 2),
            ...children,
          ],
        ),
      );

  pw.Widget _signature() {
    final sign = s.showSignature ? BillPdf.picture(b.signatureBase64) : null;
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.end,
      children: [
        pw.Text('For ${b.businessName}', style: _text(8.5, bold: true)),
        pw.SizedBox(
          height: _pt(38),
          child: sign == null ? null : pw.Image(sign, fit: pw.BoxFit.contain, alignment: pw.Alignment.centerRight),
        ),
        pw.Text('Authorised signatory', style: _text(8, color: BillPdf._muted)),
      ],
    );
  }

  pw.Widget _total(String label, String value, {bool bold = false}) => pw.Padding(
        padding: const pw.EdgeInsets.symmetric(vertical: 1.6),
        child: pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Text(label, style: _text(bold ? 10.5 : 9, bold: bold, color: bold ? BillPdf._teal : null)),
            pw.SizedBox(width: 8),
            pw.Text(value, style: _text(bold ? 10.5 : 9, bold: bold, color: bold ? BillPdf._teal : null)),
          ],
        ),
      );

  void addBill(pw.Document pdf, BillPrintData d, String copy) {
    final i = d.bill;
    final fmt = _money(b);
    final plain = _plain(b);
    final gst = i.gstApplied;
    final party = d.party;
    final hasHsn = i.items.any((l) => l.hsnSac.isNotEmpty);
    final hasDiscount = i.items.any((l) => l.discountRate.bps > 0 || l.discountFlat.isPositive);
    final facts = billFacts(i, against: d.against);
    final statements = billStatements(i, s);
    final challan = i.invoiceType == VoucherType.deliveryChallan;
    final sgst = i.isUnionTerritory ? 'UTGST' : 'SGST';
    final upi = BillPdf.paysByUpi(b, s, i);
    final head = <String, pw.TableColumnWidth>{
      '#': const pw.FixedColumnWidth(18),
      'Item': const pw.FlexColumnWidth(4),
      if (hasHsn) 'HSN': const pw.FlexColumnWidth(1.5),
      'Qty': const pw.FlexColumnWidth(1.7),
      'Rate': const pw.FlexColumnWidth(1.7),
      if (hasDiscount) 'Disc.': const pw.FlexColumnWidth(1.3),
      if (gst) 'Taxable': const pw.FlexColumnWidth(1.9),
      if (gst) 'GST': const pw.FlexColumnWidth(1.7),
      'Amount': const pw.FlexColumnWidth(2),
    };
    List<String> cells(int n, InvoiceLineItem l) => [
          '$n',
          l.itemName,
          if (hasHsn) l.hsnSac,
          l.isCharge ? '' : '${l.quantity.format()} ${l.unit}',
          l.isCharge ? '' : plain(l.unitPrice),
          if (hasDiscount)
            [
              if (l.discountRate.bps > 0) l.discountRate.format(),
              if (l.discountFlat.isPositive) plain(l.discountFlat),
            ].join('\n+ '),
          if (gst) plain(l.taxableValue),
          if (gst)
            l.taxKind != LineTaxKind.taxable
                ? switch (l.taxKind) {
                    LineTaxKind.nilRated => 'Nil',
                    LineTaxKind.exempt => 'Exempt',
                    _ => 'Non-GST',
                  }
                : '${plain(l.totalTax)}\n${l.gstRate.format()}${l.cessAmount.isPositive ? ' + cess' : ''}',
          plain(i.isReverseCharge ? l.taxableValue : l.lineTotal),
        ];
    final names = head.keys.toList();
    pw.Widget cell(String column, String text, {InvoiceLineItem? of}) => pw.Padding(
          padding: pw.EdgeInsets.symmetric(horizontal: _pt(4), vertical: _pt(4)),
          child: column == 'Item' && of != null
              ? pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text(text, style: _text(8.5, bold: true)),
                    if (of.description.isNotEmpty)
                      pw.Text(of.description, style: _text(7.5, color: BillPdf._muted)),
                    if (of.batchText case final batch?) pw.Text(batch, style: _text(7.5, color: BillPdf._muted)),
                  ],
                )
              : pw.Text(
                  text,
                  textAlign: const {'#', 'Item', 'HSN'}.contains(column) ? null : pw.TextAlign.right,
                  style: of == null ? _text(8, bold: true, color: BillPdf._teal) : _text(8.5),
                ),
        );
    final rates = <RateBps, List<InvoiceLineItem>>{};
    for (final l in i.items) {
      if (l.totalTax.isPositive) (rates[l.gstRate] ??= []).add(l);
    }
    Money sum(List<InvoiceLineItem> l, Money Function(InvoiceLineItem) of) =>
        l.fold(Money.zero, (t, e) => t + of(e));

    pdf.addPage(pw.MultiPage(
      pageTheme: _page(watermark: i.isCancelled ? 'CANCELLED' : (i.isDraft ? 'DRAFT' : '')),
      footer: (ctx) => pw.Padding(
        padding: const pw.EdgeInsets.only(top: 6),
        child: pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Text(i.invoiceNo, style: _text(7, color: BillPdf._muted)),
            if (ctx.pagesCount > 1)
              pw.Text('Page ${ctx.pageNumber} of ${ctx.pagesCount}', style: _text(7, color: BillPdf._muted)),
          ],
        ),
      ),
      build: (_) => [
        _header(billTitle(i), i.invoiceNo, i.invoiceDate,
            due: i.dueDate, copy: copy, gst: gst || i.isComposition, address: d.branchAddress),
        for (final line in statements)
          pw.Padding(
            padding: const pw.EdgeInsets.only(top: 5),
            child: pw.Center(
              child: pw.Text(line, textAlign: pw.TextAlign.center, style: _text(8, bold: true)),
            ),
          ),
        pw.SizedBox(height: _pt(9)),
        pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Expanded(
              flex: 5,
              child: _box(i.isSale ? 'BILL TO' : 'SUPPLIER', [
                pw.Text(i.partyName, style: _text(11, bold: true)),
                if (party != null) ...[
                  if (party.address.isNotEmpty) pw.Text(party.address, style: _text(8.5)),
                  if (party.city.isNotEmpty || party.state != null)
                    pw.Text(
                      [if (party.city.isNotEmpty) party.city, if (party.state != null) party.state!.displayLabel]
                          .join(', '),
                      style: _text(8.5),
                    ),
                  if (party.phone.isNotEmpty) pw.Text('Ph: ${party.phone}', style: _text(8.5)),
                ],
                if ((gst || i.isComposition) && i.partyGstin.isNotEmpty)
                  pw.Text('GSTIN: ${i.partyGstin}', style: _text(8.5, bold: true)),
                for (final f in d.partyFields) pw.Text(f, style: _text(8.5)),
                if (i.shippingAddress.isNotEmpty) ...[
                  pw.SizedBox(height: 4),
                  pw.Text('SHIP TO', style: _text(7.5, bold: true, color: BillPdf._muted)),
                  pw.Text(i.shippingAddress, style: _text(8.5)),
                ],
              ]),
            ),
            if (facts.isNotEmpty) ...[
              pw.SizedBox(width: 8),
              pw.Expanded(
                flex: 4,
                child: _box(
                  'DETAILS',
                  [
                    for (final (label, value) in facts)
                      pw.Padding(
                        padding: const pw.EdgeInsets.symmetric(vertical: 1),
                        child: pw.Row(
                          crossAxisAlignment: pw.CrossAxisAlignment.start,
                          children: [
                            pw.SizedBox(
                              width: _pt(82),
                              child: pw.Text(label, style: _text(8, color: BillPdf._muted)),
                            ),
                            pw.Expanded(child: pw.Text(value, style: _text(8.5, bold: true))),
                          ],
                        ),
                      ),
                  ],
                  tint: false,
                ),
              ),
            ],
          ],
        ),
        pw.SizedBox(height: _pt(9)),
        pw.Table(
          border: pw.TableBorder.all(color: BillPdf._line, width: 0.5),
          columnWidths: {for (final (n, w) in head.values.indexed) n: w},
          children: [
            pw.TableRow(
              repeat: true,
              decoration: pw.BoxDecoration(color: BillPdf._tint),
              children: [for (final h in names) cell(h, h)],
            ),
            for (final (n, l) in i.items.indexed)
              pw.TableRow(
                children: [
                  for (final (k, text) in cells(n + 1, l).indexed) cell(names[k], text, of: l),
                ],
              ),
          ],
        ),
        pw.SizedBox(height: _pt(9)),
        pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Expanded(
              flex: 6,
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  if (b.currencySymbol == '₹') ...[
                    pw.Text('Amount in words', style: _text(7.5, bold: true, color: BillPdf._muted)),
                    pw.Text(i.grandTotal.toIndianWords(), style: _text(8.5)),
                    pw.SizedBox(height: 7),
                  ],
                  if (rates.isNotEmpty)
                    pw.Table(
                      border: pw.TableBorder.all(color: BillPdf._line, width: 0.4),
                      children: [
                        for (final row in [
                          ['GST', 'Taxable', if (i.isInterstate) 'IGST' else ...['CGST', sgst], if (i.cessTotal.isPositive) 'Cess'],
                          for (final e in rates.entries)
                            [
                              e.key.format(),
                              plain(sum(e.value, (l) => l.taxableValue)),
                              if (i.isInterstate)
                                plain(sum(e.value, (l) => l.igstAmount))
                              else ...[
                                plain(sum(e.value, (l) => l.cgstAmount)),
                                plain(sum(e.value, (l) => l.sgstAmount)),
                              ],
                              if (i.cessTotal.isPositive) plain(sum(e.value, (l) => l.cessAmount)),
                            ],
                        ].indexed)
                          pw.TableRow(
                            children: [
                              for (final (k, t) in row.$2.indexed)
                                pw.Padding(
                                  padding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                                  child: pw.Text(
                                    t,
                                    textAlign: k == 0 ? null : pw.TextAlign.right,
                                    style: _text(7.5, bold: row.$1 == 0),
                                  ),
                                ),
                            ],
                          ),
                      ],
                    ),
                ],
              ),
            ),
            pw.SizedBox(width: 14),
            pw.Expanded(
              flex: 5,
              child: pw.Column(
                children: [
                  if (gst || i.discountAmount.isPositive) _total('Subtotal', fmt(i.subtotal)),
                  if (i.discountAmount.isPositive)
                    _total(
                      i.discountRate.bps > 0 ? 'Discount ${i.discountRate.format()}' : 'Discount',
                      '- ${fmt(i.discountAmount)}',
                    ),
                  if (gst) _total('Taxable value', fmt(i.taxableAmount)),
                  if (i.cgstTotal.isPositive) _total('CGST', fmt(i.cgstTotal)),
                  if (i.sgstTotal.isPositive) _total(sgst, fmt(i.sgstTotal)),
                  if (i.igstTotal.isPositive) _total('IGST', fmt(i.igstTotal)),
                  if (i.cessTotal.isPositive) _total('Cess', fmt(i.cessTotal)),
                  if (i.isReverseCharge && i.totalTax.isPositive)
                    _total('Less tax payable by the buyer', '- ${fmt(i.totalTax)}'),
                  if (i.tcsAmount.isPositive) _total('TCS ${i.tcsRate.format()}', fmt(i.tcsAmount)),
                  if (!i.roundOff.isZero) _total('Round-off', fmt(i.roundOff)),
                  pw.Divider(color: BillPdf._line, height: 8),
                  _total(challan ? 'Value of goods' : 'Total', fmt(i.grandTotal), bold: true),
                  if (!i.invoiceType.isNonPostingDoc && !i.invoiceType.isReturnOrNote && i.paidAmount.isPositive) ...[
                    _total('Paid', fmt(i.paidAmount)),
                    _total('Balance', fmt(i.balanceDue), bold: true),
                  ],
                  if (d.partyBalance != null)
                    _total(
                      d.partyBalance!.isNegative ? 'Your account, in credit' : 'Your account, total due',
                      fmt(d.partyBalance!.abs()),
                    ),
                ],
              ),
            ),
          ],
        ),
        pw.SizedBox(height: _pt(12)),
        pw.Inseparable(
          child: pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              if (i.notes.isNotEmpty)
                pw.Padding(
                  padding: const pw.EdgeInsets.only(bottom: 8),
                  child: pw.Text('Note: ${i.notes}', style: _text(8.5)),
                ),
              if (i.irn.isNotEmpty)
                pw.Padding(
                  padding: const pw.EdgeInsets.only(bottom: 8),
                  child: pw.Row(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      if (i.einvoiceQr.isNotEmpty) ...[
                        BillPdf.qr(i.einvoiceQr, _pt(80)),
                        pw.SizedBox(width: 8),
                      ],
                      pw.Expanded(
                        child: pw.Column(
                          crossAxisAlignment: pw.CrossAxisAlignment.start,
                          children: [
                            pw.Text('E-INVOICE', style: _text(7.5, bold: true, color: BillPdf._muted)),
                            pw.Text('IRN: ${i.irn}', style: _text(7.5)),
                            if (i.ackNo.isNotEmpty) pw.Text('Ack no.: ${i.ackNo}', style: _text(7.5)),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              pw.Row(
                crossAxisAlignment: pw.CrossAxisAlignment.end,
                children: [
                  if (upi) ...[
                    pw.Column(
                      children: [
                        BillPdf.qr(upiLink(b, amount: i.balanceDue, note: i.invoiceNo), _pt(64)),
                        pw.SizedBox(height: 2),
                        pw.Text('Pay by UPI', style: _text(7, bold: true)),
                      ],
                    ),
                    pw.SizedBox(width: 10),
                  ],
                  pw.Expanded(
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        if (s.showBankDetails && i.isSale && b.bankAccountNo.isNotEmpty) ...[
                          pw.Text('Bank details', style: _text(7.5, bold: true, color: BillPdf._muted)),
                          pw.Text(
                            [b.bankName, 'A/c ${b.bankAccountNo}', if (b.bankIfsc.isNotEmpty) 'IFSC ${b.bankIfsc}']
                                .where((e) => e.isNotEmpty)
                                .join(', '),
                            style: _text(8),
                          ),
                          pw.SizedBox(height: 4),
                        ],
                        if (i.isSale && b.termsAndNotes.isNotEmpty) ...[
                          pw.Text('Terms', style: _text(7.5, bold: true, color: BillPdf._muted)),
                          pw.Text(b.termsAndNotes, style: _text(8)),
                        ],
                      ],
                    ),
                  ),
                  pw.SizedBox(width: 10),
                  if (i.invoiceType != VoucherType.purchaseBill) _signature(),
                ],
              ),
            ],
          ),
        ),
      ],
    ));
  }

  void addReceipt(pw.Document pdf, ReceiptPrintData d) {
    final e = d.entry;
    final fmt = _money(b);
    final received = e.voucherType == VoucherType.youGot;
    pw.Widget row(String label, String value, {bool bold = false}) => pw.Padding(
          padding: const pw.EdgeInsets.symmetric(vertical: 3),
          child: pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.SizedBox(width: _pt(120), child: pw.Text(label, style: _text(9.5, color: BillPdf._muted))),
              pw.Expanded(child: pw.Text(value, style: _text(bold ? 12 : 10, bold: true))),
            ],
          ),
        );
    pdf.addPage(pw.MultiPage(
      pageTheme: _page(watermark: e.isCancelled ? 'CANCELLED' : ''),
      build: (_) => [
        _header(received ? 'RECEIPT' : 'PAYMENT VOUCHER', e.voucherNo, e.entryDate),
        pw.SizedBox(height: _pt(16)),
        row(received ? 'Received from' : 'Paid to', e.partyName ?? d.party?.name ?? '', bold: true),
        row('Amount', fmt(e.amount), bold: true),
        if (b.currencySymbol == '₹') row('In words', e.amount.toIndianWords()),
        row('Paid by', [e.paymentMode.label, if (e.referenceNo.isNotEmpty) e.referenceNo].join(', ')),
        for (final (n, (no, amount)) in d.bills.indexed) row(n == 0 ? 'For' : '', '$no: ${fmt(amount)}'),
        if (e.narration.isNotEmpty) row('Note', e.narration),
        if (d.partyBalance != null)
          row(d.partyBalance!.isNegative ? 'In credit after this' : 'Still due after this', fmt(d.partyBalance!.abs())),
        pw.SizedBox(height: _pt(22)),
        pw.Align(alignment: pw.Alignment.centerRight, child: _signature()),
      ],
    ));
  }
}

/// A slip from a receipt printer: one narrow column, black only.
class _Slip {
  final BusinessProfile b;
  final bool narrow;
  _Slip(this.b, {required this.narrow});

  double get _size => narrow ? 7 : 8;
  pw.TextStyle _text({bool bold = false, double scale = 1}) =>
      pw.TextStyle(fontSize: _size * scale, fontWeight: bold ? pw.FontWeight.bold : null);
  pw.Widget _center(String t, {bool bold = false, double scale = 1}) => pw.Center(
        child: pw.Text(t, textAlign: pw.TextAlign.center, style: _text(bold: bold, scale: scale)),
      );
  pw.Widget _pair(String l, String r, {bool bold = false, double scale = 1}) => pw.Padding(
        padding: const pw.EdgeInsets.symmetric(vertical: 0.8),
        child: pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Expanded(child: pw.Text(l, style: _text(bold: bold, scale: scale))),
            pw.SizedBox(width: 4),
            pw.Text(r, style: _text(bold: bold, scale: scale)),
          ],
        ),
      );
  pw.Widget get _rule => pw.Padding(
        padding: const pw.EdgeInsets.symmetric(vertical: 3),
        child: pw.Divider(height: 1, thickness: 0.6, borderStyle: pw.BorderStyle.dashed),
      );

  List<pw.Widget> _shop({required bool gst, String? address}) {
    final where = address ?? [b.address, b.city].where((e) => e.isNotEmpty).join(', ');
    return [
      _center(b.businessName, bold: true, scale: 1.5),
      if (where.isNotEmpty) _center(where),
      if (b.phone.isNotEmpty) _center('Ph: ${b.phone}'),
      if (gst && b.gstin.isNotEmpty) _center('GSTIN: ${b.gstin}', bold: true),
      _rule,
    ];
  }

  pw.Widget bill(BillPrintData d) {
    final i = d.bill;
    final plain = _plain(b);
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        ..._shop(gst: i.gstApplied || i.isComposition, address: d.branchAddress),
        _center(billTitle(i), bold: true, scale: 1.1),
        for (final s in billStatements(i, d.settings)) _center(s, scale: 0.85),
        _pair(i.invoiceNo, DateHelpers.shortDate.format(i.invoiceDate)),
        pw.Text(i.partyName, style: _text(bold: true)),
        if (i.gstApplied && i.partyGstin.isNotEmpty) pw.Text('GSTIN: ${i.partyGstin}', style: _text()),
        for (final f in d.partyFields) pw.Text(f, style: _text()),
        for (final (l, v) in billFacts(i, against: d.against))
          if (l != 'Place of supply' || i.isInterstate) _pair(l, v),
        _rule,
        for (final l in i.items) ...[
          if (!l.isCharge) pw.Text(l.itemName, style: _text(bold: true)),
          if (l.batchText case final batch?) pw.Text(batch, style: _text()),
          _pair(
            [
              if (l.isCharge) l.itemName else '${l.quantity.format()} ${l.unit} × ${plain(l.unitPrice)}',
              if (l.discountRate.bps > 0) 'less ${l.discountRate.format()}',
              if (l.discountFlat.isPositive) 'less ${plain(l.discountFlat)}',
              if (i.gstApplied && l.gstRate.bps > 0) 'GST ${l.gstRate.format()}',
            ].join(', '),
            plain(i.isReverseCharge ? l.taxableValue : l.lineTotal),
          ),
        ],
        _rule,
        if (i.discountAmount.isPositive) _pair('Discount', '- ${plain(i.discountAmount)}'),
        if (i.gstApplied) _pair('Taxable value', plain(i.taxableAmount)),
        if (i.cgstTotal.isPositive) _pair('CGST', plain(i.cgstTotal)),
        if (i.sgstTotal.isPositive) _pair(i.isUnionTerritory ? 'UTGST' : 'SGST', plain(i.sgstTotal)),
        if (i.igstTotal.isPositive) _pair('IGST', plain(i.igstTotal)),
        if (i.cessTotal.isPositive) _pair('Cess', plain(i.cessTotal)),
        if (i.tcsAmount.isPositive) _pair('TCS', plain(i.tcsAmount)),
        if (!i.roundOff.isZero) _pair('Round-off', plain(i.roundOff)),
        _pair('TOTAL', _money(b)(i.grandTotal), bold: true, scale: 1.4),
        if (i.paidAmount.isPositive) ...[
          _pair('Paid', plain(i.paidAmount)),
          _pair('Balance', plain(i.balanceDue), bold: true),
        ],
        if (d.partyBalance != null) _pair('Account total', plain(d.partyBalance!)),
        if (BillPdf.paysByUpi(b, d.settings, i)) ...[
          pw.SizedBox(height: 6),
          pw.Center(child: BillPdf.qr(upiLink(b, amount: i.balanceDue, note: i.invoiceNo), narrow ? 80 : 100)),
          _center('Pay by UPI', bold: true),
        ],
        if (i.isSale && b.termsAndNotes.isNotEmpty) ...[
          pw.SizedBox(height: 5),
          _center(b.termsAndNotes),
        ],
      ],
    );
  }

  pw.Widget receipt(ReceiptPrintData d) {
    final e = d.entry;
    final received = e.voucherType == VoucherType.youGot;
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        ..._shop(gst: false),
        _center(received ? 'RECEIPT' : 'PAYMENT VOUCHER', bold: true, scale: 1.1),
        _pair(e.voucherNo, DateHelpers.shortDate.format(e.entryDate)),
        _pair(received ? 'From' : 'To', e.partyName ?? d.party?.name ?? ''),
        _pair('By', [e.paymentMode.label, if (e.referenceNo.isNotEmpty) e.referenceNo].join(', ')),
        _rule,
        for (final (no, amount) in d.bills) _pair(no, _plain(b)(amount)),
        _pair('AMOUNT', _money(b)(e.amount), bold: true, scale: 1.4),
        if (d.partyBalance != null) _pair('Balance', _plain(b)(d.partyBalance!)),
        pw.SizedBox(height: 5),
        _center('Thank you'),
      ],
    );
  }
}
