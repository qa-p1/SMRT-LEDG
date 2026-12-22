/// Core accounting, voucher, document, profile, and GST enumerations for SMRT Ledger v0.2.

enum PartyType {
  customer('customer', 'Customer'),
  supplier('supplier', 'Supplier'),
  both('both', 'Customer & Supplier');

  final String value;
  final String label;
  const PartyType(this.value, this.label);

  static PartyType fromValue(String? raw) {
    return PartyType.values.firstWhere(
      (e) => e.value == raw,
      orElse: () => PartyType.customer,
    );
  }
}

enum AccountingMode {
  simple('simple', 'Simple Khata'),
  accountant('accountant', 'Accountant');

  final String value;
  final String label;
  const AccountingMode(this.value, this.label);

  static AccountingMode fromValue(String? raw) {
    return AccountingMode.values.firstWhere(
      (e) => e.value == raw,
      orElse: () => AccountingMode.simple,
    );
  }
}

enum BusinessType {
  kirana('kirana', 'Kirana / Retail Shop'),
  wholesale('wholesale', 'Wholesale / Distributor'),
  services('services', 'Services / Agency'),
  manufacturing('manufacturing', 'Manufacturing / Workshop'),
  freelancer('freelancer', 'Freelancer / Consultant');

  final String value;
  final String label;
  const BusinessType(this.value, this.label);

  static BusinessType fromValue(String? raw) {
    return BusinessType.values.firstWhere(
      (e) => e.value == raw,
      orElse: () => BusinessType.wholesale,
    );
  }
}

enum ProfileRole {
  owner('owner', 'Owner'),
  partner('partner', 'Partner'),
  accountant('accountant', 'Accountant'),
  staff('staff', 'Staff'),
  readOnly('readonly', 'Read-only'),
  custom('custom', 'Custom');

  final String value;
  final String label;
  const ProfileRole(this.value, this.label);

  static ProfileRole fromValue(String? raw) {
    return ProfileRole.values.firstWhere(
      (e) => e.value == raw,
      orElse: () => ProfileRole.staff,
    );
  }
}

/// Every voucher / ledger transaction type supported by SMRT Ledger.
enum VoucherType {
  youGave('you_gave', 'You Gave', 'PMT', true),
  youGot('you_got', 'You Got', 'RCP', false),
  saleInvoice('sale_invoice', 'Sale Invoice', 'INV', true),
  purchaseBill('purchase_bill', 'Purchase Bill', 'PUR', false),
  estimate('estimate', 'Estimate / Quote', 'EST', true),
  proforma('proforma', 'Proforma Invoice', 'PI', true),
  salesOrder('sales_order', 'Sales Order', 'SO', true),
  deliveryChallan('delivery_challan', 'Delivery Challan', 'DC', true),
  purchaseOrder('purchase_order', 'Purchase Order', 'PO', false),
  salesReturn('sales_return', 'Sales Return', 'SR', false),
  purchaseReturn('purchase_return', 'Purchase Return', 'PR', true),
  debitNote('debit_note', 'Debit Note', 'DN', true),
  creditNote('credit_note', 'Credit Note', 'CN', false),
  cashIn('cash_in', 'Cash In', 'CIN', false),
  cashOut('cash_out', 'Cash Out', 'COUT', true),
  contra('contra', 'Contra Transfer', 'CTR', false),
  journal('journal', 'Journal Entry', 'JRN', false),
  opening('opening', 'Opening Balance', 'OPN', true),
  interest('interest', 'Interest Charge', 'INT', true),
  badDebt('bad_debt', 'Bad Debt Write-off', 'WOF', false),

  /// Extra charged to a customer after the bill. Buyers send debit notes too: that is [debitNote].
  saleDebitNote('sale_debit_note', 'Debit Note to Customer', 'SDN', true),

  /// Money we let go, or were let off, when a bill was paid.
  discount('discount', 'Discount', 'DSC', false),

