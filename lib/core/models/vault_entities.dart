import 'dart:convert';

import '../constants/accounting_constants.dart';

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
    this.restrictedBranchIds = const [],
    this.restrictedVoucherTypes = const [],
  });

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
        if (map is Map<String, dynamic>) {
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
      closedAt: row['closed_at'] != null && (row['closed_at'] as String).isNotEmpty
          ? DateTime.tryParse(row['closed_at'] as String)
          : null,
      closedByProfileId: row['closed_by_profile_id'] as String?,
    );
  }
}
