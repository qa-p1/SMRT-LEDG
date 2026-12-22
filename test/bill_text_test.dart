import 'package:flutter_test/flutter_test.dart';
import 'package:smrt_ledger/core/models/money.dart';
import 'package:smrt_ledger/core/services/bill_text.dart';

/// What is found in the text of a photographed bill. The text comes from the phone; here it is written out.
void main() {
  final today = DateTime(2026, 12, 21);
  Money rs(num r) => Money.paise((r * 100).round());

  /// One piece of text per cell, in rows from top to bottom. Every other row leans a little, as on a real photo.
  List<TextPiece> page(List<String> rows) => [
        for (final (i, row) in rows.indexed)
          for (final (j, cell) in row.split('|').indexed)
            TextPiece(cell.trim(), left: j * 0.3, top: i * 0.05 + (j.isOdd ? 0.008 : 0), right: j * 0.3 + 0.25, bottom: i * 0.05 + 0.03 + (j.isOdd ? 0.008 : 0)),
      ];
  BillText read(List<String> rows, {String own = ''}) => BillText.read(page(rows), today: today, ownGstin: own);

  test('a printed GST bill', () {
    final b = read([
      'TAX INVOICE', 'Sharma Hardware & Paints', '12 MG Road, Pune 411001', 'GSTIN: 27AABCB4821K1Z8',
      'Invoice No: SH/26-27/118 | Date: 18/12/2026', 'Item | Qty | Amount', 'Primer 4L | 2 | 1,240.00',
      'Sub Total | | 1,240.00', 'CGST 9% | | 111.60', 'SGST 9% | | 111.60', 'Total Qty | 2 |', 'Grand Total | | ₹1,463.00',
      'Cash | | 2,000.00', 'Change | | 537.00', //
    ]);
    expect(b.total, rs(1463));
    expect(b.date, DateTime(2026, 12, 18));
    expect(b.billNo, 'SH/26-27/118');
    expect(b.seller, 'Sharma Hardware & Paints');
  });

  test('the amount may stand below the word', () {
    expect(read(['Cafe Durga', 'Bill Amount', 'Rs. 180', 'Thank you']).total, rs(180));
  });

  test('the total is taken, not the subtotal, the tax or what was saved', () {
    expect(
      read(['Mart', 'Total | | 950.00', 'Total GST | | 45.24', 'You saved total | | 120.00', 'Net Payable | | 930.00']).total,
      rs(930),
    );
    expect(read(['Mart', 'TOTAL ITEMS: 12', 'TOTAL | | 845.50']).total, rs(845.50));
  });

  test('a payment message has one amount and no word for it', () {
    final b = read(['Paid to', 'Ganesh Tea Stall', '₹60', '21 Dec 2026, 4:15 pm', 'UPI transaction ID 634512349876']);
    expect(b.total, rs(60));
    expect(b.date, DateTime(2026, 12, 21));
  });

  test('without a clear total nothing is guessed', () {
    expect(read(['Rough list', 'Nails 40.00', 'Screws 55.00']).total, isNull);
  });

  test('dates in the usual ways of writing', () {
    for (final (text, day) in [
      ('Date 05-12-26', DateTime(2026, 12, 5)), ('Dt. 5.12.2026', DateTime(2026, 12, 5)), ('2026-12-05', DateTime(2026, 12, 5)),
      ('05 December 2026', DateTime(2026, 12, 5)), ('Dec 5, 2026', DateTime(2026, 12, 5)), ('5-Dec-26', DateTime(2026, 12, 5)), //
    ]) {
      expect(read(['Shop', text]).date, day, reason: text);
    }
    // The day of the bill, not the day it is to be paid or a day that cannot be.
    expect(read(['Due date 20/12/2026', 'Date 01/12/2026']).date, DateTime(2026, 12, 1));
    expect(read(['Date 31/02/2026']).date, isNull);
    expect(read(['Expiry 05/2028', 'Best before 01/06/2027']).date, isNull);
  });

  test('a GSTIN is read even when the camera mixes up O and 0, but only when its check digit fits', () {

    expect(read(['GSTIN 27AAPFU0939F1ZV']).gstin, '27AAPFU0939F1ZV');
    expect(read(['GSTIN 27AAPFUO939F1ZV']).gstin, '27AAPFU0939F1ZV');
    expect(read(['GSTIN 27AAPFU0939F1ZX']).gstin, isEmpty);
    // Our own number is on every purchase bill as well.
    expect(read(['Buyer GSTIN 27AAPFU0939F1ZV'], own: '27AAPFU0939F1ZV').gstin, isEmpty);
  });

  test('an empty photo gives nothing', () {
    final b = read([]);
    expect(b.isEmpty, isTrue);
    expect((b.total, b.date, b.billNo, b.gstin, b.seller), (null, null, '', '', ''));
  });
}