  /// Income tax the payer kept back. The bill counts as paid by that much.
  tds('tds', 'TDS', 'TDS', false),

  /// A cheque that came back. Undoes the entry it was recorded with.
  chequeReturn('cheque_return', 'Cheque Returned', 'CHR', true);

  final String value;
  final String label;
  final String prefix;
  final bool defaultIsDebitOnParty;

  const VoucherType(
    this.value,
    this.label,
    this.prefix,
    this.defaultIsDebitOnParty,
  );

  bool get isInvoice =>
      this == saleInvoice ||
      this == purchaseBill ||
      this == salesReturn ||
      this == purchaseReturn ||
      this == estimate ||
      this == proforma ||
      this == salesOrder ||
      this == deliveryChallan ||
      this == purchaseOrder ||
      this == creditNote ||
      this == debitNote ||
      this == saleDebitNote;

  /// Papers we give to a customer. The others go to, or come from, a supplier.
  bool get isSalesSide =>
      this == saleInvoice ||
      this == estimate ||
      this == proforma ||
      this == salesOrder ||
      this == deliveryChallan ||
      this == salesReturn ||
      this == creditNote ||
      this == saleDebitNote;

  /// Makes an earlier bill smaller.
  bool get isReturnOrNote =>
      this == salesReturn || this == creditNote || this == purchaseReturn || this == debitNote;

  /// Goods change hands with it: 1 for goods coming in, -1 for goods going out. Credit and debit notes
  /// are about money only.
  int get stockDirection => switch (this) {
        purchaseBill || salesReturn => 1,
        saleInvoice || deliveryChallan || purchaseReturn => -1,
        _ => 0,
      };

  /// Non-posting documents (estimates, proforma, orders, challans) do not hit accounts until converted.
  bool get isNonPostingDoc =>
      this == estimate ||
      this == proforma ||
      this == salesOrder ||
      this == deliveryChallan ||
      this == purchaseOrder;

  static VoucherType fromValue(String? raw) {
    return VoucherType.values.firstWhere(
      (e) => e.value == raw,
      orElse: () => VoucherType.youGave,
    );
  }
}

enum InvoiceStatus {
  draft('draft', 'Draft'),
  sent('sent', 'Unpaid'),
  partlyPaid('partly_paid', 'Partly paid'),
  paid('paid', 'Paid'),
  overdue('overdue', 'Overdue'),
  cancelled('cancelled', 'Cancelled');

  final String value;
  final String label;
  const InvoiceStatus(this.value, this.label);

  static InvoiceStatus fromValue(String? raw) {
    return InvoiceStatus.values.firstWhere(
      (e) => e.value == raw,
      orElse: () => InvoiceStatus.sent,
    );
  }
}

enum PaymentMode {
  cash('cash', 'Cash'),
  upi('upi', 'UPI'),
  bankTransfer('bank', 'Bank / NEFT / IMPS'),
  cheque('cheque', 'Cheque'),
  card('card', 'Card'),
  wallet('wallet', 'Wallet'),
  credit('credit', 'On Credit (Udhaar)'),
  custom('custom', 'Custom');

  final String value;
  final String label;
  const PaymentMode(this.value, this.label);

  static PaymentMode fromValue(String? raw) {
    return PaymentMode.values.firstWhere(
      (e) => e.value == raw,
      orElse: () => PaymentMode.cash,
    );
  }
}

enum AccountType {
  cash('cash', 'Cash in Hand'),
  bank('bank', 'Bank Account'),
  upi('upi', 'UPI / Digital'),
  wallet('wallet', 'Digital Wallet'),
  pettyCash('petty_cash', 'Petty Cash');

  final String value;
  final String label;
  const AccountType(this.value, this.label);

  static AccountType fromValue(String? raw) {
    return AccountType.values.firstWhere(
      (e) => e.value == raw,
      orElse: () => AccountType.cash,
    );
  }
}

