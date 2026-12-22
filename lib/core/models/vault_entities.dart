import 'dart:convert';
import 'dart:typed_data';

import '../constants/accounting_constants.dart';
import 'money.dart';
import 'open_item.dart';
import 'party.dart';

/// Granular permissions for local shared-device PIN profiles (§3.2 & §4 Phase 2).
class ProfilePermissions {
  final bool canView;
  final bool canCreate;
  final bool canEdit;
  final bool canDelete;
  final bool canViewBalances;
  final bool canViewProfit;
  final bool canExport;
  final bool canManageSettings;
  final bool canApproveExpenses;
  final bool canUnlockPeriods;
  final List<String> restrictedPartyIds;
  final List<String> restrictedBranchIds;
  final List<String> restrictedVoucherTypes;

  const ProfilePermissions({
    this.canView = true,
    this.canCreate = true,
    this.canEdit = true,
    this.canDelete = false,
    this.canViewBalances = true,
    this.canViewProfit = true,
    this.canExport = true,
    this.canManageSettings = false,
    this.canApproveExpenses = false,
    this.canUnlockPeriods = false,
    this.restrictedPartyIds = const [],
    this.restrictedBranchIds = const [],
    this.restrictedVoucherTypes = const [],
  });

  ProfilePermissions copyWith({
    bool? canView,
    bool? canCreate,
    bool? canEdit,
    bool? canDelete,
    bool? canViewBalances,
    bool? canViewProfit,
    bool? canExport,
    bool? canManageSettings,
    bool? canApproveExpenses,
    bool? canUnlockPeriods,
    List<String>? restrictedPartyIds,
    List<String>? restrictedBranchIds,
    List<String>? restrictedVoucherTypes,
  }) =>
      ProfilePermissions(
        canView: canView ?? this.canView,
        canCreate: canCreate ?? this.canCreate,
        canEdit: canEdit ?? this.canEdit,
        canDelete: canDelete ?? this.canDelete,
        canViewBalances: canViewBalances ?? this.canViewBalances,
        canViewProfit: canViewProfit ?? this.canViewProfit,
        canExport: canExport ?? this.canExport,
        canManageSettings: canManageSettings ?? this.canManageSettings,
        canApproveExpenses: canApproveExpenses ?? this.canApproveExpenses,
        canUnlockPeriods: canUnlockPeriods ?? this.canUnlockPeriods,
        restrictedPartyIds: restrictedPartyIds ?? this.restrictedPartyIds,
        restrictedBranchIds: restrictedBranchIds ?? this.restrictedBranchIds,
        restrictedVoucherTypes: restrictedVoucherTypes ?? this.restrictedVoucherTypes,
      );

  /// Nothing allowed. Used while nobody has been chosen.
  static const none = ProfilePermissions(
    canView: false,
    canCreate: false,
    canEdit: false,
    canViewBalances: false,
    canViewProfit: false,
    canExport: false,
  );

  static ProfilePermissions defaultsForRole(ProfileRole role) {
    switch (role) {
      case ProfileRole.owner:
        return const ProfilePermissions(
          canView: true,
          canCreate: true,
          canEdit: true,
          canDelete: true,
          canViewBalances: true,
          canViewProfit: true,
          canExport: true,
          canManageSettings: true,
          canApproveExpenses: true,
          canUnlockPeriods: true,
        );
      case ProfileRole.partner:
        return const ProfilePermissions(
          canView: true,
          canCreate: true,
          canEdit: true,
          canDelete: true,
          canViewBalances: true,
          canViewProfit: true,
          canExport: true,
          canManageSettings: true,
          canApproveExpenses: true,
          canUnlockPeriods: false,
        );
      case ProfileRole.accountant:
        return const ProfilePermissions(
          canView: true,
          canCreate: true,
          canEdit: true,
          canDelete: false,
          canViewBalances: true,
          canViewProfit: true,
          canExport: true,
          canManageSettings: false,
          canApproveExpenses: false,
          canUnlockPeriods: false,
        );
      case ProfileRole.staff:
        return const ProfilePermissions(
          canView: true,
          canCreate: true,
          canEdit: false,
          canDelete: false,
          canViewBalances: true,
          canViewProfit: false,
          canExport: false,
          canManageSettings: false,
          canApproveExpenses: false,
          canUnlockPeriods: false,
        );
      case ProfileRole.readOnly:
        return const ProfilePermissions(
          canView: true,
          canCreate: false,
          canEdit: false,
          canDelete: false,
          canViewBalances: true,
          canViewProfit: false,
          canExport: false,
          canManageSettings: false,
          canApproveExpenses: false,
          canUnlockPeriods: false,
        );
      case ProfileRole.custom:
        return const ProfilePermissions();
    }
  }

