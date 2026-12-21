import 'package:uuid/uuid.dart';

import '../constants/accounting_constants.dart';
import '../models/invoice.dart';
import '../models/books.dart';
import '../models/item.dart';
import '../models/money.dart';
import '../models/stock.dart';
import 'ledger_database.dart';
import '../services/schedules.dart';

/// Populates a realistic Indian wholesale & trading business demo ledger using
/// strict integer paise, double-entry journals, GST/B2B/B2C invoices, and overdue alerts.
class SampleVaultSeeder {
  static const _uuid = Uuid();

  static void seedIndianBusinessDemo(LedgerDatabase ledger) {
    ledger.initializeNewVault(
      businessName: 'Bharat Apex Distributors',
      ownerName: 'Rajeshwari Kulkarni',
      phone: '+91 98204 51290',
      stateCode: '27', // Maharashtra
      gstin: '27AABCB4821K1Z8',
      upiId: 'bharatapex@okhdfcbank',
      bankName: 'HDFC Current Account',
      bankAccountNo: '50200048192011',
      bankIfsc: 'HDFC0000240',
      businessType: BusinessType.wholesale,
      gstEnabled: true,
      fyStartMonth: 4,
      openingCashBalance: const Money.rupees(84500),
      openingBankBalance: const Money.rupees(342000),
    );

    final profile = ledger.getBusinessProfile();
    ledger.updateBusinessProfile(
      profile.copyWith(
        email: 'accounts@bharatapex.in',
        address: 'Plot 14, APMC Market Yard, Vashi',
        city: 'Navi Mumbai',
        pan: 'AABCB4821K',
        udyamNo: 'UDYAM-MH-19-0048219',
        termsAndNotes:
            'Goods once sold will not be taken back. Payment due within credit days via UPI / NEFT.',
      ),
    );

    final accounts = ledger.getPaymentAccounts();
    final openedOn = DateTime.now().subtract(const Duration(days: 45));
    final cashAcct = accounts.first.id;
    final bankAcct = accounts.length > 1 ? accounts[1].id : accounts.first.id;

    final upiAcct = ledger.savePaymentAccount(
      name: 'HDFC Business UPI',
      accountType: AccountType.upi,
      upiId: 'bharatapex@okhdfcbank',
      openingBalance: const Money.rupees(46200),
    );

    final pSharma = ledger.saveParty(
      name: 'Sharma Electronics & Home',
      partyType: PartyType.customer,
      phone: '9819204411',
      city: 'Thane',
      stateCode: '27',
      gstin: '27ADFPS9912M1Z3',
      openingBalance: const Money.rupees(18500),
      openingBalanceDate: openedOn,
      creditLimit: const Money.rupees(150000),
      creditDays: 15,
      areaRoute: 'Thane West Route',
      category: 'Retail Partner',
      notes: 'Regular weekly buyer — settles on Fridays.',
    );

    final pPatel = ledger.saveParty(
      name: 'Patel Hardware & Electricals',
      partyType: PartyType.customer,
      phone: '9825113042',
      city: 'Surat',
      stateCode: '24',
      gstin: '24BBCPP7182E1Z9',
      openingBalance: const Money.rupees(42000),
      openingBalanceDate: openedOn,
      creditLimit: const Money.rupees(200000),
      creditDays: 30,
      areaRoute: 'Gujarat Highway',
      category: 'Wholesale',
      notes: 'Inter-state Gujarat wholesale dealer (IGST billing).',
    );

    final pGupta = ledger.saveParty(
      name: 'Gupta Wholesale Suppliers',
      partyType: PartyType.supplier,
      phone: '9811048723',
      city: 'New Delhi',
      stateCode: '07',
      gstin: '07AACCG6142D1Z4',
      udyamNo: 'UDYAM-DL-06-0092145',
      isMsme: true,
      openingBalance: const Money.rupees(-35000),
      openingBalanceDate: openedOn,
      creditDays: 30,
      category: 'Primary Supplier',
      notes: 'Main electrical & LED fixtures stockist (MSME 45-day cycle).',
    );

    final pDesai = ledger.saveParty(
      name: 'Desai Traders Pune',
      partyType: PartyType.both,
      phone: '9822390118',
      city: 'Pune',
      stateCode: '27',
      gstin: '27AAECD5501R1Z1',
      openingBalance: const Money.rupees(12000),
      openingBalanceDate: openedOn,
      creditLimit: const Money.rupees(100000),
      creditDays: 21,
      areaRoute: 'Pune Express',
      category: 'Distributor',
    );

    final pMehta = ledger.saveParty(
      name: 'Mehta Logistics & Transport',
      partyType: PartyType.supplier,
      phone: '9867012889',
      city: 'Mumbai',
      stateCode: '27',
      gstin: '27AAEPM8341B1Z7',
      openingBalance: const Money.rupees(-8400),
      openingBalanceDate: openedOn,
      creditDays: 15,
      category: 'Logistics',
    );

    final pKiran = ledger.saveParty(
      name: 'Kiran General Store (B2C)',
      partyType: PartyType.customer,
      phone: '9769120554',
      city: 'Kalyan',
      stateCode: '27',
      openingBalance: const Money.rupees(6500),
      openingBalanceDate: openedOn,
      creditLimit: const Money.rupees(25000),
      creditDays: 10,
      areaRoute: 'Kalyan Local',
      category: 'Walk-in Credit',
      notes: 'Unregistered local shop — B2C invoice.',
    );

    final now = DateTime.now();

    // Intra-state GST Sale Invoice to Sharma Electronics (overdue)
    ledger.createInvoice(
      invoiceType: VoucherType.saleInvoice,
      partyId: pSharma,
      invoiceDate: now.subtract(const Duration(days: 22)),
      dueDate: now.subtract(const Duration(days: 7)),
      placeOfSupplyCode: '27',
      gstApplied: true,
      isInterstate: false,
      paidAmount: const Money.rupees(25000),
      paymentMode: PaymentMode.upi,
      accountId: upiAcct,
      vehicleNo: 'MH-43-BP-2214',
      notes: 'Delivered via tempo #MH-43-BP-2214',
      items: [
        InvoiceLineItem.calculate(
          id: _uuid.v4(),
          itemName: 'Havells 18W LED Panel Light',
          hsnSac: '9405',
          quantity: const QtyMilli(60000),
          unit: 'PCS',
          unitPrice: const Money.rupees(620),
          gstRate: const RateBps(1800),
          gstApplied: true,
          isInterstate: false,
          isTaxInclusive: false,
        ),
        InvoiceLineItem.calculate(
          id: _uuid.v4(),
          itemName: 'Polycab 2.5 sqmm FR Copper Wire (90m)',
          hsnSac: '8544',
          quantity: const QtyMilli(18000),
          unit: 'BOX',
          unitPrice: const Money.rupees(2150),
          discountRate: const RateBps(500),
          gstRate: const RateBps(1800),
          gstApplied: true,
          isInterstate: false,
          isTaxInclusive: false,
        ),
      ],
    );

    // Inter-state IGST Sale Invoice to Patel Hardware (Gujarat)
    ledger.createInvoice(
      invoiceType: VoucherType.saleInvoice,
      partyId: pPatel,
      invoiceDate: now.subtract(const Duration(days: 9)),
      dueDate: now.add(const Duration(days: 21)),
      placeOfSupplyCode: '24',
      gstApplied: true,
      isInterstate: true,
      paidAmount: const Money.rupees(40000),
      paymentMode: PaymentMode.bankTransfer,
      accountId: bankAcct,
      lrNo: 'LR#88421',
      transporterName: 'VRL Logistics',
      notes: 'Dispatched via VRL Logistics LR#88421',
      items: [
        InvoiceLineItem.calculate(
          id: _uuid.v4(),
          itemName: 'Anchor Roma Modular Switch Pack (20u)',
          hsnSac: '8536',
          quantity: const QtyMilli(45000),
          unit: 'BOX',
          unitPrice: const Money.rupees(1450),
          gstRate: const RateBps(1800),
          gstApplied: true,
          isInterstate: true,
          isTaxInclusive: false,
        ),
        InvoiceLineItem.calculate(
          id: _uuid.v4(),
          itemName: 'Crompton High-Speed Ceiling Fan 1200mm',
          hsnSac: '8414',
          quantity: const QtyMilli(20000),
          unit: 'NOS',
          unitPrice: const Money.rupees(1890),
          gstRate: const RateBps(1800),
          gstApplied: true,
          isInterstate: true,
          isTaxInclusive: false,
        ),
      ],
    );

    // B2C Sale Invoice to Kiran General Store (overdue)
    ledger.createInvoice(
      invoiceType: VoucherType.saleInvoice,
      partyId: pKiran,
      invoiceDate: now.subtract(const Duration(days: 14)),
      dueDate: now.subtract(const Duration(days: 4)),
      placeOfSupplyCode: '27',
      gstApplied: true,
      isInterstate: false,
      paidAmount: const Money.rupees(4000),
      paymentMode: PaymentMode.cash,
      accountId: cashAcct,
      items: [
        InvoiceLineItem.calculate(
          id: _uuid.v4(),
          itemName: 'Syska 9W LED Bulb (Pack of 10)',
          hsnSac: '8539',
          quantity: const QtyMilli(22000),
          unit: 'PKT',
          unitPrice: const Money.rupees(640),
          gstRate: const RateBps(1200),
          gstApplied: true,
          isInterstate: false,
          isTaxInclusive: false,
        ),
      ],
    );

    // Purchase Bill from Gupta Wholesale Suppliers (Inter-state IGST ITC!)
    ledger.createInvoice(
      invoiceType: VoucherType.purchaseBill,
      partyId: pGupta,
      invoiceDate: now.subtract(const Duration(days: 16)),
      dueDate: now.add(const Duration(days: 14)),
      placeOfSupplyCode: '07',
      gstApplied: true,
      isInterstate: true,
      paidAmount: const Money.rupees(60000),
      paymentMode: PaymentMode.bankTransfer,
      accountId: bankAcct,
      notes: 'Supplier Inv #GWS/26-27/908',
      items: [
        InvoiceLineItem.calculate(
          id: _uuid.v4(),
          itemName: 'LED Panel & Drivers Bulk Lot',
          hsnSac: '9405',
          quantity: const QtyMilli(120000),
          unit: 'PCS',
          unitPrice: const Money.rupees(440),
          gstRate: const RateBps(1800),
          gstApplied: true,
          isInterstate: true,
          isTaxInclusive: false,
        ),
        InvoiceLineItem.calculate(
          id: _uuid.v4(),
          itemName: 'Modular Switchgear Assortment',
          hsnSac: '8536',
          quantity: const QtyMilli(80000),
          unit: 'BOX',
          unitPrice: const Money.rupees(980),
          gstRate: const RateBps(1800),
          gstApplied: true,
          isInterstate: true,
          isTaxInclusive: false,
        ),
      ],
    );

    // Intra-state Sale to Desai Traders
    ledger.createInvoice(
      invoiceType: VoucherType.saleInvoice,
      partyId: pDesai,
      invoiceDate: now.subtract(const Duration(days: 4)),
      dueDate: now.add(const Duration(days: 17)),
      placeOfSupplyCode: '27',
      gstApplied: true,
      isInterstate: false,
      paidAmount: const Money.rupees(18000),
      paymentMode: PaymentMode.upi,
      accountId: upiAcct,
      items: [
        InvoiceLineItem.calculate(
          id: _uuid.v4(),
          itemName: 'Legrand MCB 32A Double Pole',
          hsnSac: '8536',
          quantity: const QtyMilli(50000),
          unit: 'PCS',
          unitPrice: const Money.rupees(540),
          gstRate: const RateBps(1800),
          gstApplied: true,
          isInterstate: false,
          isTaxInclusive: false,
        ),
      ],
    );

    ledger.addLedgerEntry(
      voucherType: VoucherType.youGot,
      amount: const Money.rupees(32000),
      entryDate: now.subtract(const Duration(days: 3)),
      partyId: pSharma,
      accountId: upiAcct,
      paymentMode: PaymentMode.upi,
      referenceNo: 'UTR429018472910',
      category: 'Customer Settlement',
      narration: 'Part payment via GPay UPI',
    );

    ledger.addLedgerEntry(
      voucherType: VoucherType.youGave,
      amount: const Money.rupees(12500),
      entryDate: now.subtract(const Duration(days: 5)),
      partyId: pMehta,
      accountId: bankAcct,
      paymentMode: PaymentMode.bankTransfer,
      referenceNo: 'NEFT882104',
      category: 'Transport & Freight',
      narration: 'Monthly freight clearance',
    );

    ledger.addLedgerEntry(
      voucherType: VoucherType.youGot,
      amount: const Money.rupees(14500),
      entryDate: now.subtract(const Duration(days: 1)),
      partyId: pDesai,
      accountId: cashAcct,
      paymentMode: PaymentMode.cash,
      category: 'Customer Settlement',
      narration: 'Cash collection by field executive',
    );

    final historicalFlows = [
      (daysAgo: 130, inR: 148000, outR: 96000),
      (daysAgo: 100, inR: 186000, outR: 124000),
      (daysAgo: 70, inR: 215000, outR: 142000),
      (daysAgo: 40, inR: 194000, outR: 118000),
    ];
    for (final h in historicalFlows) {
      ledger.addLedgerEntry(
        voucherType: VoucherType.cashIn,
        amount: Money.rupees(h.inR),
        entryDate: now.subtract(Duration(days: h.daysAgo)),
        accountId: bankAcct,
        paymentMode: PaymentMode.bankTransfer,
        category: 'Sales & Services',
        narration: 'Monthly wholesale counter & settlement receipts',
      );
      ledger.addLedgerEntry(
        voucherType: VoucherType.cashOut,
        amount: Money.rupees(h.outR),
        entryDate: now.subtract(Duration(days: h.daysAgo - 2)),
        accountId: bankAcct,
        paymentMode: PaymentMode.bankTransfer,
        category: 'Goods & Inventory',
        narration: 'Monthly stock procurement & dispatch',
      );
    }

    ledger.addLedgerEntry(
      voucherType: VoucherType.cashOut,
      amount: const Money.rupees(24000),
      entryDate: now.subtract(const Duration(days: 11)),
      accountId: bankAcct,
      paymentMode: PaymentMode.bankTransfer,
      category: 'Rent & Utilities',
      narration: 'Vashi godown monthly rent',
    );
    ledger.addLedgerEntry(
      voucherType: VoucherType.cashOut,
      amount: const Money.rupees(18500),
      entryDate: now.subtract(const Duration(days: 6)),
      accountId: cashAcct,
      paymentMode: PaymentMode.cash,
      category: 'Staff Salary & Wages',
      narration: 'Warehouse staff advance & weekly wages',
    );
    ledger.addLedgerEntry(
      voucherType: VoucherType.cashIn,
      amount: const Money.rupees(28400),
      entryDate: now.subtract(const Duration(days: 2)),
      accountId: cashAcct,
      paymentMode: PaymentMode.cash,
      category: 'Sales & Services',
      narration: 'Walk-in cash counter sales',
    );
    ledger.addLedgerEntry(
      voucherType: VoucherType.contra,
      amount: const Money.rupees(25000),
      entryDate: now.subtract(const Duration(days: 2)),
      accountId: cashAcct,
      toAccountId: bankAcct,
      paymentMode: PaymentMode.cash,
      category: 'General',
      narration: 'Cash deposit into HDFC Bank',
    );

    _addItems(ledger, now);
    _addBooks(ledger, now, cashAcct, bankAcct);
  }

