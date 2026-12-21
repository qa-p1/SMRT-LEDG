import 'dart:convert';

import '../constants/accounting_constants.dart';
import 'business_profile.dart';
import 'money.dart';

enum BillPaper {
  a4('a4', 'A4'),
  a5('a5', 'A5'),
  letterhead('letterhead', 'A4 on my letterhead'),
  thermal80('thermal_80', 'Receipt printer, 80 mm'),
  thermal58('thermal_58', 'Receipt printer, 58 mm');

  final String value;
  final String label;
  const BillPaper(this.value, this.label);

  static BillPaper fromValue(String? raw) =>
      values.firstWhere((e) => e.value == raw, orElse: () => a4);

  bool get isThermal => this == thermal80 || this == thermal58;
}

/// How bills are numbered and printed, and how the business files GST. Kept inside the file, so it
/// moves with it to another device.
class BillSettings {
  final BillPaper paper;

  /// Empty space left at the top and bottom of a page that has a printed letterhead.
  final int letterheadTopMm;
  final int letterheadBottomMm;
  final bool showLogo;
  final bool showSignature;
  final bool showUpiQr;
  final bool showBankDetails;

  /// What the party owes in all, below the total of the bill.
  final bool showPartyBalance;

  /// 1: only the original. 2 and 3 add the copies the GST rules ask for (rule 48).
  final int copies;

  /// Names of extra fields on every bill, such as "PO number".
  final List<String> customFields;

  /// A new bill is due after this many days, unless the party has its own number of days.
  final int dueDays;

  /// Number prefixes of documents that have none in the business profile.
  final Map<VoucherType, String> prefixes;

  /// Letter of Undertaking for exports without tax.
  final String lutNumber;

  /// Digits of HSN the business must give: 4 up to ₹5 crore turnover, 6 above.
  final int hsnDigits;
  final RateBps compositionRate;
  final bool filesQuarterly;

  /// Sale prices of items are what the customer pays, GST included. New sale bills start that way too.
  final bool pricesIncludeTax;

  const BillSettings({
    this.paper = BillPaper.a4,
    this.letterheadTopMm = 45,
    this.letterheadBottomMm = 20,
    this.showLogo = true,
    this.showSignature = true,
    this.showUpiQr = true,
    this.showBankDetails = true,
    this.showPartyBalance = false,
    this.copies = 1,
    this.customFields = const [],
    this.dueDays = 0,
    this.prefixes = const {},
    this.lutNumber = '',
    this.hsnDigits = 4,
    this.compositionRate = const RateBps(100),
    this.filesQuarterly = false,
    this.pricesIncludeTax = false,
  });

  BillSettings copyWith({
    BillPaper? paper,
    int? letterheadTopMm,
    int? letterheadBottomMm,
    bool? showLogo,
    bool? showSignature,
    bool? showUpiQr,
    bool? showBankDetails,
    bool? showPartyBalance,
    int? copies,
    List<String>? customFields,
    int? dueDays,
    Map<VoucherType, String>? prefixes,
    String? lutNumber,
    int? hsnDigits,
    RateBps? compositionRate,
    bool? filesQuarterly,
    bool? pricesIncludeTax,
  }) =>
      BillSettings(
        paper: paper ?? this.paper,
        letterheadTopMm: letterheadTopMm ?? this.letterheadTopMm,
        letterheadBottomMm: letterheadBottomMm ?? this.letterheadBottomMm,
        showLogo: showLogo ?? this.showLogo,
        showSignature: showSignature ?? this.showSignature,
        showUpiQr: showUpiQr ?? this.showUpiQr,
        showBankDetails: showBankDetails ?? this.showBankDetails,
        showPartyBalance: showPartyBalance ?? this.showPartyBalance,
        copies: copies ?? this.copies,
        customFields: customFields ?? this.customFields,
        dueDays: dueDays ?? this.dueDays,
        prefixes: prefixes ?? this.prefixes,
        lutNumber: lutNumber ?? this.lutNumber,
        hsnDigits: hsnDigits ?? this.hsnDigits,
        compositionRate: compositionRate ?? this.compositionRate,
        filesQuarterly: filesQuarterly ?? this.filesQuarterly,
        pricesIncludeTax: pricesIncludeTax ?? this.pricesIncludeTax,
      );