  Map<String, dynamic> toJson() => {
        'canView': canView,
        'canCreate': canCreate,
        'canEdit': canEdit,
        'canDelete': canDelete,
        'canViewBalances': canViewBalances,
        'canViewProfit': canViewProfit,
        'canExport': canExport,
        'canManageSettings': canManageSettings,
        'canApproveExpenses': canApproveExpenses,
        'canUnlockPeriods': canUnlockPeriods,
        'restrictedPartyIds': restrictedPartyIds,
        'restrictedBranchIds': restrictedBranchIds,
        'restrictedVoucherTypes': restrictedVoucherTypes,
      };

  factory ProfilePermissions.fromJson(Map<String, dynamic> m) {
    return ProfilePermissions(
      canView: (m['canView'] as bool?) ?? true,
      canCreate: (m['canCreate'] as bool?) ?? true,
      canEdit: (m['canEdit'] as bool?) ?? false,
      canDelete: (m['canDelete'] as bool?) ?? false,
      canViewBalances: (m['canViewBalances'] as bool?) ?? true,
      canViewProfit: (m['canViewProfit'] as bool?) ?? false,
      canExport: (m['canExport'] as bool?) ?? false,
      canManageSettings: (m['canManageSettings'] as bool?) ?? false,
      canApproveExpenses: (m['canApproveExpenses'] as bool?) ?? false,
      canUnlockPeriods: (m['canUnlockPeriods'] as bool?) ?? false,
      restrictedPartyIds:
          (m['restrictedPartyIds'] as List?)?.cast<String>() ?? const [],
      restrictedBranchIds:
          (m['restrictedBranchIds'] as List?)?.cast<String>() ?? const [],
      restrictedVoucherTypes:
          (m['restrictedVoucherTypes'] as List?)?.cast<String>() ?? const [],
    );
  }
}

/// Local shared-device user profile inside a `.smrtledg` vault (NO cloud account).
class VaultProfile {
  final String id;
  final String name;
  final ProfileRole role;
  final bool hasPin;
  final ProfilePermissions permissions;
  final bool isActive;
  final DateTime createdAt;

  const VaultProfile({
    required this.id,
    required this.name,
    required this.role,
    required this.hasPin,
    required this.permissions,
    this.isActive = true,
    required this.createdAt,
  });

  bool get isOwner => role == ProfileRole.owner;

  factory VaultProfile.fromRow(Map<String, Object?> row) {
    final role = ProfileRole.fromValue(row['role'] as String?);
    ProfilePermissions perms = ProfilePermissions.defaultsForRole(role);
    final permRaw = row['permissions_json'] as String?;
    if (permRaw != null && permRaw.isNotEmpty) {
      try {
        final map = jsonDecode(permRaw);
        if (map is Map<String, dynamic> && map.isNotEmpty) {
          perms = ProfilePermissions.fromJson(map);
        }
      } catch (_) {}
    }
    return VaultProfile(
      id: row['id'] as String,
      name: row['name'] as String,
      role: role,
      hasPin: ((row['pin_hash'] as String?) ?? '').isNotEmpty,
      permissions: perms,
      isActive: ((row['is_active'] as num?)?.toInt() ?? 1) == 1,
      createdAt: DateTime.tryParse((row['created_at'] as String?) ?? '') ??
          DateTime.now(),
    );
  }
}

/// Immutable edit version record stored in `entity_versions` (§3.2).
class EntityVersion {
  final String id;
  final String entityType;
  final String entityId;
  final int version;
  final String snapshotJson;
  final DateTime changedAt;
  final String? changedByProfileId;
  final String changedByName;
  final String reason;

  const EntityVersion({
    required this.id,
    required this.entityType,
    required this.entityId,
    required this.version,
    required this.snapshotJson,
    required this.changedAt,
    this.changedByProfileId,
    required this.changedByName,
    required this.reason,
  });

  factory EntityVersion.fromRow(Map<String, Object?> row) {
    return EntityVersion(
      id: row['id'] as String,
      entityType: row['entity_type'] as String,
      entityId: row['entity_id'] as String,
      version: ((row['version'] as num?) ?? 1).toInt(),
      snapshotJson: (row['snapshot_json'] as String?) ?? '{}',
      changedAt: DateTime.tryParse((row['changed_at'] as String?) ?? '') ??
          DateTime.now(),
      changedByProfileId: row['changed_by_profile_id'] as String?,
      changedByName: (row['changed_by_name'] as String?) ?? 'Owner',
      reason: (row['reason'] as String?) ?? '',
    );
  }
}

