import '../constants/accounting_constants.dart';
import '../constants/indian_states.dart';
import '../utils/date_helpers.dart';

class BusinessProfile {
  final String businessName;
  final String ownerName;
  final String phone;
  final String email;
  final String address;
  final String city;
  /// Empty until selected in New Vault wizard (no hardcoded default state per §3.5).
  final String stateCode;
  final String gstin;
  final String pan;
  final String udyamNo;
  final String upiId;
  final String bankName;
  final String bankAccountNo;
  final String bankIfsc;
  final String logoBase64;
  final String signatureBase64;
  final BusinessType businessType;
  final AccountingMode accountingMode;
  final bool gstEnabled;
  final DateTime? gstEffectiveDate;
  final bool compositionScheme;
  final String currencySymbol;
  final bool indianNumbering;
  final String dateFormat;
  final int fyStartMonth; // 1..12, default 4 (April)
  final String financialYear; // computed dynamically, never hardcoded
  final DateTime? periodLockedUntil;
  final String invoicePrefix;
  final String purchasePrefix;
  final String paymentPrefix;
  final String receiptPrefix;
  final bool resetSeriesPerFy;
  final bool allowNegativeStock;
  final bool inventoryEnabled;
  final bool payrollEnabled;
  final bool multiCurrencyEnabled;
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
    required this.stateCode,
    this.gstin = '',
    this.pan = '',
    this.udyamNo = '',
    this.upiId = '',
    this.bankName = '',
    this.bankAccountNo = '',
    this.bankIfsc = '',
    this.logoBase64 = '',
    this.signatureBase64 = '',
    this.businessType = BusinessType.wholesale,
    this.accountingMode = AccountingMode.simple,
    this.gstEnabled = true,
    this.gstEffectiveDate,
    this.compositionScheme = false,
    this.currencySymbol = '₹',
    this.indianNumbering = true,
    this.dateFormat = 'dd MMM yyyy',
    this.fyStartMonth = 4,
    required this.financialYear,
    this.periodLockedUntil,
    this.invoicePrefix = 'INV',
    this.purchasePrefix = 'PUR',
    this.paymentPrefix = 'PMT',
    this.receiptPrefix = 'RCP',
    this.resetSeriesPerFy = true,
    this.allowNegativeStock = true,
    this.inventoryEnabled = true,
    this.payrollEnabled = false,
    this.multiCurrencyEnabled = false,
    this.termsAndNotes = 'Thank you for your business.',
    required this.createdAt,
    required this.updatedAt,
  });

  IndianState? get state => findIndianStateByCode(stateCode);
  String get stateName => state?.name ?? '';

  bool isDateLocked(DateTime date) {
    final lock = periodLockedUntil;
    if (lock == null) return false;
    final d = DateTime(date.year, date.month, date.day);
    final l = DateTime(lock.year, lock.month, lock.day);
    return !d.isAfter(l);
  }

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
    String? udyamNo,
    String? upiId,
    String? bankName,
    String? bankAccountNo,
    String? bankIfsc,
    String? logoBase64,
    String? signatureBase64,
    BusinessType? businessType,
    AccountingMode? accountingMode,
    bool? gstEnabled,
    DateTime? gstEffectiveDate,
    bool clearGstEffectiveDate = false,
    bool? compositionScheme,
    String? currencySymbol,
    bool? indianNumbering,
    String? dateFormat,
    int? fyStartMonth,
    String? financialYear,
    DateTime? periodLockedUntil,
    bool clearPeriodLock = false,
    String? invoicePrefix,
    String? purchasePrefix,
    String? paymentPrefix,
    String? receiptPrefix,
    bool? resetSeriesPerFy,
    bool? allowNegativeStock,
    bool? inventoryEnabled,
    bool? payrollEnabled,
    bool? multiCurrencyEnabled,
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
      udyamNo: udyamNo ?? this.udyamNo,
      upiId: upiId ?? this.upiId,
      bankName: bankName ?? this.bankName,
      bankAccountNo: bankAccountNo ?? this.bankAccountNo,
      bankIfsc: bankIfsc ?? this.bankIfsc,
      logoBase64: logoBase64 ?? this.logoBase64,
      signatureBase64: signatureBase64 ?? this.signatureBase64,
      businessType: businessType ?? this.businessType,
      accountingMode: accountingMode ?? this.accountingMode,
      gstEnabled: gstEnabled ?? this.gstEnabled,
      gstEffectiveDate: clearGstEffectiveDate
          ? null
          : (gstEffectiveDate ?? this.gstEffectiveDate),
      compositionScheme: compositionScheme ?? this.compositionScheme,
      currencySymbol: currencySymbol ?? this.currencySymbol,
      indianNumbering: indianNumbering ?? this.indianNumbering,
      dateFormat: dateFormat ?? this.dateFormat,
      fyStartMonth: fyStartMonth ?? this.fyStartMonth,
      financialYear: financialYear ?? this.financialYear,
      periodLockedUntil: clearPeriodLock
          ? null
          : (periodLockedUntil ?? this.periodLockedUntil),
      invoicePrefix: invoicePrefix ?? this.invoicePrefix,
      purchasePrefix: purchasePrefix ?? this.purchasePrefix,
      paymentPrefix: paymentPrefix ?? this.paymentPrefix,
      receiptPrefix: receiptPrefix ?? this.receiptPrefix,
      resetSeriesPerFy: resetSeriesPerFy ?? this.resetSeriesPerFy,
      allowNegativeStock: allowNegativeStock ?? this.allowNegativeStock,
      inventoryEnabled: inventoryEnabled ?? this.inventoryEnabled,
      payrollEnabled: payrollEnabled ?? this.payrollEnabled,
      multiCurrencyEnabled: multiCurrencyEnabled ?? this.multiCurrencyEnabled,
      termsAndNotes: termsAndNotes ?? this.termsAndNotes,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  factory BusinessProfile.fromRow(Map<String, Object?> row) {
    final fyStart = ((row['fy_start_month'] as num?) ?? 4).toInt().clamp(1, 12);
    final rawFy = (row['financial_year'] as String?) ?? '';
    return BusinessProfile(
      businessName: (row['business_name'] as String?) ?? 'My Business',
      ownerName: (row['owner_name'] as String?) ?? '',
      phone: (row['phone'] as String?) ?? '',
      email: (row['email'] as String?) ?? '',
      address: (row['address'] as String?) ?? '',
      city: (row['city'] as String?) ?? '',
      stateCode: (row['state_code'] as String?) ?? '',
      gstin: (row['gstin'] as String?) ?? '',
      pan: (row['pan'] as String?) ?? '',
      udyamNo: (row['udyam_no'] as String?) ?? '',
      upiId: (row['upi_id'] as String?) ?? '',
      bankName: (row['bank_name'] as String?) ?? '',
      bankAccountNo: (row['bank_account_no'] as String?) ?? '',
      bankIfsc: (row['bank_ifsc'] as String?) ?? '',
      logoBase64: (row['logo_base64'] as String?) ?? '',
      signatureBase64: (row['signature_base64'] as String?) ?? '',
      businessType: BusinessType.fromValue(row['business_type'] as String?),
      accountingMode:
          AccountingMode.fromValue(row['accounting_mode'] as String?),
      gstEnabled: ((row['gst_enabled'] as num?)?.toInt() ?? 1) == 1,
      gstEffectiveDate: row['gst_effective_date'] != null &&
              (row['gst_effective_date'] as String).isNotEmpty
          ? DateTime.tryParse(row['gst_effective_date'] as String)
          : null,
      compositionScheme:
          ((row['composition_scheme'] as num?)?.toInt() ?? 0) == 1,
      currencySymbol: (row['currency_symbol'] as String?) ?? '₹',
      indianNumbering: ((row['indian_numbering'] as num?)?.toInt() ?? 1) == 1,
      dateFormat: (row['date_format'] as String?) ?? 'dd MMM yyyy',
      fyStartMonth: fyStart,
      financialYear: rawFy.isNotEmpty
          ? rawFy
          : DateHelpers.currentFinancialYear(startMonth: fyStart),
      periodLockedUntil: row['period_locked_until'] != null &&
              (row['period_locked_until'] as String).isNotEmpty
          ? DateTime.tryParse(row['period_locked_until'] as String)
          : null,
      invoicePrefix: (row['invoice_prefix'] as String?) ?? 'INV',
      purchasePrefix: (row['purchase_prefix'] as String?) ?? 'PUR',
      paymentPrefix: (row['payment_prefix'] as String?) ?? 'PMT',
      receiptPrefix: (row['receipt_prefix'] as String?) ?? 'RCP',
      resetSeriesPerFy:
          ((row['reset_series_per_fy'] as num?)?.toInt() ?? 1) == 1,
      allowNegativeStock:
          ((row['allow_negative_stock'] as num?)?.toInt() ?? 1) == 1,
      inventoryEnabled: ((row['inventory_enabled'] as num?)?.toInt() ?? 1) == 1,
      payrollEnabled: ((row['payroll_enabled'] as num?)?.toInt() ?? 0) == 1,
      multiCurrencyEnabled:
          ((row['multi_currency_enabled'] as num?)?.toInt() ?? 0) == 1,
      termsAndNotes: (row['terms_and_notes'] as String?) ?? '',
      createdAt: DateTime.tryParse((row['created_at'] as String?) ?? '') ??
          DateTime.now(),
      updatedAt: DateTime.tryParse((row['updated_at'] as String?) ?? '') ??
          DateTime.now(),
    );
  }
}
