import '../constants/indian_states.dart';

class BusinessProfile {
  final String businessName;
  final String ownerName;
  final String phone;
  final String email;
  final String address;
  final String city;
  final String stateCode;
  final String gstin;
  final String pan;
  final String upiId;
  final bool gstEnabled;
  final String currencySymbol;
  final bool indianNumbering;
  final String financialYear;
  final String invoicePrefix;
  final String purchasePrefix;
  final String paymentPrefix;
  final String receiptPrefix;
  final int nextInvoiceSeq;
  final int nextPurchaseSeq;
  final int nextPaymentSeq;
  final int nextReceiptSeq;
  final String termsAndNotes;
  final DateTime createdAt;
  final DateTime updatedAt;

  const BusinessProfile({
    required this.businessName,
    this.ownerName = '',
    this.phone = '',
    this.email = '',
    this.address = '',
    this.city = '',
    this.stateCode = '27', // Maharashtra default
    this.gstin = '',
    this.pan = '',
    this.upiId = '',
    this.gstEnabled = true,
    this.currencySymbol = '₹',
    this.indianNumbering = true,
    required this.financialYear,
    this.invoicePrefix = 'INV',
    this.purchasePrefix = 'PUR',
    this.paymentPrefix = 'PMT',
    this.receiptPrefix = 'RCP',
    this.nextInvoiceSeq = 1,
    this.nextPurchaseSeq = 1,
    this.nextPaymentSeq = 1,
    this.nextReceiptSeq = 1,
    this.termsAndNotes = 'Thank you for your business.',
    required this.createdAt,
    required this.updatedAt,
  });

  IndianState? get state => findIndianStateByCode(stateCode);

  String get stateName => state?.name ?? 'Maharashtra';

  BusinessProfile copyWith({
    String? businessName,
    String? ownerName,
    String? phone,
    String? email,
    String? address,
    String? city,
    String? stateCode,
    String? gstin,
    String? pan,
    String? upiId,
    bool? gstEnabled,
    String? currencySymbol,
    bool? indianNumbering,
    String? financialYear,
    String? invoicePrefix,
    String? purchasePrefix,
    String? paymentPrefix,
    String? receiptPrefix,
    int? nextInvoiceSeq,
    int? nextPurchaseSeq,
    int? nextPaymentSeq,
    int? nextReceiptSeq,
    String? termsAndNotes,
    DateTime? updatedAt,
  }) {
    return BusinessProfile(
      businessName: businessName ?? this.businessName,
      ownerName: ownerName ?? this.ownerName,
      phone: phone ?? this.phone,
      email: email ?? this.email,
      address: address ?? this.address,
      city: city ?? this.city,
      stateCode: stateCode ?? this.stateCode,
      gstin: gstin ?? this.gstin,
      pan: pan ?? this.pan,
      upiId: upiId ?? this.upiId,
      gstEnabled: gstEnabled ?? this.gstEnabled,
      currencySymbol: currencySymbol ?? this.currencySymbol,
      indianNumbering: indianNumbering ?? this.indianNumbering,
      financialYear: financialYear ?? this.financialYear,
      invoicePrefix: invoicePrefix ?? this.invoicePrefix,
      purchasePrefix: purchasePrefix ?? this.purchasePrefix,
      paymentPrefix: paymentPrefix ?? this.paymentPrefix,
      receiptPrefix: receiptPrefix ?? this.receiptPrefix,
      nextInvoiceSeq: nextInvoiceSeq ?? this.nextInvoiceSeq,
      nextPurchaseSeq: nextPurchaseSeq ?? this.nextPurchaseSeq,
      nextPaymentSeq: nextPaymentSeq ?? this.nextPaymentSeq,
      nextReceiptSeq: nextReceiptSeq ?? this.nextReceiptSeq,
      termsAndNotes: termsAndNotes ?? this.termsAndNotes,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  factory BusinessProfile.fromRow(Map<String, Object?> row) {
    return BusinessProfile(
      businessName: (row['business_name'] as String?) ?? 'My Business',
      ownerName: (row['owner_name'] as String?) ?? '',
      phone: (row['phone'] as String?) ?? '',
      email: (row['email'] as String?) ?? '',
      address: (row['address'] as String?) ?? '',
      city: (row['city'] as String?) ?? '',
      stateCode: (row['state_code'] as String?) ?? '27',
      gstin: (row['gstin'] as String?) ?? '',
      pan: (row['pan'] as String?) ?? '',
      upiId: (row['upi_id'] as String?) ?? '',
      gstEnabled: ((row['gst_enabled'] as num?)?.toInt() ?? 1) == 1,
      currencySymbol: (row['currency_symbol'] as String?) ?? '₹',
      indianNumbering: ((row['indian_numbering'] as num?)?.toInt() ?? 1) == 1,
      financialYear: (row['financial_year'] as String?) ?? '2026-27',
      invoicePrefix: (row['invoice_prefix'] as String?) ?? 'INV',
      purchasePrefix: (row['purchase_prefix'] as String?) ?? 'PUR',
      paymentPrefix: (row['payment_prefix'] as String?) ?? 'PMT',
      receiptPrefix: (row['receipt_prefix'] as String?) ?? 'RCP',
      nextInvoiceSeq: (row['next_invoice_seq'] as num?)?.toInt() ?? 1,
      nextPurchaseSeq: (row['next_purchase_seq'] as num?)?.toInt() ?? 1,
      nextPaymentSeq: (row['next_payment_seq'] as num?)?.toInt() ?? 1,
      nextReceiptSeq: (row['next_receipt_seq'] as num?)?.toInt() ?? 1,
      termsAndNotes: (row['terms_and_notes'] as String?) ?? '',
      createdAt: DateTime.tryParse((row['created_at'] as String?) ?? '') ??
          DateTime.now(),
      updatedAt: DateTime.tryParse((row['updated_at'] as String?) ?? '') ??
          DateTime.now(),
    );
  }
}
