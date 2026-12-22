import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:smrt_ledger/core/constants/accounting_constants.dart';
import 'package:smrt_ledger/core/database/ledger_database.dart';
import 'package:smrt_ledger/core/models/import_data.dart';
import 'package:smrt_ledger/core/models/money.dart';
import 'package:smrt_ledger/core/services/csv.dart';
import 'package:smrt_ledger/core/services/table_import.dart';
import 'package:smrt_ledger/core/services/tally_xml.dart';
import 'package:smrt_ledger/core/storage/sqlite_engine.dart';

Uint8List text(String s) => Uint8List.fromList(utf8.encode(s));

ImportData readList(String csv, {PartyType usual = PartyType.customer, String only = '', bool swapped = false}) {
  final rows = Csv.read(text(csv));
  final g = TableImport.find(rows)!;
  return TableImport.read(rows.skip(g.headerRow + 1).toList(), g.columns, g.kind,
      firstLine: g.headerRow + 2, usualType: usual, onlyParty: only, swapped: swapped);
}

Future<LedgerDatabase> newBook() async {
  final session = await SmrtSqliteEngine.openEmpty();
  addTearDown(session.disposeAndWipe);
  return LedgerDatabase(session.db)
    ..initializeNewVault(businessName: 'Asha Traders', stateCode: '27', openingCashBalance: Money.zero);
}

Map<String, Money> owed(LedgerDatabase db) => {for (final s in db.getPartySummaries()) s.party.name: s.netBalance};
Money cash(LedgerDatabase db) => db.getPaymentAccounts().firstWhere((a) => a.accountType == AccountType.cash).currentBalance;
final day = DateTime(2026, 4);
final plain = ImportChoices(openingDate: day);

/// A small company, as Tally writes it: masters, then vouchers. Debit is below zero.
String envelope(String body) =>
    '<ENVELOPE><HEADER><TALLYREQUEST>Import Data</TALLYREQUEST></HEADER><BODY><IMPORTDATA><REQUESTDATA>$body</REQUESTDATA></IMPORTDATA></BODY></ENVELOPE>';
String msg(String s) => '<TALLYMESSAGE xmlns:UDF="TallyUDF">$s</TALLYMESSAGE>';
String ledger(String name, String group, [String opening = '', String more = '']) => msg(
    '<LEDGER NAME="$name" RESERVEDNAME=""><PARENT>$group</PARENT><OPENINGBALANCE>$opening</OPENINGBALANCE>$more</LEDGER>');
String line(String name, String amount, [String more = '']) =>
    '<ALLLEDGERENTRIES.LIST><LEDGERNAME>$name</LEDGERNAME><ISDEEMEDPOSITIVE>${amount.startsWith('-') ? 'Yes' : 'No'}</ISDEEMEDPOSITIVE><AMOUNT>$amount</AMOUNT>$more</ALLLEDGERENTRIES.LIST>';
String voucher(String type, String no, String date, String body, [String more = '']) => msg(
    '<VOUCHER VCHTYPE="$type" ACTION="Create"><DATE>$date</DATE><VOUCHERTYPENAME>$type</VOUCHERTYPENAME><VOUCHERNUMBER>$no</VOUCHERNUMBER>$more$body</VOUCHER>');