  String prefixOf(VoucherType type, BusinessProfile p) => switch (type) {
        VoucherType.saleInvoice => p.invoicePrefix,
        VoucherType.purchaseBill => p.purchasePrefix,
        VoucherType.youGave => p.paymentPrefix,
        VoucherType.youGot => p.receiptPrefix,
        _ => (prefixes[type] ?? '').isEmpty ? type.prefix : prefixes[type]!,
      };

  /// What is wrong with the prefixes, or null. A GST invoice number is at most 16 letters, digits,
  /// "-" and "/", and must be the only one of its kind in the year (rule 46).
  String? prefixProblem(BusinessProfile p) {
    final used = <String, VoucherType>{};
    for (final t in VoucherType.values) {
      if (!t.isInvoice && t != VoucherType.youGave && t != VoucherType.youGot) continue;
      final prefix = prefixOf(t, p);
      if (!RegExp(r'^[A-Za-z0-9-]{1,4}$').hasMatch(prefix)) {
        return '"$prefix" cannot be used for ${t.label}. Use 1 to 4 letters or digits.';
      }
      final other = used[prefix.toUpperCase()];
      if (other != null) return '${other.label} and ${t.label} cannot both start with "$prefix".';
      used[prefix.toUpperCase()] = t;
    }
    return null;
  }

  Map<String, Object?> toJson() => {
        'paper': paper.value,
        'letterheadTop': letterheadTopMm,
        'letterheadBottom': letterheadBottomMm,
        'logo': showLogo,
        'signature': showSignature,
        'upiQr': showUpiQr,
        'bank': showBankDetails,
        'balance': showPartyBalance,
        'copies': copies,
        'customFields': customFields,
        'dueDays': dueDays,
        'prefixes': {for (final e in prefixes.entries) e.key.value: e.value},
        'lut': lutNumber,
        'hsnDigits': hsnDigits,
        'compositionBps': compositionRate.bps,
        'quarterly': filesQuarterly,
        'pricesWithTax': pricesIncludeTax,
      };

  String encode() => jsonEncode(toJson());

  factory BillSettings.decode(String? raw) {
    if (raw == null) return const BillSettings();
    final j = (jsonDecode(raw) as Map).cast<String, Object?>();
    const d = BillSettings();
    return BillSettings(
      paper: BillPaper.fromValue(j['paper'] as String?),
      letterheadTopMm: j['letterheadTop'] as int? ?? d.letterheadTopMm,
      letterheadBottomMm: j['letterheadBottom'] as int? ?? d.letterheadBottomMm,
      showLogo: j['logo'] as bool? ?? true,
      showSignature: j['signature'] as bool? ?? true,
      showUpiQr: j['upiQr'] as bool? ?? true,
      showBankDetails: j['bank'] as bool? ?? true,
      showPartyBalance: j['balance'] as bool? ?? false,
      copies: j['copies'] as int? ?? 1,
      customFields: ((j['customFields'] as List?) ?? const []).cast<String>(),
      dueDays: j['dueDays'] as int? ?? 0,
      prefixes: {
        for (final e in ((j['prefixes'] as Map?) ?? const {}).entries)
          VoucherType.fromValue(e.key as String): e.value as String,
      },
      lutNumber: j['lut'] as String? ?? '',
      hsnDigits: j['hsnDigits'] as int? ?? d.hsnDigits,
      compositionRate: RateBps(j['compositionBps'] as int? ?? d.compositionRate.bps),
      filesQuarterly: j['quarterly'] as bool? ?? false,
      pricesIncludeTax: j['pricesWithTax'] as bool? ?? false,
    );
  }
}