/// Financial Year record supporting multi-FY books & year-end closing (§3.6).
class FinancialYearRecord {
  final String id;
  final String label;
  final DateTime startDate;
  final DateTime endDate;
  final bool isClosed;
  final DateTime? closedAt;
  final String? closedByProfileId;

  const FinancialYearRecord({
    required this.id,
    required this.label,
    required this.startDate,
    required this.endDate,
    this.isClosed = false,
    this.closedAt,
    this.closedByProfileId,
  });

  factory FinancialYearRecord.fromRow(Map<String, Object?> row) {
    return FinancialYearRecord(
      id: row['id'] as String,
      label: row['label'] as String,
      startDate: DateTime.tryParse((row['start_date'] as String?) ?? '') ??
          DateTime.now(),
      endDate: DateTime.tryParse((row['end_date'] as String?) ?? '') ??
          DateTime.now(),
      isClosed: ((row['is_closed'] as num?)?.toInt() ?? 0) == 1,
      closedAt:
          row['closed_at'] != null && (row['closed_at'] as String).isNotEmpty
              ? DateTime.tryParse(row['closed_at'] as String)
              : null,
      closedByProfileId: row['closed_by_profile_id'] as String?,
    );
  }
}

/// Optional business branch / location inside a single `.smrtledg` vault (§4 Phase 2).
class BranchRecord {
  final String id;
  final String name;
  final String code;
  final String address;
  final String stateCode;
  final bool isDefault;
  final bool isArchived;
  final DateTime createdAt;

  const BranchRecord({
    required this.id,
    required this.name,
    this.code = '',
    this.address = '',
    this.stateCode = '',
    this.isDefault = false,
    this.isArchived = false,
    required this.createdAt,
  });

  factory BranchRecord.fromRow(Map<String, Object?> row) {
    return BranchRecord(
      id: row['id'] as String,
      name: row['name'] as String,
      code: (row['code'] as String?) ?? '',
      address: (row['address'] as String?) ?? '',
      stateCode: (row['state_code'] as String?) ?? '',
      isDefault: ((row['is_default'] as num?)?.toInt() ?? 0) == 1,
      isArchived: ((row['is_archived'] as num?)?.toInt() ?? 0) == 1,
      createdAt: DateTime.tryParse((row['created_at'] as String?) ?? '') ??
          DateTime.now(),
    );
  }
}

/// Encrypted-at-rest attachment (bill photo, voice note, receipt PDF) stored inside SQLite.
class EntryAttachment {
  final String id;
  final String voucherId;
  final String fileName;
  final String mimeType;
  final String attachmentType; // 'photo', 'voice', 'document'
  final String dataBase64;
  final int sizeBytes;
  final DateTime createdAt;

  const EntryAttachment({
    required this.id,
    required this.voucherId,
    required this.fileName,
    required this.mimeType,
    required this.attachmentType,
    required this.dataBase64,
    required this.sizeBytes,
    required this.createdAt,
  });

  factory EntryAttachment.fromRow(Map<String, Object?> row) {
    return EntryAttachment(
      id: row['id'] as String,
      voucherId: row['voucher_id'] as String,
      fileName: (row['file_name'] as String?) ?? 'attachment',
      mimeType: (row['mime_type'] as String?) ?? 'application/octet-stream',
      attachmentType: (row['attachment_type'] as String?) ?? 'photo',
      dataBase64: (row['data_base64'] as String?) ?? '',
      sizeBytes: ((row['size_bytes'] as num?) ?? 0).toInt(),
      createdAt: DateTime.tryParse((row['created_at'] as String?) ?? '') ??
          DateTime.now(),
    );
  }
}

/// Reusable Khata entry template for frequent amounts/items (§4 Phase 2).
/// A photo, voice note or document that is about to be added to an entry.
class NewAttachment {
  final String fileName;
  final String mimeType;

  /// 'photo', 'voice' or 'document'.
  final String type;
  final Uint8List bytes;

  const NewAttachment({
    required this.fileName,
    required this.mimeType,
    required this.type,
    required this.bytes,
  });
}

class EntryTemplate {
  final String id;
  final String name;
  final VoucherType voucherType;
  final Money amount;
  final PaymentMode paymentMode;
  final String category;
  final String narration;
  final QtyMilli? quantity;
  final Money? unitRate;
  final String unit;
  final DateTime createdAt;

  const EntryTemplate({
    required this.id,
    required this.name,
    required this.voucherType,
    required this.amount,
    this.paymentMode = PaymentMode.cash,
    this.category = 'General',
    this.narration = '',
    this.quantity,
    this.unitRate,
    this.unit = 'PCS',
    required this.createdAt,
  });

