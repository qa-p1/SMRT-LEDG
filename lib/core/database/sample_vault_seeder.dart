import 'package:uuid/uuid.dart';

import '../constants/accounting_constants.dart';
import '../models/invoice.dart';
import 'ledger_database.dart';

/// Populates a realistic Indian wholesale & trading business ledger so users can
/// explore every Khatabook, GST, Cashbook, and Reporting feature immediately.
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
      gstEnabled: true,
      openingCashBalance: 84500,
      openingBankBalance: 342000,
    );

    final profile = ledger.getBusinessProfile();
    ledger.updateBusinessProfile(
      profile.copyWith(
        email: 'accounts@bharatapex.in',
        address: 'Plot 14, APMC Market Yard, Vashi',
        city: 'Navi Mumbai',
        pan: 'AABCB4821K',
        termsAndNotes:
            'Goods once sold will not be taken back. Payment due within credit days via UPI / NEFT.',
      ),
    );

    final accounts = ledger.getPaymentAccounts();
    final cashAcct = accounts.first.id;
    final bankAcct = accounts.length > 1 ? accounts[1].id : accounts.first.id;

    // Add a dedicated UPI Merchant wallet too
    final upiAcct = ledger.savePaymentAccount(
      name: 'HDFC Business UPI',
      accountType: AccountType.upi,
      upiId: 'bharatapex@okhdfcbank',
      openingBalance: 46200,
    );

    // 1. Add realistic Indian Business Parties (Intra-state MH + Inter-state GJ/KA/DL)
    final pSharma = ledger.saveParty(
      name: 'Sharma Electronics & Home',
      partyType: PartyType.customer,
      phone: '9819204411',
      city: 'Thane',
      stateCode: '27',
      gstin: '27ADFPS9912M1Z3',
      openingBalance: 18500,
      creditLimit: 150000,
      creditDays: 15,
      category: 'Retail Partner',
      notes: 'Regular weekly buyer — settles on Fridays.',
    );

    final pPatel = ledger.saveParty(
      name: 'Patel Hardware & Electricals',
      partyType: PartyType.customer,
      phone: '9825113042',
      city: 'Surat',
      stateCode: '24', // Gujarat -> Inter-state IGST!
      gstin: '24BBCPP7182E1Z9',
      openingBalance: 42000,
      creditLimit: 200000,
      creditDays: 30,
      category: 'Wholesale',
      notes: 'Inter-state Gujarat wholesale dealer (IGST billing).',
    );

    final pGupta = ledger.saveParty(
      name: 'Gupta Wholesale Suppliers',
      partyType: PartyType.supplier,
      phone: '9811048723',
      city: 'New Delhi',
      stateCode: '07', // Delhi -> Inter-state Purchase IGST!
      gstin: '07AACCG6142D1Z4',
      openingBalance: -35000,
      creditDays: 30,
      category: 'Primary Supplier',
      notes: 'Main electrical & LED fixtures stockist.',
    );

    final pDesai = ledger.saveParty(
      name: 'Desai Traders Pune',
      partyType: PartyType.both,
      phone: '9822390118',
      city: 'Pune',
      stateCode: '27',
      gstin: '27AAECD5501R1Z1',
      openingBalance: 12000,
      creditLimit: 100000,
      creditDays: 21,
      category: 'Distributor',
    );

    final pMehta = ledger.saveParty(
      name: 'Mehta Logistics & Transport',
      partyType: PartyType.supplier,
      phone: '9867012889',
      city: 'Mumbai',
      stateCode: '27',
      gstin: '27AAEPM8341B1Z7',
      openingBalance: -8400,
      creditDays: 15,
      category: 'Logistics',
    );

    final pKiran = ledger.saveParty(
      name: 'Kiran General Store (B2C)',
      partyType: PartyType.customer,
      phone: '9769120554',
      city: 'Kalyan',
      stateCode: '27',
      openingBalance: 6500,
      creditLimit: 25000,
      creditDays: 10,
      category: 'Walk-in Credit',
      notes: 'Unregistered local shop — B2C invoice.',
    );

    final now = DateTime.now();

    // 2. Seed Sale Invoices (Intra-state CGST+SGST & Inter-state IGST) + Payments across last 3 months
    // Overdue Sale Invoice to Sharma Electronics (22 days ago, 15 day credit -> overdue!)
    ledger.createInvoice(
      invoiceType: VoucherType.saleInvoice,
      partyId: pSharma,
      invoiceDate: now.subtract(const Duration(days: 22)),
      dueDate: now.subtract(const Duration(days: 7)),
      placeOfSupplyCode: '27',
      gstApplied: true,
      isInterstate: false,
      paidAmount: 25000,
      paymentMode: PaymentMode.upi,
      accountId: upiAcct,
      notes: 'Delivered via tempo #MH-43-BP-2214',
      items: [
        InvoiceLineItem.calculate(
          id: _uuid.v4(),
          itemName: 'Havells 18W LED Panel Light',
          hsnSac: '9405',
          quantity: 60,
          unit: 'PCS',
          unitPrice: 620,
          gstRate: 18,
          gstApplied: true,
          isInterstate: false,
          isTaxInclusive: false,
        ),
        InvoiceLineItem.calculate(
          id: _uuid.v4(),
          itemName: 'Polycab 2.5 sqmm FR Copper Wire (90m)',
          hsnSac: '8544',
          quantity: 18,
          unit: 'BOX',
          unitPrice: 2150,
          discountPercent: 5,
          gstRate: 18,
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
      paidAmount: 40000,
      paymentMode: PaymentMode.bankTransfer,
      accountId: bankAcct,
      notes: 'Dispatched via VRL Logistics LR#88421',
      items: [
        InvoiceLineItem.calculate(
          id: _uuid.v4(),
          itemName: 'Anchor Roma Modular Switch Pack (20u)',
          hsnSac: '8536',
          quantity: 45,
          unit: 'BOX',
          unitPrice: 1450,
          gstRate: 18,
          gstApplied: true,
          isInterstate: true,
          isTaxInclusive: false,
        ),
        InvoiceLineItem.calculate(
          id: _uuid.v4(),
          itemName: 'Crompton High-Speed Ceiling Fan 1200mm',
          hsnSac: '8414',
          quantity: 20,
          unit: 'NOS',
          unitPrice: 1890,
          gstRate: 18,
          gstApplied: true,
          isInterstate: true,
          isTaxInclusive: false,
        ),
      ],
    );

    // B2C Sale Invoice to Kiran General Store (12 days ago -> overdue!)
    ledger.createInvoice(
      invoiceType: VoucherType.saleInvoice,
      partyId: pKiran,
      invoiceDate: now.subtract(const Duration(days: 14)),
      dueDate: now.subtract(const Duration(days: 4)),
      placeOfSupplyCode: '27',
      gstApplied: true,
      isInterstate: false,
      paidAmount: 4000,
      paymentMode: PaymentMode.cash,
      accountId: cashAcct,
      items: [
        InvoiceLineItem.calculate(
          id: _uuid.v4(),
          itemName: 'Syska 9W LED Bulb (Pack of 10)',
          hsnSac: '8539',
          quantity: 22,
          unit: 'PKT',
          unitPrice: 640,
          gstRate: 12,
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
      paidAmount: 60000,
      paymentMode: PaymentMode.bankTransfer,
      accountId: bankAcct,
      notes: 'Supplier Inv #GWS/26-27/908',
      items: [
        InvoiceLineItem.calculate(
          id: _uuid.v4(),
          itemName: 'LED Panel & Drivers Bulk Lot',
          hsnSac: '9405',
          quantity: 120,
          unit: 'PCS',
          unitPrice: 440,
          gstRate: 18,
          gstApplied: true,
          isInterstate: true,
          isTaxInclusive: false,
        ),
        InvoiceLineItem.calculate(
          id: _uuid.v4(),
          itemName: 'Modular Switchgear Assortment',
          hsnSac: '8536',
          quantity: 80,
          unit: 'BOX',
          unitPrice: 980,
          gstRate: 18,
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
      paidAmount: 18000,
      paymentMode: PaymentMode.upi,
      accountId: upiAcct,
      items: [
        InvoiceLineItem.calculate(
          id: _uuid.v4(),
          itemName: 'Legrand MCB 32A Double Pole',
          hsnSac: '8536',
          quantity: 50,
          unit: 'PCS',
          unitPrice: 540,
          gstRate: 18,
          gstApplied: true,
          isInterstate: false,
          isTaxInclusive: false,
        ),
      ],
    );

    // 3. Direct Khatabook entries (You Gave / You Got) + historical months for rich cashflow chart
    ledger.addLedgerEntry(
      voucherType: VoucherType.youGot,
      amount: 32000,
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
      amount: 12500,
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
      amount: 14500,
      entryDate: now.subtract(const Duration(days: 1)),
      partyId: pDesai,
      accountId: cashAcct,
      paymentMode: PaymentMode.cash,
      category: 'Customer Settlement',
      narration: 'Cash collection by field executive',
    );

    // Historical Cashbook & Party flow (past 4 months so dashboard chart looks vibrant!)
    final historicalFlows = [
      (daysAgo: 130, inAmt: 148000.0, outAmt: 96000.0),
      (daysAgo: 100, inAmt: 186000.0, outAmt: 124000.0),
      (daysAgo: 70, inAmt: 215000.0, outAmt: 142000.0),
      (daysAgo: 40, inAmt: 194000.0, outAmt: 118000.0),
    ];
    for (final h in historicalFlows) {
      ledger.addLedgerEntry(
        voucherType: VoucherType.cashIn,
        amount: h.inAmt,
        entryDate: now.subtract(Duration(days: h.daysAgo)),
        accountId: bankAcct,
        paymentMode: PaymentMode.bankTransfer,
        category: 'Sales & Services',
        narration: 'Monthly wholesale counter & settlement receipts',
      );
      ledger.addLedgerEntry(
        voucherType: VoucherType.cashOut,
        amount: h.outAmt,
        entryDate: now.subtract(Duration(days: h.daysAgo - 2)),
        accountId: bankAcct,
        paymentMode: PaymentMode.bankTransfer,
        category: 'Goods & Inventory',
        narration: 'Monthly stock procurement & dispatch',
      );
    }

    // Current month operating Cashbook entries (Rent, Staff Salary, Electricity, Counter Sales, Contra)
    ledger.addLedgerEntry(
      voucherType: VoucherType.cashOut,
      amount: 24000,
      entryDate: now.subtract(const Duration(days: 11)),
      accountId: bankAcct,
      paymentMode: PaymentMode.bankTransfer,
      category: 'Rent & Utilities',
      narration: 'Vashi godown monthly rent',
    );
    ledger.addLedgerEntry(
      voucherType: VoucherType.cashOut,
      amount: 18500,
      entryDate: now.subtract(const Duration(days: 6)),
      accountId: cashAcct,
      paymentMode: PaymentMode.cash,
      category: 'Staff Salary & Wages',
      narration: 'Warehouse staff advance & weekly wages',
    );
    ledger.addLedgerEntry(
      voucherType: VoucherType.cashIn,
      amount: 28400,
      entryDate: now.subtract(const Duration(days: 2)),
      accountId: cashAcct,
      paymentMode: PaymentMode.cash,
      category: 'Sales & Services',
      narration: 'Walk-in cash counter sales',
    );
    ledger.addLedgerEntry(
      voucherType: VoucherType.contra,
      amount: 25000,
      entryDate: now.subtract(const Duration(days: 2)),
      accountId: cashAcct,
      toAccountId: bankAcct,
      paymentMode: PaymentMode.cash,
      category: 'General',
      narration: 'Cash deposit into HDFC Bank',
    );
  }
}
