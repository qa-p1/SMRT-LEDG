import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:smrt_ledger/core/constants/accounting_constants.dart';
import 'package:smrt_ledger/core/device/printer.dart';
import 'package:smrt_ledger/core/models/bill_draft.dart';
import 'package:smrt_ledger/core/models/bill_settings.dart';
import 'package:smrt_ledger/core/models/money.dart';
import 'package:smrt_ledger/core/services/bill_pdf.dart';
import 'package:smrt_ledger/core/state/ledger_controller.dart';

import 'support/app_harness.dart';

/// Writes the PDFs to look at when asked to: `SMRT_PDFS=/some/folder flutter test test/bill_pdf_test.dart`
void keep(String name, Uint8List bytes) {
  final dir = Platform.environment['SMRT_PDFS'];
  if (dir != null) File('$dir/$name.pdf').writeAsBytesSync(bytes);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(useTempDocuments);
  late LedgerController ctrl;
  late String shop, far;
  Money rs(num r) => Money.paise((r * 100).round());

  setUp(() async {
    ctrl = await openTestApp(gstEnabled: true);
    final picture = base64Encode(img.encodePng(img.Image(width: 60, height: 60)..clear(img.ColorRgb8(181, 122, 45))));
    await ctrl.updateBusinessProfile(ctrl.profile.copyWith(
      gstin: '27AABCB4821K1Z8',
      gstEffectiveDate: DateTime(2017, 7),
      address: '14 Market Yard, Gultekdi',
      city: 'Pune',
      phone: '98200 12345',
      upiId: 'rao@okbank',
      bankName: 'State Bank',
      bankAccountNo: '1234567890',
      bankIfsc: 'SBIN0001234',
      logoBase64: picture,
      signatureBase64: picture,
      termsAndNotes: 'Goods once sold are not taken back. Interest at 18% a year after the due date.',
    ));
    shop = await ctrl.saveParty(
      name: 'Shree Venkateshwara Agro Commodities', gstin: '27ADFPS9912M1Z3', stateCode: '27',
      address: 'Shop 4, Laxmi Road', city: 'Pune', phone: '99300 11111', //
    );
    far = await ctrl.saveParty(name: 'Bengaluru Traders', stateCode: '29');
  });

  BillLine line(String name, num rate, int gst, {num qty = 1, int disc = 0, LineTaxKind kind = LineTaxKind.taxable}) => BillLine(
        name: name, hsn: '1006', unit: 'KG', rate: rs(rate), quantity: QtyMilli((qty * 1000).round()),
        gstRate: RateBps(gst), discountRate: RateBps(disc), taxKind: kind, //
      );

  test('a bill is made on every kind of paper', () async {
    final id = await ctrl.saveBill(
      BillDraft(
        type: VoucherType.saleInvoice, partyId: shop, date: DateTime(2026, 12, 21), dueDate: DateTime(2027, 1, 5),
        lines: [
          line('Basmati rice', 92.5, 500, qty: 25),
          line('Steel container, 10 litre', 640, 1800, qty: 2, disc: 500),
          line('Fresh vegetables', 40, 0, qty: 3, kind: LineTaxKind.exempt),
          const BillLine.charge('Delivery', Money.rupees(150), gstRate: RateBps(1800)),
        ],
        discountRate: const RateBps(200), vehicleNo: 'mh12ab1234', ewayBillNo: '331234567890',
        shippingAddress: 'Godown 7, Bhosari MIDC, Pune', customFields: const {'PO number': 'PO-88'},
        notes: 'Deliver before noon.', irn: 'a5c12dca80e743321740b001fd70953e8738d109865d28ba4013750f2046f229',
        ackNo: '112010036563310', einvoiceQr: 'signed-qr-text', //
      ),
      paidNow: rs(1000),
    );
    for (final paper in BillPaper.values) {
      final pdf = await ctrl.billPdf(id, paper: paper);
      expect(latin1.decode(pdf.sublist(0, 5)), '%PDF-');
      keep('bill-${paper.value}', pdf);
    }
    await ctrl.saveBillSettings(const BillSettings(copies: 3, showPartyBalance: true));
    keep('bill-3-copies', await ctrl.billPdf(id));
  });

  test('a long bill goes over several pages, and receipts and other papers come out', () async {
    final long = await ctrl.saveBill(BillDraft(
      type: VoucherType.estimate, partyId: far, date: DateTime.now(),
      lines: [for (var i = 1; i <= 60; i++) line('Item number $i', 10 + i, 1800, qty: i / 4)], //
    ));
    keep('quote-long', await ctrl.billPdf(long));
    keep('quote-thermal', await ctrl.billPdf(long, paper: BillPaper.thermal58));

    final bill = await ctrl.saveBill(BillDraft(
      type: VoucherType.saleInvoice, partyId: far, date: DateTime.now(), lines: [line('Rice', 100, 500)], //
    ));
    await ctrl.cancelInvoice(bill, reason: 'test');
    keep('cancelled', await ctrl.billPdf(bill));

    final open = await ctrl.saveBill(BillDraft(
      type: VoucherType.saleInvoice, partyId: far, date: DateTime.now(), lines: [line('Rice', 100, 500, qty: 5)], //
    ));
    final paid = await ctrl.recordPayment(
      partyId: far, received: true, amount: rs(500), discount: rs(25), bills: {open: rs(525)},
      mode: PaymentMode.upi, referenceNo: 'UTR123', narration: 'Thank you', //
    );
    for (final paper in BillPaper.values) {
      keep('receipt-${paper.value}', await ctrl.receiptPdf(paid!, paper: paper));
    }
    keep('sample', await ctrl.sampleBillPdf(ctrl.profile, const BillSettings(customFields: ['PO number'])));
  });

  test('titles and sentences the GST rules ask for', () async {
    Future<(String, List<String>)> of(BillDraft d) async {
      final i = ctrl.getInvoiceById(await ctrl.saveBill(d))!;
      return (billTitle(i), billStatements(i, const BillSettings(lutNumber: 'AD27')));
    }

    BillDraft sale(List<BillLine> lines, {String? to, SupplyKind kind = SupplyKind.regular, bool rcm = false}) => BillDraft(
          type: VoucherType.saleInvoice, partyId: to ?? far, date: DateTime.now(), lines: lines,
          supplyKind: kind, isReverseCharge: rcm, //
        );
    final exempt = line('Milk', 50, 0, kind: LineTaxKind.exempt);
    final (plain, nothing) = await of(sale([line('A', 10, 500)]));
    expect(plain, 'TAX INVOICE');
    expect(nothing, isEmpty);
    expect((await of(sale([exempt]))).$1, 'BILL OF SUPPLY');
    expect((await of(sale([exempt, line('A', 10, 500)]))).$1, 'INVOICE-CUM-BILL OF SUPPLY');
    expect((await of(sale([exempt, line('A', 10, 500)], to: shop))).$1, 'TAX INVOICE');
    final lut = await of(sale([line('A', 10, 500)], kind: SupplyKind.exportLut));
    expect(lut.$2.single, allOf(contains('WITHOUT PAYMENT OF INTEGRATED TAX'), contains('LUT AD27')));
    expect((await of(sale([line('A', 10, 500)], rcm: true))).$2.single, contains('reverse charge'));

    await ctrl.updateBusinessProfile(ctrl.profile.copyWith(compositionScheme: true));
    final (title, says) = await of(sale([line('A', 10, 500)]));
    expect(title, 'BILL OF SUPPLY');
    expect(says.single, contains('Composition taxable person'));
    await ctrl.toggleGstMode(false);
    expect((await of(sale([line('A', 10, 500)]))).$1, 'INVOICE');
  });

  test('printing opens the print window with the right paper, and is noted', () async {
    final before = Printer.show;
    addTearDown(() => Printer.show = before);
    double? width;
    Printer.show = (pdf, {required name, required format}) async {
      width = format.width;
      return true;
    };
    final id = await ctrl.saveBill(BillDraft(
      type: VoucherType.saleInvoice, partyId: far, date: DateTime.now(), lines: [line('Rice', 100, 500)], //
    ));
    await ctrl.saveBillSettings(const BillSettings(paper: BillPaper.thermal80));
    expect(await ctrl.printBill(id), contains('printer'));
    expect(width, closeTo(80 * 72 / 25.4, 0.1));
    expect(ctrl.getAuditLogs().any((a) => a.eventType == 'PRINTED'), isTrue);
    Printer.show = (pdf, {required name, required format}) async => false;
    expect(await ctrl.printBill(id), isNull);
  });
}