  factory EntryTemplate.fromRow(Map<String, Object?> row) {
    final qty = (row['qty_milli'] as num?)?.toInt();
    final rate = (row['rate_paise'] as num?)?.toInt();
    return EntryTemplate(
      id: row['id'] as String,
      name: row['name'] as String,
      voucherType: VoucherType.fromValue(row['voucher_type'] as String?),
      amount: Money.paise(((row['amount_paise'] as num?) ?? 0).toInt()),
      paymentMode: PaymentMode.fromValue(row['payment_mode'] as String?),
      category: (row['category'] as String?) ?? 'General',
      narration: (row['narration'] as String?) ?? '',
      quantity: qty != null && qty > 0 ? QtyMilli(qty) : null,
      unitRate: rate != null && rate > 0 ? Money.paise(rate) : null,
      unit: (row['unit'] as String?) ?? 'PCS',
      createdAt: DateTime.tryParse((row['created_at'] as String?) ?? '') ??
          DateTime.now(),
    );
  }
}

/// Recurring Khata schedule (e.g. daily milk supply, monthly maintenance) (§4 Phase 2).
class RecurringKhataRule {
  final String id;
  final String title;
  final String? partyId;
  final String? partyName;
  final VoucherType voucherType;
  final Money amount;
  final QtyMilli? quantity;
  final Money? unitRate;
  final String unit;
  final String frequency; // 'daily', 'weekly', 'monthly'
  final DateTime nextRunDate;

  /// For a monthly rule, the day of the month it is meant for. Shorter months use their last day.
  final int anchorDay;
  final DateTime? endDate;
  final PaymentMode paymentMode;
  final String? accountId;
  final String narration;

  /// What the expense or income is for. Empty for goods or money of a party.
  final String category;
  final bool isActive;
  final DateTime createdAt;

  const RecurringKhataRule({
    required this.id,
    required this.title,
    this.partyId,
    this.partyName,
    required this.voucherType,
    required this.amount,
    this.quantity,
    this.unitRate,
    this.unit = 'PCS',
    required this.frequency,
    required this.nextRunDate,
    required this.anchorDay,
    this.endDate,
    this.paymentMode = PaymentMode.credit,
    this.accountId,
    this.narration = '',
    this.category = '',
    this.isActive = true,
    required this.createdAt,
  });

  bool get isDueNow {
    final now = DateTime.now();
    final todayEnd = DateTime(now.year, now.month, now.day, 23, 59, 59);
    return isActive && !nextRunDate.isAfter(todayEnd);
  }

  factory RecurringKhataRule.fromRow(Map<String, Object?> row) {
    final qty = (row['qty_milli'] as num?)?.toInt();
    final rate = (row['rate_paise'] as num?)?.toInt();
    final next = DateTime.parse(row['next_run_date'] as String);
    return RecurringKhataRule(
      id: row['id'] as String,
      title: row['title'] as String,
      partyId: row['party_id'] as String?,
      partyName: row['party_name'] as String?,
      voucherType: VoucherType.fromValue(row['voucher_type'] as String?),
      amount: Money.paise(((row['amount_paise'] as num?) ?? 0).toInt()),
      quantity: qty != null && qty > 0 ? QtyMilli(qty) : null,
      unitRate: rate != null && rate > 0 ? Money.paise(rate) : null,
      unit: (row['unit'] as String?) ?? 'PCS',
      frequency: (row['frequency'] as String?) ?? 'monthly',
      nextRunDate: next,
      anchorDay: (row['anchor_day'] as int?) ?? next.day,
      endDate: DateTime.tryParse((row['end_date'] as String?) ?? ''),
      paymentMode: PaymentMode.fromValue(row['payment_mode'] as String?),
      accountId: row['account_id'] as String?,
      narration: (row['narration'] as String?) ?? '',
      category: (row['category'] as String?) ?? '',
      isActive: ((row['is_active'] as num?)?.toInt() ?? 1) == 1,
      createdAt: DateTime.tryParse((row['created_at'] as String?) ?? '') ??
          DateTime.now(),
    );
  }
}

/// What happened when due recurring entries were posted.
class RecurringPostResult {
  /// IDs of the new entries.
  final List<String> posted;

  /// Rules that could not be posted. Nothing was changed for them.
  final List<({RecurringKhataRule rule, String reason})> failed;

  const RecurringPostResult({required this.posted, required this.failed});
}