final masters = envelope([
  msg('<GROUP NAME="Mumbai Customers"><PARENT>Sundry Debtors</PARENT></GROUP>'),
  msg('<VOUCHERTYPE NAME="GST Sales"><PARENT>Sales</PARENT></VOUCHERTYPE>'),
  ledger('Cash', 'Cash-in-Hand', '-5000.00'),
  ledger('HDFC Bank', 'Bank Accounts', '-20000.00'),
  ledger('Ravi &amp; Sons', 'Mumbai Customers', '-1500.00',
      '<LEDGERMOBILE>+91 98200 11111</LEDGERMOBILE><PARTYGSTIN>27AAPFU0939F1ZV</PARTYGSTIN><LEDSTATENAME>Maharashtra</LEDSTATENAME>'),
  ledger('Om Suppliers', 'Sundry Creditors', '3000.00'),
  ledger('Sales', 'Sales Accounts'),
  ledger('Purchase', 'Purchase Accounts'),
  ledger('Output CGST', 'Duties &amp; Taxes'),
  ledger('Shop Rent', 'Indirect Expenses'),
  ledger('Asha Capital', 'Capital Account', '35500.00'),
  ledger('Odd', 'No Such Group', '-1.00'),
  msg('<UNIT NAME="nos"><NAME>nos</NAME></UNIT>'),
  msg('<STOCKITEM NAME="Blue Shirt"><PARENT>&#4; Primary</PARENT><BASEUNITS>nos</BASEUNITS><OPENINGBALANCE> 25 nos</OPENINGBALANCE>'
      '<OPENINGRATE>490.00/nos</OPENINGRATE><OPENINGVALUE>-12250.00</OPENINGVALUE><GSTDETAILS.LIST><HSNCODE>6205</HSNCODE>'
      '<STATEWISEDETAILS.LIST><RATEDETAILS.LIST><GSTRATEDUTYHEAD>Integrated Tax</GSTRATEDUTYHEAD><GSTRATE> 5</GSTRATE></RATEDETAILS.LIST></STATEWISEDETAILS.LIST></GSTDETAILS.LIST></STOCKITEM>'),
].join());

final vouchers = envelope([
  // An invoice: the sales account stands under the goods.
  voucher('GST Sales', '12', '20260405', [
    '<LEDGERENTRIES.LIST><LEDGERNAME>Ravi &amp; Sons</LEDGERNAME><AMOUNT>-2100.00</AMOUNT></LEDGERENTRIES.LIST>',
    '<LEDGERENTRIES.LIST><LEDGERNAME>Output CGST</LEDGERNAME><AMOUNT>100.00</AMOUNT></LEDGERENTRIES.LIST>',
    '<ALLINVENTORYENTRIES.LIST><STOCKITEMNAME>Blue Shirt</STOCKITEMNAME><ISDEEMEDPOSITIVE>No</ISDEEMEDPOSITIVE><AMOUNT>2000.00</AMOUNT><ACTUALQTY> 2 nos</ACTUALQTY>'
        '<ACCOUNTINGALLOCATIONS.LIST><LEDGERNAME>Sales</LEDGERNAME><AMOUNT>2000.00</AMOUNT></ACCOUNTINGALLOCATIONS.LIST></ALLINVENTORYENTRIES.LIST>',
  ].join()),
  voucher('Receipt', '3', '20260410', line('Ravi &amp; Sons', '1000.00') + line('HDFC Bank', '-1000.00')),
  voucher('Payment', '7', '20260411', line('Shop Rent', '-800.00') + line('Cash', '800.00')),
  voucher('Purchase', '4', '20260412', line('Purchase', '-5000.00', '<INVENTORYALLOCATIONS.LIST><STOCKITEMNAME>Blue Shirt</STOCKITEMNAME><ISDEEMEDPOSITIVE>Yes</ISDEEMEDPOSITIVE><AMOUNT>-5000.00</AMOUNT><ACTUALQTY> 10 nos</ACTUALQTY></INVENTORYALLOCATIONS.LIST>') + line('Om Suppliers', '5000.00')),
  voucher('Contra', '1', '20260413', line('Cash', '-2000.00') + line('HDFC Bank', '2000.00')),
  voucher('Payment', '8', '20260414', line('Shop Rent', '-10.00') + line('Cash', '11.00')),
  voucher('Payment', '9', '20260414', line('Shop Rent', '-10.00') + line('Cash', '10.00'), '<ISCANCELLED>Yes</ISCANCELLED>'),
  voucher('Sales Order', '2', '20260414', line('Ravi &amp; Sons', '-9.00') + line('Sales', '9.00')),
  voucher('Journal', '5', '20260415', line('Nobody Knows', '-9.00') + line('Cash', '9.00')),
].join());

