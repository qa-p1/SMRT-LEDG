import 'package:flutter_test/flutter_test.dart';
import 'package:smrt_ledger/core/constants/accounting_constants.dart';
import 'package:smrt_ledger/core/constants/gst_rates.dart';
import 'package:smrt_ledger/core/models/bill_draft.dart';
import 'package:smrt_ledger/core/models/money.dart';

void main() {
  BillDraft bill(
    List<BillLine> lines, {
    bool inclusive = false,
    RateBps discount = RateBps.zero,
    Money discountFlat = Money.zero,
    bool rcm = false,
    SupplyKind kind = SupplyKind.regular,
    RateBps tcs = RateBps.zero,
    RateBps tds = RateBps.zero,
    bool roundOff = false,
  }) =>
      BillDraft(
        type: VoucherType.saleInvoice,
        partyId: 'p',
        date: DateTime(2026, 12, 21),
        lines: lines,
        isTaxInclusive: inclusive,
        discountRate: discount,
        discountFlat: discountFlat,
        isReverseCharge: rcm,
        supplyKind: kind,
        tcsRate: tcs,
        tdsRate: tds,
        roundOff: roundOff,
      );
  BillTotals work(BillDraft d, {bool gst = true, bool inter = false}) =>
      BillTotals.of(d, gstApplied: gst, isInterstate: inter);
  BillLine line(Money rate, int bps, {QtyMilli qty = QtyMilli.one, Money cessPerUnit = Money.zero}) =>
      BillLine(name: 'Rice', rate: rate, gstRate: RateBps(bps), quantity: qty, cessPerUnit: cessPerUnit);
  Money rs(num rupees) => Money.paise((rupees * 100).round());

  group('GST rates', () {
    List<int> on(DateTime d, {bool special = false}) =>
        [for (final r in gstRatesOn(d)) if (r.special == special) r.bps];

    test('follow the date of the bill', () {
      expect(on(DateTime(2025, 9, 21, 23, 59)), [0, 500, 1200, 1800, 2800]);
      expect(on(DateTime(2025, 9, 22)), [0, 500, 1800, 2800, 4000]);
      expect(on(DateTime(2026, 1, 31)), contains(2800));
      expect(on(DateTime(2026, 2, 1)), [0, 500, 1800, 4000]);
      expect(on(DateTime(2026, 12, 21), special: true), [25, 150, 300]);
    });

    test('a rate added by the user counts from its own date', () {
      final extra = [GstRatePeriod(1200, DateTime.utc(2027, 4, 1))];
      expect(gstRatesOn(DateTime(2027, 3, 31), extra).map((r) => r.bps), isNot(contains(1200)));
      expect(gstRatesOn(DateTime(2027, 4, 1), extra).map((r) => r.bps), contains(1200));
    });

    test('the limit for listing interstate bills one by one fell to one lakh in August 2024', () {
      expect(b2cLargeLimitPaise(DateTime(2024, 7, 31)), 25000000);
      expect(b2cLargeLimitPaise(DateTime(2024, 8, 1)), 10000000);
    });
  });

  group('Working out a bill', () {
    test('a discount on the bill lowers the tax, and its parts add up', () {
      final t = work(bill(
        [line(rs(33.33), 1800), line(rs(33.33), 500), line(rs(33.34), 0)],
        discountFlat: rs(10),
      ));
      expect(t.discount, rs(10));
      expect(t.lines.fold(Money.zero, (s, l) => s + l.billDiscount), rs(10));
      expect(t.taxable, rs(90));
      expect(t.lines[0].taxableValue, rs(30));
      expect(t.lines[0].totalTax, rs(5.40));
      expect(t.grandTotal, t.taxable + t.tax);
    });

    test('a percentage discount leaves charges alone', () {
      final t = work(bill(
        [line(rs(1000), 1800), BillLine.charge('Freight', rs(100), gstRate: const RateBps(500))],
        discount: const RateBps(1000),
      ));
      expect(t.discount, rs(100));
      expect(t.taxable, rs(1000));
      expect(t.lines.last.taxableValue, rs(100));
      expect(t.tax, rs(162 + 5));
    });

    test('a price that includes tax comes out exactly, also with cess', () {
      for (final price in [rs(100), rs(99.99), rs(0.07), rs(123456.78)]) {
        for (final bps in [500, 1800, 4000]) {
          final t = work(bill([line(price, bps)], inclusive: true));
          expect(t.grandTotal, price, reason: '$price at $bps');
        }
      }
      final withCess = work(bill(
        [
          BillLine(
            name: 'Cola',
            rate: rs(100),
            gstRate: const RateBps(2800),
            cessRate: const RateBps(1200),
            cessPerUnit: rs(4),
          ),
        ],
        inclusive: true,
      ));
      expect(withCess.grandTotal, rs(100));
      expect(withCess.cess, greaterThan(rs(4)));
    });

    test('a discount larger than the goods stops at zero', () {
      final t = work(bill([line(rs(50), 1800)], discountFlat: rs(80)));
      expect(t.discount, rs(50));
      expect(t.grandTotal, Money.zero);
    });

    test('under reverse charge the tax is worked out but not charged', () {
      final t = work(bill([line(rs(1000), 500)], rcm: true));
      expect(t.tax, rs(50));
      expect(t.grandTotal, rs(1000));
    });

    test('exports and SEZ are always interstate, and tax free under LUT', () {
      final paid = work(bill([line(rs(1000), 1800)], kind: SupplyKind.exportWithTax));
      expect(paid.igst, rs(180));
      expect(paid.cgst, Money.zero);
      final lut = work(bill([line(rs(1000), 1800)], kind: SupplyKind.sezLut));
      expect(lut.tax, Money.zero);
      expect(lut.grandTotal, rs(1000));
      expect(lut.lines.single.gstRate, const RateBps(1800), reason: 'the return still asks the rate');
    });

    test('exempt goods and bills without GST carry no tax', () {
      final exempt = BillLine(
        name: 'Milk',
        rate: rs(60),
        gstRate: const RateBps(500),
        taxKind: LineTaxKind.exempt,
      );
      expect(work(bill([exempt])).tax, Money.zero);
      expect(work(bill([line(rs(60), 1800)]), gst: false).tax, Money.zero);
    });

    test('TCS is on the total with GST and TDS on the value without', () {
      final t = work(bill([line(rs(10000), 1800)], tcs: const RateBps(100), tds: const RateBps(200)));
      expect(t.tcs, rs(118));
      expect(t.grandTotal, rs(11918));
      expect(t.tds, rs(200));
    });

    test('awkward amounts: lines are rounded one by one and only the total goes to a rupee', () {
      final t = work(bill([line(rs(99.99), 1800), line(rs(33.33), 1800), line(rs(0.05), 500)],
          roundOff: true));
      for (final l in t.lines) {
        expect(l.lineTotal, l.taxableValue + l.totalTax);
      }
      expect(t.grandTotal.paise % 100, 0);
      expect(t.grandTotal - t.roundOff, t.taxable + t.tax);
      expect(t.roundOff.abs().paise, lessThanOrEqualTo(50));
    });

    test('a saved draft comes back the same', () {
      final d = bill([line(rs(12.5), 500, qty: const QtyMilli(2500))], discount: const RateBps(250));
      final back = BillDraft.fromJson(d.toJson(), date: d.date);
      expect(work(back).grandTotal, work(d).grandTotal);
      expect(back.toJson(), d.toJson());
    });
  });
}