/// Collection call/visit log & Promise-to-Pay record for a party (§4 Phase 2).
class PartyFollowup {
  final String id;
  final String partyId;
  final String logType; // 'call', 'visit', 'whatsapp', 'promise'
  final String note;
  final Money promiseAmount;
  final DateTime? followUpDate;
  final String createdByProfile;
  final DateTime createdAt;

  const PartyFollowup({
    required this.id,
    required this.partyId,
    required this.logType,
    required this.note,
    this.promiseAmount = Money.zero,
    this.followUpDate,
    this.createdByProfile = 'Owner',
    required this.createdAt,
  });

  factory PartyFollowup.fromRow(Map<String, Object?> row) {
    return PartyFollowup(
      id: row['id'] as String,
      partyId: row['party_id'] as String,
      logType: (row['log_type'] as String?) ?? 'call',
      note: (row['note'] as String?) ?? '',
      promiseAmount:
          Money.paise(((row['promise_amount_paise'] as num?) ?? 0).toInt()),
      followUpDate: row['follow_up_date'] != null &&
              (row['follow_up_date'] as String).isNotEmpty
          ? DateTime.tryParse(row['follow_up_date'] as String)
          : null,
      createdByProfile: (row['created_by_profile'] as String?) ?? 'Owner',
      createdAt: DateTime.tryParse((row['created_at'] as String?) ?? '') ??
          DateTime.now(),
    );
  }
}

/// Derived payment reliability score for a party (§4 Phase 2).
class PartyPaymentScore {
  final int onTimePercent; // 0..100
  final int avgDelayDays; // >= 0
  final int evaluatedBills;

  const PartyPaymentScore({
    required this.onTimePercent,
    required this.avgDelayDays,
    required this.evaluatedBills,
  });

  String get ratingLabel {
    if (evaluatedBills == 0) return 'New Party';
    if (onTimePercent >= 85 && avgDelayDays <= 3) return 'Excellent';
    if (onTimePercent >= 65 && avgDelayDays <= 10) return 'Good';
    if (onTimePercent >= 40) return 'Moderate';
    return 'Slow Payer';
  }
}

/// Row in the offline "Collect Today" route-grouped collections list (§4 Phase 2).
class CollectTodayItem {
  final PartySummary summary;
  final int overdueDays;
  final PartyFollowup? latestFollowup;

  /// The last follow-up that set a date (a promise to pay, or a day to call again), unless a payment
  /// has come in since.
  final PartyFollowup? scheduled;

  const CollectTodayItem({
    required this.summary,
    required this.overdueDays,
    this.latestFollowup,
    this.scheduled,
  });

  /// The scheduled date is today or has passed.
  bool get isScheduledNow {
    final date = scheduled?.followUpDate;
    return date != null && !date.isAfter(DateTime.now());
  }

  /// How much to ask for: all of it, or only what is promised for now or past its due date.
  Money toCollect({required bool everything}) {
    if (everything) return summary.netBalance;
    final promised = isScheduledNow ? scheduled!.promiseAmount : Money.zero;
    final due = summary.overdueAmount > promised ? summary.overdueAmount : promised;
    // Due today, or a promise without an amount: ask for the balance.
    return due.isPositive && due < summary.netBalance ? due : summary.netBalance;
  }

  /// Something to collect today: a bill is due, or a promise is.
  bool get isDueNow {
    final due = summary.oldestUnpaidDueDate;
    return isScheduledNow || (due != null && !due.isAfter(DateTime.now()));
  }

  String get routeGroup =>
      summary.party.areaRoute.trim().isEmpty ? 'No area' : summary.party.areaRoute.trim();
}

/// One payment leg in a split payment voucher (e.g. ₹400 Cash + ₹600 UPI).
class SplitPaymentPart {
  final PaymentMode mode;
  final String accountId;
  final Money amount;
  final String referenceNo;

  const SplitPaymentPart({
    required this.mode,
    required this.accountId,
    required this.amount,
    this.referenceNo = '',
  });
}

/// Interest on one unpaid entry.
class InterestLine {
  final OpenItem item;
  final int days;
  final Money interest;

  const InterestLine({required this.item, required this.days, required this.interest});
}

/// What a party could be charged for paying late. It changes nothing until it is posted.
class PartyInterest {
  final String partyId;
  final RateBps annualRate;
  final int graceDays;
  final bool compoundMonthly;
  final DateTime asOf;
  final List<InterestLine> lines;

  const PartyInterest({
    required this.partyId,
    required this.annualRate,
    required this.graceDays,
    required this.compoundMonthly,
    required this.asOf,
    required this.lines,
  });

  Money get total => lines.fold(Money.zero, (t, l) => t + l.interest);
}