void main() {
  group('Lists', () {
    test('Khatabook: a customer list with lines above and a total below', () {
      final d = readList("Asha Traders\nCustomer List Report,,,\n\nName,Phone,You'll Get,You'll Give\nRamesh,9820011111,\"₹1,250.50\",0\nSita,+91 98200 22222,,300\nTotal,,1250.50,300\n");
      expect([for (final p in d.parties) (p.name, p.phone, p.opening)], [
        ('Ramesh', '9820011111', const Money.paise(125050)),
        ('Sita', '9820022222', const Money.rupees(-300)),
      ]);
      expect(d.problems, isEmpty);
    });

    test('Khatabook: entries with debit and credit', () {
      final d = readList('Date,Customer Name,Details,Debit(-),Credit(+)\n05/04/2026,Ramesh,Rice,500,\n06 Apr 2026,Ramesh,,,200\nGrand Total,,,500,200\n');
      expect([for (final e in d.entries) (e.date, e.kind, e.amount)], [
        (DateTime(2026, 4, 5), ImportEntryKind.gave, const Money.rupees(500)),
        (DateTime(2026, 4, 6), ImportEntryKind.got, const Money.rupees(200)),
      ]);
      expect(d.partyTotals, {'Ramesh': const Money.rupees(300)});
    });

    test('OkCredit: "Credit" is what was given and "Payment" what came back', () {
      final d = readList('Date,Customer,Credit,Payment\n05-04-2026,Ramesh,500,\n06-04-2026,Ramesh,,200\n');
      expect(d.partyTotals, {'Ramesh': const Money.rupees(300)});
    });

    test('Vyapar: a sale paid in part is two entries, and orders are left out', () {
      final d = readList('Date,Order No.,Invoice No.,Party Name,Transaction Type,Total Amount,Payment Type,Received/Paid Amount,Balance Due\n'
          '05/04/2026,,12,Ramesh,Sale,1000,Cash,400,600\n06/04/2026,,,Ramesh,Payment-In,100,UPI,100,0\n'
          '07/04/2026,3,,Ramesh,Sale Order,900,,0,900\n08/04/2026,,B7,Om,Purchase,700,Cash,0,700\n09/04/2026,,,Ramesh,Credit Note,50,Cash,0,50\n');
      expect(d.partyTotals, {'Ramesh': const Money.rupees(450), 'Om': const Money.rupees(-700)});
      expect(d.notes.single, startsWith('1 line is left out'));
      expect(d.entries.first.number, '12');
    });

    test('a balance column with Dr and Cr, suppliers, and what is wrong is named with its line', () {
      final d = readList('Party Name,Party Type,Balance,GSTIN\nOm,Supplier,500 Cr,27AAPFU0939F1ZV\nRam,Customer,20 Dr,NOTAGSTIN\nOm,Supplier,1,\n');
      expect(d.parties.first.opening, const Money.rupees(-500));
      expect(d.parties.first.type, PartyType.supplier);
      expect(d.parties.first.stateCode, '27');
      expect(d.parties.last.gstin, isEmpty);
      expect(d.problems, [contains('Line 3'), contains('Line 4')]);
    });

    test('a list about one customer, and one with give and take the other way round', () {
      const csv = 'Date,Remarks,Debit,Credit\n05/04/2026,Rice,500,\n31/02/2026,Bad,1,\n';
      final d = readList(csv, only: 'Ramesh');
      expect(d.partyTotals, {'Ramesh': const Money.rupees(500)});
      expect(d.problems.single, contains('"31/02/2026" is not a date'));
      expect(readList(csv, only: 'Ramesh', swapped: true).partyTotals, {'Ramesh': const Money.rupees(-500)});
    });

    test('words for kinds of entries', () {
      const said = {
        'Sale': ImportEntryKind.sale, 'POS Sale': ImportEntryKind.sale, 'Purchase': ImportEntryKind.purchase,
        'Sale Return': ImportEntryKind.creditNote, 'Purchase Return': ImportEntryKind.debitNote,
        'Payment-In': ImportEntryKind.moneyIn, 'Payment-out': ImportEntryKind.moneyOut, 'Expense': ImportEntryKind.moneyOut,
        'You Gave': ImportEntryKind.gave, "You'll Give": ImportEntryKind.got, "You'll Get": ImportEntryKind.gave,
        'Dr': ImportEntryKind.gave, 'Cr': ImportEntryKind.got, 'Estimate': null, 'Delivery Challan': null, //
      };
      for (final MapEntry(key: word, value: kind) in said.entries) {
        expect(TableImport.kindOf(word), kind, reason: word);
      }
    });
  });

  group('Into the books', () {
    test('only what parties owe: cash and profit stay as they were', () async {
      final db = await newBook();
      final d = readList('Date,Customer Name,Debit,Credit\n05/04/2026,Ramesh,500,\n06/04/2026,Ramesh,,200\n');
      final r = db.importData(d, ImportChoices(openingDate: day, balancesOnly: true));
      expect(r.batch.summary, '1 party, 2 entries');
      expect(owed(db), {'Ramesh': const Money.rupees(300)});
      expect(cash(db), Money.zero);
      expect(db.getProfitAndLoss().netProfit, Money.zero);
      expect(db.getTrialBalance().isBalanced, isTrue);
    });

    test('with sales and cash: goods given are sales, money got is in the cash box', () async {
      final db = await newBook();
      db.importData(readList('Date,Party Name,Type,Amount\n05/04/2026,Ramesh,Sale,500\n06/04/2026,Ramesh,Payment-In,200\n07/04/2026,,Expense,50\n'), plain);
      expect(owed(db), {'Ramesh': const Money.rupees(300)});
      expect(cash(db), const Money.rupees(150));
      expect(db.getProfitAndLoss().netProfit, const Money.rupees(450));
    });

    test('the same lines are not taken twice, but two equal lines in one file are two entries', () async {
      final db = await newBook();
      const first = 'Date,Customer Name,Debit,Credit\n05/04/2026,Ramesh,20,\n05/04/2026,Ramesh,20,\n';
      db.importData(readList(first), plain);
      final r = db.importData(readList('${first}06/04/2026,Ramesh,5,\n'), plain);
      expect(r.alreadyThere, 2);
      expect(owed(db), {'Ramesh': const Money.rupees(45)});
      expect(() => db.importData(readList(first), plain), throwsA(isA<FinancialIntegrityException>()));
      expect(db.getImports(), hasLength(2));
    });

    test('someone who is there already keeps their balance, and two people can share a name', () async {
      final db = await newBook();
      db.saveParty(name: 'Ramesh', phone: '9820011111', openingBalance: const Money.rupees(10));
      final r = db.importData(readList('Name,Phone,Balance\nRamesh,9820011111,999\nRamesh,9820033333,7\n'), plain);
      expect(r.notes.single, contains('Ramesh'));
      expect([for (final s in db.getPartySummaries()) s.netBalance.paise]..sort(), [700, 1000]);
    });

    test('undo takes back everything, and the file can be imported again', () async {
      final db = await newBook();
      final own = db.saveParty(name: 'Own', openingBalance: const Money.rupees(40));
      final d = TallyReader.read([text(masters), text(vouchers)]);
      final before = db.getTrialBalance().totalDebit;
      for (var i = 0; i < 2; i++) {
        db.importData(d, plain);
        expect(owed(db), containsPair('Ravi & Sons', const Money.rupees(2600)));
        db.undoImport(db.getImports().first.id);
        expect(owed(db), {'Own': const Money.rupees(40)});
        expect(db.getPaymentAccounts().map((a) => a.name), ['Cash Drawer', 'Primary Bank / UPI']);
        expect(db.getItems(), isEmpty);
        expect(db.getTrialBalance().totalDebit, before);
        expect(db.getStockValue(), isEmpty);
      }
      expect(db.getPartySummary(own), isNotNull);
      expect(db.getPartySummaries(includeArchived: true), hasLength(3), reason: 'the second import used the archived ones again');
      expect(db.getRecycleBinEntries(), isNotEmpty);
    });

    test('undo leaves someone who got an entry of their own in the meantime', () async {
      final db = await newBook();
      db.importData(readList('Name,Balance\nRamesh,100\nSita,5\n'), plain);
      final id = db.getPartySummaries().firstWhere((s) => s.party.name == 'Ramesh').party.id;
      db.addLedgerEntry(voucherType: VoucherType.youGave, partyId: id, amount: const Money.rupees(3), paymentMode: PaymentMode.credit);
      db.undoImport(db.getImports().single.id);
      expect(owed(db), {'Ramesh': const Money.rupees(3)});
      expect(db.getTrialBalance().isBalanced, isTrue);
    });

    test('a locked period stops the whole import', () async {
      final db = await newBook();
      db.lockPeriodUntil(DateTime(2026, 4, 5));
      expect(
        () => db.importData(readList('Date,Customer Name,Debit,Credit\n06/04/2026,New,20,\n05/04/2026,New,20,\n'), plain),
        throwsA(isA<PeriodLockedException>()),
      );
      expect(db.getPartySummaries(), isEmpty);
      expect(db.getImports(), isEmpty);
    });
  });

  group('Tally', () {
    test('masters and vouchers from two files', () async {
      final d = TallyReader.read([text(masters), text(vouchers)]);
      expect(d.problems, [contains('"Odd"'), contains('Payment 8')]);
      final ravi = d.parties.firstWhere((p) => p.name == 'Ravi & Sons');
      expect((ravi.type, ravi.phone, ravi.gstin, ravi.stateCode, ravi.opening),
          (PartyType.customer, '9820011111', '27AAPFU0939F1ZV', '27', const Money.rupees(1500)));
      final shirt = d.items.single;
      expect((shirt.item.name, shirt.item.unit, shirt.item.hsn, shirt.item.gstRate, shirt.item.purchasePrice),
          ('Blue Shirt', 'NOS', '6205', const RateBps(500), const Money.rupees(490)));

      final db = await newBook();
      expect(db.missingLedgers(d), {'Nobody Knows'});
      final r = db.importData(d, plain);
      expect(r.notes, contains(startsWith('1 entry left out')));
      expect(owed(db), {'Ravi & Sons': const Money.rupees(2600), 'Om Suppliers': const Money.rupees(-8000)});
      expect(cash(db), const Money.rupees(5000 - 800 + 2000));
      expect(db.getPaymentAccounts().firstWhere((a) => a.name == 'HDFC Bank').currentBalance, const Money.rupees(20000 + 1000 - 2000));
      expect(db.getItems().single.onHand, const QtyMilli(33000));
      expect(db.getTrialBalance().isBalanced, isTrue);
      // Sold 2000. Bought 5000 and had 12250 of goods; 33 of the 35 shirts are left. Rent 800.
      final left = db.getStockValue().single.value;
      expect(db.getProfitAndLoss().netProfit, const Money.rupees(2000 - 5000 - 12250 - 800) + left);
      expect(db.getBalanceSheet().isBalanced, isTrue);
      final rows = db.getEntries().where((e) => e.voucherType != VoucherType.opening);
      expect({for (final e in rows) e.referenceNo: e.voucherType}, {
        '': VoucherType.journal, // the opening balances of cash
        '12': VoucherType.youGave, '3': VoucherType.youGot, '7': VoucherType.cashOut,
        '4': VoucherType.youGot, '1': VoucherType.contra, //
      });
    });

    test('UTF-16, as Tally writes it when a name is in Hindi', () {
      final s = envelope(ledger('रमेश', 'Sundry Debtors', '-10.00'));
      final d = ByteData(2 + s.length * 2)..setUint16(0, 0xFEFF, Endian.little);
      for (final (i, u) in s.codeUnits.indexed) {
        d.setUint16(2 + i * 2, u, Endian.little);
      }
      final bytes = d.buffer.asUint8List();
      expect(TallyReader.looksLikeTally(bytes), isTrue);
      expect(TallyReader.read([bytes]).parties.single.name, 'रमेश');
    });

    test('files that are not from Tally, damaged or empty', () {
      for (final s in ['<a/>', envelope(''), envelope('<TALLYMESSAGE><LEDGER NAME="a"></TALLYMESSAGE>')]) {
        expect(() => TallyReader.read([text(s)]), throwsFormatException, reason: s);
      }
    });
  });

  test('ten thousand entries in one go', () async {
    final db = await newBook();
    final watch = Stopwatch()..start();
    db.importData(
      ImportData(source: 'a list', entries: [
        for (var i = 0; i < 10000; i++)
          ImportEntry.simple(date: DateTime(2026, 4, 1 + i % 200), kind: i.isEven ? ImportEntryKind.gave : ImportEntryKind.got, amount: Money.rupees(1 + i % 90), party: 'P${i % 400}'),
      ]),
      plain,
    );
    debugPrintTime('import', watch);
    db.undoImport(db.getImports().single.id);
    debugPrintTime('undo', watch);
    expect(db.getPartySummaries(), isEmpty);
  });
}

// ignore: avoid_print
void debugPrintTime(String what, Stopwatch w) => print('TIME $what ${w.elapsedMilliseconds} ms');
