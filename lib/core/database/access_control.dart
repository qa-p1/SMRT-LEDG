import '../constants/accounting_constants.dart';
import '../models/invoice.dart';
import '../models/ledger_entry.dart';
import '../models/vault_entities.dart';
import 'ledger_database.dart';

/// What the profile in use must be allowed to do before an action runs.
///
/// Every flag that is set must be granted. [partyIds], [branchId], [voucherType], [voucherId] and
/// [invoiceId] say what the action touches, so limits to certain parties, branches and voucher
/// types are checked too. A [voucherId] is looked up, so a caller cannot forget its party.
class Access {
  final bool create;
  final bool edit;
  final bool delete;
  final bool export;
  final bool settings;
  final bool owner;
  final bool balances;
  final bool profit;

  /// The result covers the whole business, so a profile limited to some parties may not see it.
  final bool wholeBusiness;
  final List<String> partyIds;
  final String? branchId;
  final VoucherType? voucherType;
  final String? voucherId;
  final String? invoiceId;

  const Access({
    this.create = false,
    this.edit = false,
    this.delete = false,
    this.export = false,
    this.settings = false,
    this.owner = false,
    this.balances = false,
    this.profit = false,
    this.wholeBusiness = false,
    this.partyIds = const [],
    this.branchId,
    this.voucherType,
    this.voucherId,
    this.invoiceId,
  });
}

extension AccessLimits on ProfilePermissions {
  /// True when this profile only sees part of the books.
  bool get isLimited =>
      !canView ||
      restrictedPartyIds.isNotEmpty ||
      restrictedBranchIds.isNotEmpty ||
      restrictedVoucherTypes.isNotEmpty;

  bool allowsParty(String? partyId) =>
      partyId == null ||
      partyId.isEmpty ||
      restrictedPartyIds.isEmpty ||
      restrictedPartyIds.contains(partyId);
}

/// Checks on what the profile in use may do and see.
///
/// Profiles share one device and one file password. They decide who does what inside the app; they
/// do not hide data from someone who has the file password and another tool.
extension AccessControl on LedgerDatabase {
  /// The profile in use, or null when nobody has been chosen yet. Never falls back to the owner.
  VaultProfile? getActiveProfileRecord() {
    for (final p in getProfiles()) {
      if (p.id == activeProfileId) return p;
    }
    return null;
  }

  /// Throws [PermissionDeniedException] unless the profile in use may do [need].
  void authorize(Access need) {
    final p = getActiveProfileRecord();
    if (p == null) {
      throw const PermissionDeniedException('Choose who is using this file first.');
    }
    if (p.isOwner) return;
    final perm = p.permissions;
    Never deny(String what) =>
        throw PermissionDeniedException('"${p.name}" (${p.role.label}) may not $what.');

    if (need.owner) deny('do this. Only an owner can');
    if (need.create && !perm.canCreate) deny('add entries');
    if (need.edit && !perm.canEdit) deny('edit');
    if (need.delete && !perm.canDelete) deny('delete');
    if (need.settings && !perm.canManageSettings) deny('change settings');
    if (need.export && !perm.canExport) deny('export');
    if (need.balances && !perm.canViewBalances) deny('see balances');
    if (need.profit && !perm.canViewProfit) deny('see profit');
    if (need.wholeBusiness && perm.isLimited) {
      deny('see totals for the whole business, because this profile is limited to part of it');
    }
    if (!need.partyIds.every(perm.allowsParty)) deny('work with this party');
    if ((need.branchId ?? '').isNotEmpty &&
        perm.restrictedBranchIds.isNotEmpty &&
        !perm.restrictedBranchIds.contains(need.branchId)) {
      deny('work in this branch');
    }
    final type = need.voucherType;
    if (type != null &&
        perm.restrictedVoucherTypes.isNotEmpty &&
        !perm.restrictedVoucherTypes.contains(type.value)) {
      deny('use ${type.label} entries');
    }
    if (need.invoiceId != null) {
      final bill = getInvoiceById(need.invoiceId!);
      if (bill != null && visibleBills([bill]).isEmpty) deny('work with ${bill.invoiceNo}');
    }
    for (final v in _touchedVouchers(need)) {
      if (!_canSee(p, v)) deny('work with ${v.voucherNo}');
    }
  }

  bool canSeeEntry(LedgerEntry v) {
    final p = getActiveProfileRecord();
    return p != null && _canSee(p, v);
  }

  /// Keeps only the entries the profile in use may see.
  List<LedgerEntry> visibleEntries(List<LedgerEntry> all) {
    final p = getActiveProfileRecord();
    if (p == null) return const [];
    if (p.isOwner || !p.permissions.isLimited) return all;
    return all.where((v) => _canSee(p, v)).toList();
  }

  /// Keeps only the bills, quotes and orders the profile in use may see.
  List<Invoice> visibleBills(List<Invoice> all) {
    final p = getActiveProfileRecord();
    if (p == null) return const [];
    if (p.isOwner || !p.permissions.isLimited) return all;
    final perm = p.permissions;
    final own = perm.canView
        ? const <String>{}
        : {
            for (final r in db.select(
              "SELECT entity_id FROM entity_versions WHERE entity_type = 'invoice' AND version = 1 AND changed_by_profile_id = ?;",
              [p.id],
            ))
              r['entity_id'] as String,
          };
    return [
      for (final b in all)
        if ((perm.canView || own.contains(b.id)) &&
            perm.allowsParty(b.partyId) &&
            (perm.restrictedBranchIds.isEmpty || perm.restrictedBranchIds.contains(b.branchId)) &&
            (perm.restrictedVoucherTypes.isEmpty ||
                perm.restrictedVoucherTypes.contains(b.invoiceType.value)))
          b,
    ];
  }

  /// The branch a new entry goes to. A profile limited to one branch always posts there; one
  /// limited to several must say which.
  String? branchForNewEntry(String? requested) {
    final p = getActiveProfileRecord();
    final allowed = p == null || p.isOwner ? const <String>[] : p.permissions.restrictedBranchIds;
    if ((requested ?? '').isNotEmpty || allowed.isEmpty) return requested;
    if (allowed.length == 1) return allowed.single;
    throw const PermissionDeniedException('Choose a branch for this entry.');
  }

  static bool _canSee(VaultProfile p, LedgerEntry v) {
    if (p.isOwner) return true;
    final perm = p.permissions;
    return (perm.canView || v.createdByProfileId == p.id) &&
        perm.allowsParty(v.partyId) &&
        // An entry with several lines may be about other parties too.
        (perm.restrictedPartyIds.isEmpty || !v.hasOwnLines || v.partyId != null) &&
        (perm.restrictedBranchIds.isEmpty || perm.restrictedBranchIds.contains(v.branchId)) &&
        (perm.restrictedVoucherTypes.isEmpty ||
            perm.restrictedVoucherTypes.contains(v.voucherType.value));
  }

  /// The entry itself, plus every other entry on the same bill.
  List<LedgerEntry> _touchedVouchers(Access need) {
    final rows = need.voucherId != null
        ? db.select(
            'SELECT * FROM vouchers WHERE id = ?1 OR invoice_id = '
            "(SELECT NULLIF(invoice_id, '') FROM vouchers WHERE id = ?1);",
            [need.voucherId],
          )
        : need.invoiceId != null
            ? db.select('SELECT * FROM vouchers WHERE invoice_id = ?;', [need.invoiceId])
            : const <Map<String, Object?>>[];
    return rows.map(LedgerEntry.fromRow).toList();
  }
}
