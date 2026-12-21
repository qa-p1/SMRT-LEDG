import '../constants/accounting_constants.dart';
import '../constants/indian_states.dart';

class Party {
  final String id;
  final String name;
  final PartyType partyType;
  final String phone;
  final String email;
  final String address;
  final String city;
  final String stateCode;
  final String gstin;
  final String pan;
  /// Positive (+) = Receivable (You'll Get / Dr), Negative (-) = Payable (You'll Give / Cr)
  final double openingBalance;
  final double creditLimit;
  final int creditDays;
  final String category;
  final String notes;
  final bool isArchived;
  final DateTime createdAt;
  final DateTime updatedAt;

  const Party({
    required this.id,
    required this.name,
    this.partyType = PartyType.customer,
    this.phone = '',
    this.email = '',
    this.address = '',
    this.city = '',
    this.stateCode = '27',
    this.gstin = '',
    this.pan = '',
    this.openingBalance = 0,
    this.creditLimit = 0,
    this.creditDays = 30,
    this.category = 'General',
    this.notes = '',
    this.isArchived = false,
    required this.createdAt,
    required this.updatedAt,
  });

  IndianState? get state => findIndianStateByCode(stateCode);

  String get initials {
    final words = name.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    if (words.isEmpty) return 'P';
    if (words.length == 1) {
      return words.first.substring(0, words.first.length >= 2 ? 2 : 1).toUpperCase();
    }
    return '${words[0][0]}${words[1][0]}'.toUpperCase();
  }

  Party copyWith({
    String? name,
    PartyType? partyType,
    String? phone,
    String? email,
    String? address,
    String? city,
    String? stateCode,
    String? gstin,
    String? pan,
    double? openingBalance,
    double? creditLimit,
    int? creditDays,
    String? category,
    String? notes,
    bool? isArchived,
    DateTime? updatedAt,
  }) {
    return Party(
      id: id,
      name: name ?? this.name,
      partyType: partyType ?? this.partyType,
      phone: phone ?? this.phone,
      email: email ?? this.email,
      address: address ?? this.address,
      city: city ?? this.city,
      stateCode: stateCode ?? this.stateCode,
      gstin: gstin ?? this.gstin,
      pan: pan ?? this.pan,
      openingBalance: openingBalance ?? this.openingBalance,
      creditLimit: creditLimit ?? this.creditLimit,
      creditDays: creditDays ?? this.creditDays,
      category: category ?? this.category,
      notes: notes ?? this.notes,
      isArchived: isArchived ?? this.isArchived,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  factory Party.fromRow(Map<String, Object?> row) {
    return Party(
      id: row['id'] as String,
      name: row['name'] as String,
      partyType: PartyType.fromValue(row['party_type'] as String?),
      phone: (row['phone'] as String?) ?? '',
      email: (row['email'] as String?) ?? '',
      address: (row['address'] as String?) ?? '',
      city: (row['city'] as String?) ?? '',
      stateCode: (row['state_code'] as String?) ?? '27',
      gstin: (row['gstin'] as String?) ?? '',
      pan: (row['pan'] as String?) ?? '',
      openingBalance: ((row['opening_balance'] as num?) ?? 0).toDouble(),
      creditLimit: ((row['credit_limit'] as num?) ?? 0).toDouble(),
      creditDays: ((row['credit_days'] as num?) ?? 30).toInt(),
      category: (row['category'] as String?) ?? 'General',
      notes: (row['notes'] as String?) ?? '',
      isArchived: ((row['is_archived'] as num?)?.toInt() ?? 0) == 1,
      createdAt: DateTime.tryParse((row['created_at'] as String?) ?? '') ??
          DateTime.now(),
      updatedAt: DateTime.tryParse((row['updated_at'] as String?) ?? '') ??
          DateTime.now(),
    );
  }
}

/// Party enriched with live SQLite aggregate totals (Net Balance, Debit, Credit, Overdue status).
class PartySummary {
  final Party party;
  final double totalDebit;
  final double totalCredit;
  /// Net Balance: > 0 means Receivable (To Collect / Dr), < 0 means Payable (To Pay / Cr)
  final double netBalance;
  final int entryCount;
  final DateTime? lastEntryDate;
  final DateTime? earliestOverdueDate;

  const PartySummary({
    required this.party,
    required this.totalDebit,
    required this.totalCredit,
    required this.netBalance,
    required this.entryCount,
    this.lastEntryDate,
    this.earliestOverdueDate,
  });

  bool get isReceivable => netBalance > 0.004;
  bool get isPayable => netBalance < -0.004;
  bool get isSettled => !isReceivable && !isPayable;
  bool get isOverCreditLimit =>
      party.creditLimit > 0 && netBalance > party.creditLimit;
  bool get hasOverdue {
    if (isSettled || earliestOverdueDate == null) return false;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    return earliestOverdueDate!.isBefore(today);
  }
}