enum AccountGroup {
  assets('Assets', 'debit'),
  liabilities('Liabilities', 'credit'),
  equity('Equity', 'credit'),
  income('Income', 'credit'),
  expenses('Expenses', 'debit');

  final String label;
  final String normalSide;
  const AccountGroup(this.label, this.normalSide);

  static AccountGroup fromLabel(String? raw) {
    return AccountGroup.values.firstWhere(
      (e) => e.label == raw,
      orElse: () => AccountGroup.assets,
    );
  }
}

/// System account codes seeded in the default Indian Chart of Accounts (§3.7).
class SystemAccountCodes {
  static const String cashDefault = '1001';
  static const String bankDefault = '1002';
  static const String sundryDebtors = '1100';
  static const String inputCgst = '1201';
  static const String inputSgst = '1202';
  static const String inputIgst = '1203';
  static const String inputCess = '1204';
  static const String tdsReceivable = '1205';
  static const String tcsReceivable = '1206';
  static const String inventoryAsset = '1300';
  static const String fixedAssets = '1500';
  static const String accumulatedDepreciation = '1590';
  static const String loansGiven = '1600';
  static const String prepaidExpenses = '1700';

  static const String sundryCreditors = '2100';
  static const String outputCgst = '2201';
  static const String outputSgst = '2202';
  static const String outputIgst = '2203';
  static const String outputCess = '2204';
  static const String tdsPayable = '2210';
  static const String tcsPayable = '2211';
  static const String reverseChargePayable = '2212';
  static const String loansTaken = '2500';
  static const String accruedExpenses = '2600';
  static const String incomeInAdvance = '2610';
  static const String salaryPayable = '2620';
  static const String staffDuesPayable = '2621';
  static const String provisions = '2700';

  static const String capital = '3001';
  static const String openingBalanceEquity = '3002';
  static const String drawings = '3003';
  static const String retainedEarnings = '3004';
  static const String suspense = '3999';

  static const String sales = '4001';
  static const String salesReturn = '4002';
  static const String directIncome = '4100';
  static const String interestIncome = '4101';
  static const String roundOffIncome = '4102';
  static const String discountReceived = '4103';
  static const String assetProfit = '4104';
  static const String currencyGain = '4105';

  static const String purchases = '5001';
  static const String purchaseReturn = '5002';
  static const String operatingExpenses = '5100';
  static const String rentAndUtilities = '5101';
  static const String salariesAndWages = '5102';
  static const String transportAndFreight = '5103';
  static const String bankCharges = '5104';
  static const String depreciationExpense = '5105';
  static const String badDebtsExpense = '5106';
  static const String roundOffExpense = '5107';
  static const String discountAllowed = '5108';
  static const String assetLoss = '5109';
  static const String interestPaid = '5110';
  static const String currencyLoss = '5111';
  static const String staffSocialSecurity = '5112';
}

const List<String> kItemUnits = [
  'PCS', 'NOS', 'KG', 'GM', 'BOX', 'PKT', 'LTR', 'MTR', 'SET', 'DOZ', 'BAG', 'HRS', 'JOB',
];

const List<String> kExpenseCategories = [
  'Goods & Inventory',
  'Supplier Payment',
  'Customer Settlement',
  'Rent & Utilities',
  'Staff Salary & Wages',
  'Transport & Freight',
  'Packaging & Supplies',
  'Marketing & Ads',
  'Office & Tea/Snacks',
  'Maintenance & Repairs',
  'Professional & CA Fees',
  'Taxes & Compliance',
  'Sales & Services',
  'Commission & Rebates',
  'Bank Charges',
  'Miscellaneous',
];

const String kVaultFileExtension = 'smrtledg';
const String kVaultLockExtension = 'smrtlock';
const String kVaultMagic = 'SMRTLEDG';
const int kVaultFormatVersion = 2;
const int kMaxGstVoucherNoLength = 16;
