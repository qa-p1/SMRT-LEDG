import '../constants/accounting_constants.dart';
import '../constants/indian_states.dart';
import 'money.dart';

class Party {
  final String id;
  final String name;
  final PartyType partyType;
  final String phone;
  final String secondaryPhones;
  final String email;
  final String address;
  final String shippingAddress;
  final String city;
  final String stateCode;
  final String gstin;
  final String pan;
  final String udyamNo;
  final bool isMsme;

  /// "micro", "small", "medium" or "trader"; empty when it is not known. Only the first two, and
  /// the unknown ones to be safe, must be paid within 45 days.
  final String msmeKind;

  /// Payment days were agreed in writing. Without that the law gives 15 days.
  final bool msmeAgreement;
  /// Positive (+) = Receivable (You'll Get / Dr), Negative (-) = Payable (You'll Give / Cr)
  final Money openingBalance;
  final DateTime? openingBalanceDate;
  final Money creditLimit;
  final String creditLimitAction; // 'warn' or 'block'
  final int creditDays;
  final RateBps discountRate;
  final String partyGroup;
  final String tags;
  final String areaRoute;
  final String category;
  final String notes;
  final String photoBase64;
  final bool doNotRemind;
  final bool isArchived;
  final DateTime createdAt;
  final DateTime updatedAt;

  const Party({
    required this.id,
    required this.name,
    this.partyType = PartyType.customer,
    this.phone = '',
    this.secondaryPhones = '',
    this.email = '',
    this.address = '',
    this.shippingAddress = '',
    this.city = '',
    this.stateCode = '',
    this.gstin = '',
    this.pan = '',
    this.udyamNo = '',
    this.isMsme = false,
    this.msmeKind = '',
    this.msmeAgreement = false,
    this.openingBalance = Money.zero,
    this.openingBalanceDate,
    this.creditLimit = Money.zero,
    this.creditLimitAction = 'warn',
    this.creditDays = 30,
    this.discountRate = RateBps.zero,
    this.partyGroup = '',
    this.tags = '',
    this.areaRoute = '',
    this.category = 'General',
    this.notes = '',
    this.photoBase64 = '',
    this.doNotRemind = false,
    this.isArchived = false,
    required this.createdAt,
    required this.updatedAt,
  });

  IndianState? get state => findIndianStateByCode(stateCode);

  String get initials {
    final words =
        name.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    if (words.isEmpty) return 'P';
    if (words.length == 1) {
      return words.first
          .substring(0, words.first.length >= 2 ? 2 : 1)
          .toUpperCase();
    }
    return '${words[0][0]}${words[1][0]}'.toUpperCase();
  }

  /// Whether [text] is in a name, place, number or tag of this party.
  bool matches(String text) {
    final q = text.trim().toLowerCase();
    if (q.isEmpty) return true;
    final digits = q.replaceAll(RegExp(r'[^0-9]'), '');
    return [name, city, areaRoute, gstin, tags, partyGroup, category].any((t) => t.toLowerCase().contains(q)) ||
        (digits.length >= 3 && '$phone,$secondaryPhones'.replaceAll(RegExp(r'[^0-9,]'), '').contains(digits));
  }

  factory Party.fromRow(Map<String, Object?> row) {
    return Party(
      id: row['id'] as String,
      name: row['name'] as String,
      partyType: PartyType.fromValue(row['party_type'] as String?),
      phone: (row['phone'] as String?) ?? '',
      secondaryPhones: (row['secondary_phones'] as String?) ?? '',
      email: (row['email'] as String?) ?? '',
      address: (row['billing_address'] as String?) ??
          (row['address'] as String?) ??
          '',
      shippingAddress: (row['shipping_address'] as String?) ?? '',
      city: (row['city'] as String?) ?? '',
      stateCode: (row['state_code'] as String?) ?? '',
      gstin: (row['gstin'] as String?) ?? '',
      pan: (row['pan'] as String?) ?? '',
      udyamNo: (row['udyam_no'] as String?) ?? '',
      isMsme: ((row['is_msme'] as num?)?.toInt() ?? 0) == 1,
      msmeKind: (row['msme_kind'] as String?) ?? '',
      msmeAgreement: row['msme_agreement'] == 1,
      openingBalance:
          Money.paise(((row['opening_balance_paise'] as num?) ?? 0).toInt()),
      openingBalanceDate: row['opening_balance_date'] != null &&
              (row['opening_balance_date'] as String).isNotEmpty
          ? DateTime.tryParse(row['opening_balance_date'] as String)
          : null,
      creditLimit:
          Money.paise(((row['credit_limit_paise'] as num?) ?? 0).toInt()),
      creditLimitAction: (row['credit_limit_action'] as String?) ?? 'warn',
      creditDays: ((row['credit_days'] as num?) ?? 30).toInt(),
      discountRate: RateBps(((row['discount_bps'] as num?) ?? 0).toInt()),
      partyGroup: (row['party_group'] as String?) ?? '',
      tags: (row['tags'] as String?) ?? '',
      areaRoute: (row['area_route'] as String?) ?? '',
      category: (row['category'] as String?) ?? 'General',
      notes: (row['notes'] as String?) ?? '',
      photoBase64: (row['photo_base64'] as String?) ?? '',
      doNotRemind: ((row['do_not_remind'] as num?)?.toInt() ?? 0) == 1,
      isArchived: ((row['is_archived'] as num?)?.toInt() ?? 0) == 1,
      createdAt: DateTime.tryParse((row['created_at'] as String?) ?? '') ??
          DateTime.now(),
      updatedAt: DateTime.tryParse((row['updated_at'] as String?) ?? '') ??
          DateTime.now(),
    );
  }
}

/// Party enriched with live double-entry totals derived strictly from `journal_lines`.
class PartySummary {
  final Party party;
  final Money totalDebit;
  final Money totalCredit;
  /// Derived net balance: > 0 = Receivable (You'll Get / Dr), < 0 = Payable (You'll Give / Cr).
  final Money netBalance;
  final int entryCount;
  final DateTime? lastEntryDate;

  /// Due date of the oldest item that is not fully paid. It can still be in the future.
  final DateTime? oldestUnpaidDueDate;

  /// The unpaid part of everything whose due date has passed.
  final Money overdueAmount;

  const PartySummary({
    required this.party,
    required this.totalDebit,
    required this.totalCredit,
    required this.netBalance,
    required this.entryCount,
    this.lastEntryDate,
    this.oldestUnpaidDueDate,
    this.overdueAmount = Money.zero,
  });

  bool get isReceivable => netBalance.isPositive;
  bool get isPayable => netBalance.isNegative;
  bool get isSettled => netBalance.isZero;
  bool get isOverCreditLimit =>
      party.creditLimit.isPositive && netBalance > party.creditLimit;
  bool get hasOverdue => overdueAmount.isPositive;
}
