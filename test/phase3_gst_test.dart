import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:smrt_ledger/core/constants/accounting_constants.dart';
import 'package:smrt_ledger/core/database/ledger_database.dart';
import 'package:smrt_ledger/core/models/bill_draft.dart';
import 'package:smrt_ledger/core/models/money.dart';
import 'package:smrt_ledger/core/services/gst_returns.dart';
import 'package:smrt_ledger/core/services/gstr2b.dart';
import 'package:smrt_ledger/core/services/xlsx.dart';
import 'package:smrt_ledger/core/storage/sqlite_engine.dart';

const kOwnGstin = '27AABCB4821K1Z8';
const kShop = '27ADFPS9912M1Z3';
const kGujarat = '24BBCPP7182E1Z9';

void main() {
  late LedgerDatabase db;
  late String shop, walkIn, farAway, supplier;
  final from = DateTime(2026, 11), to = DateTime(2026, 11, 30);

  setUp(() async {
    final session = await SmrtSqliteEngine.openEmpty();
    addTearDown(session.disposeAndWipe);
    db = LedgerDatabase(session.db)
      ..initializeNewVault(businessName: 'Rao', stateCode: '27', gstin: kOwnGstin);
    db.updateBusinessProfile(db.getBusinessProfile().copyWith(gstEffectiveDate: DateTime(2017, 7)));
    shop = db.saveParty(name: 'Shop', gstin: kShop, stateCode: '27');
    walkIn = db.saveParty(name: 'Walk-in');
    farAway = db.saveParty(name: 'Far', stateCode: '29');
    supplier = db.saveParty(name: 'Supply Co', partyType: PartyType.supplier, gstin: kGujarat, stateCode: '24');
  });

  Money rs(num rupees) => Money.paise((rupees * 100).round());
  BillLine line(num rate, int gst, {num qty = 1, String hsn = '1006', LineTaxKind kind = LineTaxKind.taxable}) =>
      BillLine(
        name: 'Item $hsn',
        hsn: hsn,
        rate: rs(rate),
        quantity: QtyMilli((qty * 1000).round()),
        unit: 'KG',
        gstRate: RateBps(gst),
        taxKind: kind,
      );
  String bill(
    String party,
    List<BillLine> lines, {
    VoucherType type = VoucherType.saleInvoice,
    int day = 10,
    String? source,
    SupplyKind kind = SupplyKind.regular,
    String number = '',
    ItcStatus itc = ItcStatus.eligible,
    bool rcm = false,
  }) =>
      db.saveBill(BillDraft(
        type: type,
        partyId: party,
        date: DateTime(2026, 11, day),
        lines: lines,
        sourceId: source,
        supplyKind: kind,
        number: number,
        itc: itc,
        isReverseCharge: rcm,
      ));
  Gstr1 r1({int digits = 4}) => Gstr1(db.getGstData(from, to), hsnDigits: digits);
  Gstr3b r3b() => Gstr3b(db.getGstData(from, to));

  group('GSTR-1', () {
    test('puts each bill in its table', () {
      final a = bill(shop, [line(1000, 1800, qty: 2), line(500, 500), line(100, 0, kind: LineTaxKind.exempt)]);
      bill(walkIn, [line(300, 1800)]);
      bill(farAway, [line(200, 1800)]); // interstate, small
      final large = bill(farAway, [line(100000, 1800)]); // ₹1,18,000, interstate
      bill(farAway, [line(5000, 1800)], kind: SupplyKind.exportLut);
      bill(shop, [line(1000, 1800)], type: VoucherType.salesReturn, source: a, day: 20);
      bill(walkIn, [line(100, 1800)], type: VoucherType.creditNote, day: 21);
      bill(farAway, [line(1000, 1800)], type: VoucherType.creditNote, source: large, day: 22);
      final cancelled = bill(shop, [line(50, 500)]);
      db.cancelInvoice(cancelled, reason: 'x');
      bill(shop, [line(9999, 1800)], type: VoucherType.estimate); // not a sale yet

      final r = r1();
      expect(r.b2b.single.id, a);
      expect(r.b2cLarge.single.id, large);
      expect(r.exports, hasLength(1));
      expect(r.notesRegistered, hasLength(1));
      expect(r.notesUnregistered.single.$2, 'B2CL');
      expect(r.b2cSmall, hasLength(2));
      expect(r.b2cSmall[(false, '27', const RateBps(1800))]!.taxable, rs(200), reason: '300 less the note of 100');
      expect(r.b2cSmall[(true, '29', const RateBps(1800))]!.igst, rs(36));
      expect(r.untaxed[(false, true)]!.exempt, rs(100));
      final bills = r.series.firstWhere((s) => s.kind == 1);
      expect((bills.total, bills.cancelled), (6, 1));
      expect(bills.first, endsWith('/0001'));
      expect(bills.last, endsWith('/0006'));
      expect(r.series.where((s) => s.kind == 5), hasLength(2), reason: 'credit notes and returns are numbered apart');
      expect(r.problems, isEmpty);
    });

    test('the JSON has the layout of the portal', () {
      bill(shop, [line(1000, 1800, qty: 2), line(99.99, 500)]);
      bill(walkIn, [line(300, 1800)]);
      final j = jsonDecode(utf8.decode(r1().toPortalJson())) as Map<String, dynamic>;
      expect(j['gstin'], kOwnGstin);
      expect(j['fp'], '112026');
      final b2b = j['b2b'][0];
      expect(b2b['ctin'], kShop);
      expect(b2b['inv'][0], {
        'inum': 'INV/26-27/0001',
        'idt': '10-11-2026',
        'val': 2465,
        'pos': '27',
        'rchrg': 'N',
        'inv_typ': 'R',
        'itms': [
          {
            'num': 1801,
            'itm_det': {'txval': 2000, 'rt': 18, 'camt': 180, 'samt': 180, 'csamt': 0},
          },
          {
            'num': 501,
            'itm_det': {'txval': 99.99, 'rt': 5, 'camt': 2.5, 'samt': 2.5, 'csamt': 0},
          },
        ],
      });
      expect(j['b2cs'], [
        {'sply_ty': 'INTRA', 'rt': 18, 'typ': 'OE', 'pos': '27', 'txval': 300, 'camt': 27, 'samt': 27, 'csamt': 0},
      ]);
      expect((j['hsn'] as Map).keys, ['hsn_b2b', 'hsn_b2c']);
      expect(j['hsn']['hsn_b2b'][0]['uqc'], 'KGS');
      expect(j['hsn']['hsn_b2b'], hasLength(2));
      expect(j['doc_issue']['doc_det'][0]['docs'][0], {
        'num': 1, 'from': 'INV/26-27/0001', 'to': 'INV/26-27/0002', 'totnum': 2, 'cancel': 0, 'net_issue': 2, //
      });
    });

    test('says what is missing before the portal does', () {
      bill(shop, [line(100, 1800, hsn: '')]);
      bill(shop, [line(100, 1800, hsn: '1006')]);
      db.addLedgerEntry(
        voucherType: VoucherType.cashIn,
        amount: rs(118),
        entryDate: from,
        gstApplied: true,
        gstRate: const RateBps(1800),
        isTaxInclusive: true,
      );
      expect(r1().problems.map((p) => p.message), [
        contains('no HSN'),
        contains('sale with GST and no bill'),
      ]);
      expect(r1(digits: 6).problems.where((p) => p.message.contains('at least 6')), hasLength(1));
      expect(r1().b2cSmall.values.single.taxable, rs(100), reason: 'the cash sale is still counted');
    });

    test('the tables add up to the sales accounts in the books', () {
      final a = bill(shop, [line(1234.56, 1800, qty: 3), line(77.77, 500, qty: 7)]);
      bill(walkIn, [line(45.45, 1800, qty: 11)]);
      bill(farAway, [line(99999, 4000)]);
      bill(shop, [line(77.77, 500, qty: 2)], type: VoucherType.salesReturn, source: a);
      final r = r1();
      final inTables = TaxSum();
      for (final d in [...r.b2b, ...r.b2cLarge]) {
        Gstr1.ratesOf(d).values.forEach(inTables.addSum);
      }
      r.b2cSmall.values.forEach(inTables.addSum);
      for (final d in r.notesRegistered) {
        for (final s in Gstr1.ratesOf(d).values) {
          inTables.addSum(s, minus: true);
        }
      }
      expect(inTables.tax, r.total.tax);
      final hsn = TaxSum();
      for (final h in [...r.hsnB2b, ...r.hsnB2c]) {
        hsn.addSum(h.sum);
      }
      expect(hsn.taxable, r.total.taxable);
      final books = db.getTrialBalance().rows.where((t) => t.accountName.startsWith('Output'));
      expect(books.fold(Money.zero, (t, b) => t + b.credit - b.debit), r.total.tax);
    });

    test('the Excel file holds the same figures and opens again', () {
      bill(shop, [line(1000, 1800)]);
      final sheets = Xlsx.read(r1().toExcel());
      expect(sheets['b2b']![1].sublist(0, 4), [kShop, 'Shop', 'INV/26-27/0001', '10-11-2026']);
      expect(sheets['docs']![1], ['Bills', 'INV/26-27/0001', 'INV/26-27/0001', '1', '0']);
    });
  });

  group('GSTR-3B', () {
    test('sales, reverse charge, credit and what is blocked', () {
      bill(shop, [line(10000, 1800)]);
      bill(farAway, [line(1000, 1800)]);
      bill(walkIn, [line(500, 0)]);
      bill(supplier, [line(2000, 1800)], type: VoucherType.purchaseBill, number: 'A');
      bill(supplier, [line(1000, 1800)], type: VoucherType.purchaseBill, number: 'B', itc: ItcStatus.blocked);
      bill(supplier, [line(1000, 500)], type: VoucherType.purchaseBill, number: 'C', rcm: true);
      final r = r3b();
      expect(r.outward.taxable, rs(11000));
      expect(r.nilAndExempt, rs(500));
      expect(r.interstateUnregistered['29']!.igst, rs(180));
      expect(r.reverseCharge.igst, rs(50));
      expect(r.itcOther.igst, rs(540));
      expect(r.itcBlocked.igst, rs(180));
      expect(r.itc.igst, rs(360 + 50));
    });

    test('credit is used in the order the law asks, for the least cash', () {
      GstPayment pay({num c = 0, num s = 0, num i = 0, num cc = 0, num cs = 0, num ci = 0, num rcm = 0}) =>
          GstPayment.of(
            cgst: rs(c), sgst: rs(s), igst: rs(i), cess: rs(0), //
            creditCgst: rs(cc), creditSgst: rs(cs), creditIgst: rs(ci), creditCess: rs(0),
            reverseCharge: rs(rcm),
          );
      // IGST credit 100: 40 to IGST, 60 left. CGST has 50 of its own for 80, SGST 10 for 80.
      final p = pay(c: 80, s: 80, i: 40, cc: 50, cs: 10, ci: 100);
      expect(p.totalCash, rs(40));
      // CGST credit never pays SGST.
      final q = pay(s: 100, cc: 100);
      expect(q.totalCash, rs(100));
      expect(q.rows.firstWhere((r) => r.name == 'CGST').creditLeft, rs(100));
      // CGST credit pays IGST once IGST credit is used up.
      expect(pay(i: 100, cc: 60, cs: 30).totalCash, rs(10));
      // Reverse charge is always paid in cash.
      expect(pay(ci: 500, rcm: 25).totalCash, rs(25));
    });
  });

  test('CMP-08: turnover with exempt sales, less returns, and the tax on it', () {
    db.updateBusinessProfile(db.getBusinessProfile().copyWith(compositionScheme: true));
    final a = bill(walkIn, [line(100000, 1800), line(1000, 0, kind: LineTaxKind.exempt)]);
    bill(walkIn, [line(1000, 0)], type: VoucherType.salesReturn, source: a);
    final c = Cmp08(db.getGstData(DateTime(2026, 10), DateTime(2026, 12, 31)), rate: const RateBps(100));
    expect(c.turnover, rs(100000));
    expect(c.tax.cgst, rs(500));
    expect(c.payable, rs(1000));
  });

  group('GSTR-2B', () {
    Uint8List json(Object o) => Uint8List.fromList(utf8.encode(jsonEncode(o)));
    final file = {
      'data': {
        'gstin': kOwnGstin,
        'rtnprd': '112026',
        'docdata': {
          'b2b': [
            {
              'ctin': kGujarat,
              'trdnm': 'SUPPLY CO',
              'inv': [
                {
                  'inum': 'INV-0007', 'dt': '05-11-2026', 'val': 1180, 'pos': '27', 'rev': 'N', 'itcavl': 'Y', //
                  'txval': 1000, 'igst': 180, 'cgst': 0, 'sgst': 0, 'cess': 0,
                },
                {
                  'inum': 'INV-0008', 'dt': '06-11-2026', 'val': 590, 'itcavl': 'N', //
                  'items': [
                    {'rt': 18, 'txval': 300, 'igst': 54},
                    {'rt': 18, 'txval': 200, 'igst': 36},
                  ],
                },
                {'inum': '9', 'dt': '07-11-2026', 'val': 118, 'txval': 100, 'igst': 18},
              ],
            },
          ],
          'cdnr': [
            {
              'ctin': kGujarat,
              'nt': [
                {'ntnum': 'CN1', 'typ': 'C', 'dt': '08-11-2026', 'val': 118, 'txval': 100, 'igst': 18},
              ],
            },
          ],
        },
      },
    };

    test('the JSON of the portal is read, stored and compared with the books', () {
      final f = Gstr2bFile.parse(json(file));
      expect(f.period, '112026');
      expect(f.lines, hasLength(4));
      expect(f.lines[1].igst, rs(90), reason: 'amounts per rate are added up');
      expect(f.lines[1].itcAvailable, isFalse);

      db.saveGstr2b('112026', f.lines);
      db.saveGstr2b('112026', f.lines); // the same month again does not double it
      final stored = db.getGstr2b('112026');
      expect(stored, hasLength(4));

      bill(supplier, [line(1000, 1800)], type: VoucherType.purchaseBill, number: 'inv/7');
      bill(supplier, [line(450, 1800)], type: VoucherType.purchaseBill, number: 'INV-8');
      bill(supplier, [line(10, 1800)], type: VoucherType.purchaseBill, number: 'X');
      final booked = db.getGstData(from, to).live.where((d) => !d.isSale).toList();
      final m = {for (final x in match2b(stored, booked)) x.reported?.docNo ?? x.booked!.invoiceNo: x.kind};
      expect(m, {
        'INV-0007': MatchKind.matched,
        'INV-0008': MatchKind.different,
        '9': MatchKind.onlyIn2b,
        'CN1': MatchKind.onlyIn2b,
        'X': MatchKind.onlyInBooks,
      });
    });

    test('a bill reported late is found in an earlier month, and old ones are not called missing', () {
      bill(supplier, [line(100, 1800)], type: VoucherType.purchaseBill, number: 'OLD', day: 1);
      bill(supplier, [line(100, 1800)], type: VoucherType.purchaseBill, number: 'FORGOTTEN', day: 2);
      final reported = Gstr2bLine(
        supplierGstin: kGujarat, supplierName: 'S', docNo: 'OLD', docDate: from, //
        total: rs(118), taxable: rs(100), igst: rs(18),
      );
      final booked = db.getGstData(from, to).live.where((d) => !d.isSale).toList();
      expect(match2b([reported], booked, missingFrom: DateTime(2026, 12)).single.kind, MatchKind.matched);
      expect(match2b([reported], booked, missingFrom: from), hasLength(2));
    });

    test('the Excel file of the portal is read, with its two-row heading', () {
      final x = Xlsx.write({
        'Read me': [['Form GSTR-2B']],
        'B2B': [
          ['Goods and Services Tax - GSTR-2B'],
          ['GSTIN of supplier', 'Trade/Legal name', 'Invoice Details', '', '', '', 'Place of supply', 'Supply Attract Reverse Charge', 'Taxable Value (₹)', 'Tax Amount', '', '', '', 'ITC Availability'],
          ['', '', 'Invoice number', 'Invoice type', 'Invoice Date', 'Invoice Value(₹)', '', '', '', 'Integrated Tax(₹)', 'Central Tax(₹)', 'State/UT Tax(₹)', 'Cess(₹)', ''],
          [kGujarat, 'SUPPLY CO', 'S1', 'Regular', '05/11/2026', 1180, 'Maharashtra', 'No', 1000, 180, 0, 0, 0, 'Yes'],
        ],
      });
      final l = Gstr2bFile.parse(x).lines.single;
      expect((l.docNo, l.taxable, l.igst, l.total), ('S1', rs(1000), rs(180), rs(1180)));
      expect(l.docDate, DateTime(2026, 11, 5));
    });

    test('other files get a clear message', () {
      for (final bytes in [json({'a': 1}), json([]), Uint8List.fromList([1, 2, 3]), Uint8List.fromList([0x50, 0x4B, 1])]) {
        expect(() => Gstr2bFile.parse(bytes), throwsFormatException);
      }
    });
  });

  test('TDS and TCS summary', () {
    db.saveBill(BillDraft(
      type: VoucherType.saleInvoice, partyId: shop, date: from, lines: [line(1000, 1800)], //
      tcsRate: const RateBps(100), taxSection: '394',
    ));
    db.recordPayment(partyId: shop, received: true, amount: rs(900), tds: rs(100), tdsSection: '393', date: from);
    final rows = db.getTaxAtSource(from, to);
    expect(rows.map((r) => (r.kind, r.tax, r.pan)), [
      ('tds_receivable', rs(100), 'ADFPS9912M'),
      ('tcs_payable', rs(11.80), 'ADFPS9912M'),
    ]);
  });

  group('Excel files', () {
    test('keep text, amounts, dates and odd names', () {
      final back = Xlsx.read(Xlsx.write({
        'A/B': [
          ['Name', 'Amount', 'Day'],
          ['=1+1 & <b> "x" हिंदी', Money.parse('1234.50'), DateTime(2026, 2, 28)],
          [null, 0.1 + 0.2, null],
        ],
        'a b': [['x']],
      }));
      expect(back.keys, ['A B', 'a b 2']);
      expect(back['A B']![1], ['=1+1 & <b> "x" हिंदी', '1234.5', '28-02-2026']);
      expect(back['A B']![2][1], '0.3');
    });
    test('refuse anything else', () {
      expect(() => Xlsx.read(Uint8List.fromList(utf8.encode('hello'))), throwsFormatException);
    });
  });
}
