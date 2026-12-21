/// Standard Indian business & double-entry accounting enumerations.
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

/// Every voucher / ledger transaction type supported by SMRT Ledger.
enum VoucherType {
  youGave('you_gave', 'You Gave', 'PMT', true),
  youGot('you_got', 'You Got', 'RCP', false),
  saleInvoice('sale_invoice', 'Sale Bill', 'INV', true),
  purchaseBill('purchase_bill', 'Purchase Bill', 'PUR', false),
  debitNote('debit_note', 'Debit Note', 'DN', true),
  creditNote('credit_note', 'Credit Note', 'CN', false),
  cashIn('cash_in', 'Cash In', 'CIN', false),
  cashOut('cash_out', 'Cash Out', 'COUT', true),
  contra('contra', 'Contra Transfer', 'CTR', false),
  journal('journal', 'Journal Entry', 'JRN', false);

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

  bool get isInvoice => this == saleInvoice || this == purchaseBill;

  static VoucherType fromValue(String? raw) {
    return VoucherType.values.firstWhere(
      (e) => e.value == raw,
      orElse: () => VoucherType.youGave,
    );
  }
}

enum PaymentMode {
  cash('cash', 'Cash'),
  upi('upi', 'UPI'),
  bankTransfer('bank', 'Bank / NEFT / IMPS'),
  cheque('cheque', 'Cheque'),
  card('card', 'Card'),
  credit('credit', 'On Credit (Udhaar)');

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
  upi('upi', 'UPI / Digital Wallet');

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

const List<double> kStandardGstRates = [0, 5, 12, 18, 28];

const List<String> kItemUnits = [
  'PCS',
  'NOS',
  'KG',
  'GM',
  'BOX',
  'PKT',
  'LTR',
  'MTR',
  'SET',
  'DOZ',
  'BAG',
  'HRS',
  'JOB',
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
  'Miscellaneous',
];

const String kVaultFileExtension = 'smrtledg';
const String kVaultMagic = 'SMRTLEDG';
const int kVaultFormatVersion = 1;
const int kDefaultPbkdf2Iterations = 100000;