  /// An asset, a loan, a yearly cost and a cost centre, to see what the accounts part does.
  static void _addBooks(LedgerDatabase ledger, DateTime now, String cash, String bank) {
    DateTime ago(int months, [int day = 5]) => DateTime(now.year, now.month - months, day);
    ledger.saveAsset(
      FixedAsset(
        name: 'Tata Ace MH12 AB 1234', kind: 'Vehicles', boughtOn: ago(14), usedFrom: ago(14), cost: const Money.rupees(480000),
        rate: const RateBps(1500), halfYearRule: true, openingWrittenOff: const Money.rupees(36000),
        openingOn: DateTime(now.month >= 4 ? now.year : now.year - 1, 4, 0), place: 'Pune shop', //
      ),
      source: AssetSource.opening,
    );
    final loan = ledger.addLoan(
      Loan(
        name: 'HDFC van loan', moneyAccountId: bank, principal: const Money.rupees(300000), rate: const RateBps(950), months: 36,
        emi: Schedules.emi(const Money.rupees(300000), const RateBps(950), 36, LoanMethod.reducing), startedOn: ago(2, 1),
        firstDue: ago(1), //
      ),
      isOpening: true,
    );
    final first = Schedules.plan(ledger.getLoans().single).first;
    ledger.payLoan(loan, date: ago(1), principal: first.principal, interest: first.interest, moneyAccountId: bank);
    ledger.addSpreadCost(
      SpreadCost(
        name: 'Shop insurance', kind: SpreadKind.prepaid, category: 'Professional & CA Fees', total: const Money.rupees(12000),
        firstMonth: ago(1, 1), months: 12, //
      ),
      paidOn: ago(1), moneyAccountId: bank, //
    );
    final shop = ledger.saveCostCentre(name: 'Pune shop');
    ledger.saveCostCentre(name: 'Site work');
    for (final e in ledger.getEntries().where((e) => e.voucherType == VoucherType.cashOut && e.madeFor == null)) {
      ledger.setEntryMarks(e.id, costCentreId: shop, tags: e.tags);
    }
  }

  /// The goods on the bills above, with stock, and a few more to try the counter with.
  static void _addItems(LedgerDatabase ledger, DateTime now) {
    ledger.addItemsFromBills(tracksStock: true, oldBillsMoveStock: true);
    final start = now.subtract(const Duration(days: 45));
    const more = {
      'Havells 18W LED Panel Light': ('Lighting', 60, 20, 610),
      'Polycab 2.5 sqmm FR Copper Wire (90m)': ('Wires', 40, 12, 1980),
      'Anchor Roma Modular Switch Pack (20u)': ('Switches', 90, 30, 610),
      'Crompton High-Speed Ceiling Fan 1200mm': ('Fans', 45, 10, 1420),
      'Syska 9W LED Bulb (Pack of 10)': ('Lighting', 26, 10, 470),
      'Legrand MCB 32A Double Pole': ('Switches', 80, 25, 395),
    };
    for (final item in [for (final s in ledger.getItems()) s.item]) {
      if (more[item.name] case (final category, final stock, final reorder, final cost)?) {
        ledger.saveItem(item.copyWith(
          category: category,
          purchasePrice: Money.rupees(cost),
          reorderLevel: QtyMilli(reorder * 1000),
          reorderQty: QtyMilli(reorder * 2000),
        ));
        ledger.setOpeningStock(item.id, date: start, lines: [
          StockLine(itemId: item.id, quantity: QtyMilli(stock * 1000), unitCost: Money.rupees(cost)),
        ]);
      }
    }
    final battery = ledger.saveItem(const Item(
      name: 'Eveready AA battery (pack of 4)', sku: 'EVR-AA4', barcode: '8901691000117', hsn: '8506', category: 'Everyday',
      unit: 'PKT', salePrice: Money.rupees(80), purchasePrice: Money.rupees(58), mrp: Money.rupees(96),
      gstRate: RateBps(1800), tracksBatches: true, reorderLevel: QtyMilli(20000), //
    ));
    ledger.setOpeningStock(battery, date: start, lines: [
      StockLine(
        itemId: battery, quantity: const QtyMilli(30000), unitCost: const Money.rupees(58), batchNo: 'B-1125',
        batchExpiry: now.add(const Duration(days: 40)), //
      ),
      StockLine(
        itemId: battery, quantity: const QtyMilli(70000), unitCost: const Money.rupees(58), batchNo: 'B-0426',
        batchExpiry: now.add(const Duration(days: 540)), //
      ),
    ]);
    ledger.saveItem(const Item(
      name: 'Fitting and installation', sku: 'SRV-FIT', hsn: '998739', category: 'Services', isService: true, unit: 'NOS',
      tracksStock: false, salePrice: Money.rupees(350), gstRate: RateBps(1800), //
    ));
  }
}
