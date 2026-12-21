import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/constants/accounting_constants.dart';
import '../../core/constants/indian_states.dart';
import '../../core/database/ledger_database.dart';
import '../../core/models/money.dart';
import '../../core/state/ledger_controller.dart';
import '../../core/utils/date_helpers.dart';
import '../sheets/vault_security_sheets.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';

/// Vault Portability, v2 Argon2id/DEK Controls, GST Master Toggle,
/// Simple vs Accountant Mode, Chart of Accounts, Period Lock & FY Close,
/// Recycle Bin, Business Profile, Appearance, and Audit Log Screen.
class VaultSettingsScreen extends StatefulWidget {
  const VaultSettingsScreen({super.key});

  @override
  State<VaultSettingsScreen> createState() => _VaultSettingsScreenState();
}

class _VaultSettingsScreenState extends State<VaultSettingsScreen> {
  final _nameCtrl = TextEditingController();
  final _ownerCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _addressCtrl = TextEditingController();
  final _cityCtrl = TextEditingController();
  final _gstinCtrl = TextEditingController();
  final _panCtrl = TextEditingController();
  final _udyamCtrl = TextEditingController();
  final _upiCtrl = TextEditingController();
  final _termsCtrl = TextEditingController();

  String? _stateCode;
  bool _loaded = false;
  bool _savingProfile = false;
  bool _showCoa = false;

  void _syncFromController(LedgerController ctrl) {
    final p = ctrl.profile;
    _nameCtrl.text = p.businessName;
    _ownerCtrl.text = p.ownerName;
    _phoneCtrl.text = p.phone;
    _emailCtrl.text = p.email;
    _addressCtrl.text = p.address;
    _cityCtrl.text = p.city;
    _gstinCtrl.text = p.gstin;
    _panCtrl.text = p.pan;
    _udyamCtrl.text = p.udyamNo;
    _upiCtrl.text = p.upiId;
    _termsCtrl.text = p.termsAndNotes;
    _stateCode = p.stateCode.isNotEmpty ? p.stateCode : null;
    _loaded = true;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _ownerCtrl.dispose();
    _phoneCtrl.dispose();
    _emailCtrl.dispose();
    _addressCtrl.dispose();
    _cityCtrl.dispose();
    _gstinCtrl.dispose();
    _panCtrl.dispose();
    _udyamCtrl.dispose();
    _upiCtrl.dispose();
    _termsCtrl.dispose();
    super.dispose();
  }

  Future<void> _saveProfile(LedgerController ctrl) async {
    if (_nameCtrl.text.trim().isEmpty) {
      showSmrtSnack(context, 'Business name cannot be empty.', isError: true);
      return;
    }
    if (ctrl.gstEnabled &&
        _gstinCtrl.text.trim().isNotEmpty &&
        !GstinValidator.isValid(_gstinCtrl.text)) {
      showSmrtSnack(context, 'Invalid 15-character GSTIN format.', isError: true);
      return;
    }
    setState(() => _savingProfile = true);
    try {
      await ctrl.updateBusinessProfile(
        ctrl.profile.copyWith(
          businessName: _nameCtrl.text.trim(),
          ownerName: _ownerCtrl.text.trim(),
          phone: _phoneCtrl.text.trim(),
          email: _emailCtrl.text.trim(),
          address: _addressCtrl.text.trim(),
          city: _cityCtrl.text.trim(),
          stateCode: _stateCode ?? '',
          gstin: _gstinCtrl.text.trim().toUpperCase(),
          pan: _panCtrl.text.trim().toUpperCase(),
          udyamNo: _udyamCtrl.text.trim().toUpperCase(),
          upiId: _upiCtrl.text.trim(),
          termsAndNotes: _termsCtrl.text.trim(),
        ),
      );
      if (mounted) {
        showSmrtSnack(context, 'Business profile saved & encrypted.');
      }
    } finally {
      if (mounted) setState(() => _savingProfile = false);
    }
  }

  Future<void> _regenerateRecoveryKeyFlow(
    BuildContext context,
    LedgerController ctrl,
  ) async {
    final passCtrl = TextEditingController();
    final pass = await showDialog<String>(
      context: context,
      builder: (dCtx) => AlertDialog(
        title: const Text('Regenerate 24-Word Recovery Key'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Enter your current master password to wrap your 256-bit data key with a brand new 24-word recovery key. Previous recovery words will stop working immediately.',
            ),
            const SizedBox(height: 12),
            TextField(
              controller: passCtrl,
              obscureText: true,
              decoration: const InputDecoration(labelText: 'Master Password'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dCtx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dCtx, passCtrl.text),
            child: const Text('Generate Key'),
          ),
        ],
      ),
    );
    passCtrl.dispose();
    if (pass == null || pass.isEmpty || !context.mounted) return;
    try {
      final phrase = await ctrl.regenerateRecoveryKey(pass);
      if (context.mounted) {
        await showSmrtSheet(
          context: context,
          maxDialogWidth: 520,
          builder: (_) => RecoveryKeyRevealSheet(
            recoveryPhrase: phrase,
            vaultName: ctrl.profile.businessName,
          ),
        );
      }
    } catch (e) {
      if (context.mounted) {
        showSmrtSnack(context, 'Could not regenerate recovery key: $e',
            isError: true);
      }
    }
  }

  Future<void> _showAddAccountDialog(
    BuildContext context,
    LedgerController ctrl,
  ) async {
    final codeCtrl = TextEditingController();
    final nameCtrl = TextEditingController();
    final subGroupCtrl = TextEditingController();
    var selectedGroup = AccountGroup.expenses;

    final saved = await showDialog<bool>(
      context: context,
      builder: (dCtx) => StatefulBuilder(
        builder: (dCtx, setDlg) => AlertDialog(
          title: const Text('Add Chart of Accounts Head'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: codeCtrl,
                decoration: const InputDecoration(
                  labelText: 'Account Code *',
                  hintText: 'e.g. 5120',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: nameCtrl,
                decoration: const InputDecoration(
                  labelText: 'Account Name *',
                  hintText: 'e.g. Warehouse Packaging Expense',
                ),
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<AccountGroup>(
                initialValue: selectedGroup,
                decoration: const InputDecoration(labelText: 'Account Group'),
                items: AccountGroup.values
                    .map((g) => DropdownMenuItem(value: g, child: Text(g.label)))
                    .toList(),
                onChanged: (v) =>
                    setDlg(() => selectedGroup = v ?? AccountGroup.expenses),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: subGroupCtrl,
                decoration: const InputDecoration(
                  labelText: 'Sub-Group (Optional)',
                  hintText: 'e.g. Indirect Expenses',
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dCtx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dCtx, true),
              child: const Text('Add Account'),
            ),
          ],
        ),
      ),
    );
    if (saved == true &&
        codeCtrl.text.trim().isNotEmpty &&
        nameCtrl.text.trim().isNotEmpty) {
      await ctrl.saveLedgerAccount(
        code: codeCtrl.text.trim(),
        name: nameCtrl.text.trim(),
        group: selectedGroup,
        subGroup: subGroupCtrl.text.trim(),
      );
      if (context.mounted) {
        showSmrtSnack(context, 'Added account ${nameCtrl.text.trim()}.');
      }
    }
    codeCtrl.dispose();
    nameCtrl.dispose();
    subGroupCtrl.dispose();
  }

  Future<void> _lockPeriodDialog(
    BuildContext context,
    LedgerController ctrl,
  ) async {
    final picked = await showDatePicker(
      context: context,
      initialDate: ctrl.profile.periodLockedUntil ?? DateTime.now(),
      firstDate: DateTime(2015),
      lastDate: DateTime(2040),
      helpText: 'Lock books up to date (entries on/before become read-only)',
    );
    if (picked == null || !context.mounted) return;
    await ctrl.lockPeriodUntil(picked, reason: 'GST / Period Close Lock');
    if (context.mounted) {
      showSmrtSnack(
        context,
        'Books locked through ${DateHelpers.shortDate.format(picked)}.',
      );
    }
  }

  Future<void> _unlockPeriodDialog(
    BuildContext context,
    LedgerController ctrl,
  ) async {
    final reasonCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (dCtx) => AlertDialog(
        title: const Text('Unlock Locked Period'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Unlocking requires the Owner profile and records a permanent audit entry. Enter the reason:',
            ),
            const SizedBox(height: 12),
            TextField(
              controller: reasonCtrl,
              decoration: const InputDecoration(
                labelText: 'Audit Reason *',
                hintText: 'e.g. CA audit adjustment for March GST',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dCtx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dCtx, true),
            child: const Text('Unlock Period'),
          ),
        ],
      ),
    );
    final reason = reasonCtrl.text.trim();
    reasonCtrl.dispose();
    if (ok != true || reason.isEmpty || !context.mounted) return;
    try {
      await ctrl.unlockPeriod(reason);
      if (context.mounted) {
        showSmrtSnack(context, 'Period lock lifted (audit-logged).');
      }
    } on FinancialIntegrityException catch (e) {
      if (context.mounted) showSmrtSnack(context, e.message, isError: true);
    }
  }

  Future<void> _purgeEntryDialog(
    BuildContext context,
    LedgerController ctrl,
    String entryId,
    String voucherNo,
  ) async {
    final confirmCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (dCtx) => AlertDialog(
        title: Text('Permanently Purge $voucherNo?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'This permanently deletes the entry from the Recycle Bin while keeping an immutable audit log record. Type PURGE below to confirm:',
            ),
            const SizedBox(height: 12),
            TextField(
              controller: confirmCtrl,
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(hintText: 'Type PURGE'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dCtx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: context.colors.debit),
            onPressed: () =>
                Navigator.pop(dCtx, confirmCtrl.text.trim() == 'PURGE'),
            child: const Text('Purge Permanently'),
          ),
        ],
      ),
    );
    confirmCtrl.dispose();
    if (ok == true && context.mounted) {
      await ctrl.purgeFromRecycleBin(entryId);
      if (context.mounted) {
        showSmrtSnack(context, '$voucherNo permanently purged (audit-logged).');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final c = context.colors;
    if (!_loaded) _syncFromController(ctrl);

    final vaultRef = ctrl.activeVaultRef;
    final meta = ctrl.vaultMeta;
    final counts = ctrl.vaultCounts;
    final auditLogs = ctrl.getAuditLogs();
    final recycleBin = ctrl.recycleBin;
    final coa = ctrl.chartOfAccounts;

    String fmt(Money v) {
      if (ctrl.privacyMode) return '${ctrl.profile.currencySymbol} ••••••';
      return v.format(
        symbol: ctrl.profile.currencySymbol,
        indianGrouping: ctrl.profile.indianNumbering,
      );
    }

    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        context.isMobile ? 16 : 28,
        context.isMobile ? 12 : 24,
        context.isMobile ? 16 : 28,
        96,
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 960),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Encrypted Vault & Settings',
                  style: Theme.of(context).textTheme.headlineMedium),
              Text(
                'Single source of truth .$kVaultFileExtension v2 portability, GST switch, Double-Entry COA, Period Locks & Recycle Bin',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 18),

              // 1. Active Encrypted Vault Portability & v2 Crypto Card
              SmrtSurface(
                color: c.brandSoft.withValues(alpha: 0.45),
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            color: c.brand,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Icon(LucideIcons.shieldCheck,
                              size: 22, color: c.brandOn),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                vaultRef?.fileName ??
                                    'active.$kVaultFileExtension',
                                style: SmrtTheme.mono(
                                  size: 14,
                                  weight: FontWeight.w600,
                                  color: c.brand,
                                ),
                              ),
                              Text(
                                '${DateHelpers.formatBytes(vaultRef?.sizeBytes ?? 0)} · Format v$kVaultFormatVersion · Argon2id (${ctrl.sessionKey?.kdfParams.memoryKiB ?? 32768} KiB, t=${ctrl.sessionKey?.kdfParams.iterations ?? 3}) + AES-256-GCM · Key ${ctrl.sessionKey?.keyFingerprint ?? ""}',
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                              if (meta != null)
                                Text(
                                  'Revision #${meta.revision} · Last saved on ${meta.lastSavedDevice} · ${DateHelpers.shortDate.format(meta.lastSavedAt.toLocal())}',
                                  style: Theme.of(context)
                                      .textTheme
                                      .bodySmall
                                      ?.copyWith(color: c.inkMuted),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        StatusTag(
                          label: '${counts['parties'] ?? 0} Parties',
                          fg: c.inkPrimary,
                          bg: c.surface,
                        ),
                        StatusTag(
                          label: '${counts['entries'] ?? 0} Vouchers',
                          fg: c.inkPrimary,
                          bg: c.surface,
                        ),
                        StatusTag(
                          label: '${counts['invoices'] ?? 0} Bills',
                          fg: c.inkPrimary,
                          bg: c.surface,
                        ),
                        StatusTag(
                          label: '${counts['journal_lines'] ?? 0} Journal Lines',
                          fg: c.brand,
                          bg: c.surface,
                        ),
                        StatusTag(
                          label: vaultRef?.canWriteOriginal == true
                              ? 'Direct Write-Back Active'
                              : 'Export Copy Mode',
                          fg: vaultRef?.canWriteOriginal == true
                              ? c.credit
                              : c.warning,
                          bg: c.surface,
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        FilledButton.icon(
                          onPressed: () async {
                            try {
                              final msg = await ctrl.exportEncryptedVaultCopy();
                              if (context.mounted) showSmrtSnack(context, msg);
                            } catch (e) {
                              if (context.mounted) {
                                showSmrtSnack(context, 'Export failed: $e',
                                    isError: true);
                              }
                            }
                          },
                          icon: const Icon(LucideIcons.share2, size: 16),
                          label: const Text('Export / Carry .smrtledg'),
                        ),
                        OutlinedButton.icon(
                          onPressed: () => showSmrtSheet(
                            context: context,
                            maxDialogWidth: 460,
                            builder: (_) => const ChangePasswordSheet(),
                          ),
                          icon: const Icon(LucideIcons.keyRound, size: 16),
                          label: const Text('Change Password'),
                        ),
                        OutlinedButton.icon(
                          onPressed: () =>
                              _regenerateRecoveryKeyFlow(context, ctrl),
                          icon: const Icon(LucideIcons.fileKey, size: 16),
                          label: const Text('Regenerate Recovery Key'),
                        ),
                        OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: c.debit,
                            side: BorderSide(
                                color: c.debit.withValues(alpha: 0.4)),
                          ),
                          onPressed: () => ctrl.lockVault(),
                          icon: const Icon(LucideIcons.lock, size: 16),
                          label: const Text('Lock & Switch Vault'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),

              // 2. GST Master Switch + Simple / Accountant Mode
              SmrtSurface(
                padding: const EdgeInsets.all(18),
                child: Column(
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            color:
                                ctrl.gstEnabled ? c.creditSoft : c.surfaceSubtle,
                            borderRadius: BorderRadius.circular(11),
                          ),
                          child: Icon(
                            LucideIcons.receiptIndianRupee,
                            size: 20,
                            color: ctrl.gstEnabled ? c.credit : c.inkMuted,
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'GST Accounting & Tax Billing',
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                              const SizedBox(height: 2),
                              Text(
                                ctrl.gstEnabled
                                    ? 'GST is ON — GSTIN fields, HSN/SAC, CGST+SGST/UTGST/IGST auto-split, and GSTR-1/ITC summaries are active.'
                                    : 'GST is OFF — Simple clean Khatabook & Bill of Supply mode. Historical GST data stays safely preserved.',
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 10),
                        Switch.adaptive(
                          value: ctrl.gstEnabled,
                          activeTrackColor: c.credit,
                          onChanged: (v) async {
                            await ctrl.toggleGstMode(v);
                            if (context.mounted) {
                              showSmrtSnack(
                                context,
                                v
                                    ? 'GST Mode enabled across billing & reports.'
                                    : 'GST Mode turned OFF (Simple Khata mode).',
                              );
                            }
                          },
                        ),
                      ],
                    ),
                    const Divider(height: 24),
                    Row(
                      children: [
                        Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            color: c.brandSoft,
                            borderRadius: BorderRadius.circular(11),
                          ),
                          child: Icon(
                            LucideIcons.scale,
                            size: 20,
                            color: c.brand,
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Accounting Experience Mode',
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                              const SizedBox(height: 2),
                              Text(
                                ctrl.accountingMode == AccountingMode.accountant
                                    ? 'Accountant Mode — Exposes Chart of Accounts, Journal Lines & Dr/Cr voucher heads.'
                                    : 'Simple Khata Mode — Clean You Gave / You Got language backed by the same balanced double-entry ledger.',
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 10),
                        SegmentedButton<AccountingMode>(
                          segments: const [
                            ButtonSegment(
                              value: AccountingMode.simple,
                              label: Text('Simple'),
                            ),
                            ButtonSegment(
                              value: AccountingMode.accountant,
                              label: Text('Accountant'),
                            ),
                          ],
                          selected: {ctrl.accountingMode},
                          onSelectionChanged: (s) =>
                              ctrl.setAccountingMode(s.first),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),

              // 3. Period Lock & Financial Years (§3.6)
              SmrtSurface(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SectionHeader(
                      title: 'Financial Years & Period Lock',
                      subtitle: ctrl.profile.periodLockedUntil != null
                          ? 'Locked through ${DateHelpers.shortDate.format(ctrl.profile.periodLockedUntil!)} — entries on or before are read-only'
                          : 'Active FY ${ctrl.profile.financialYear} · Books currently unlocked',
                      trailing: Wrap(
                        spacing: 8,
                        children: [
                          if (ctrl.profile.periodLockedUntil != null)
                            OutlinedButton.icon(
                              onPressed: () => _unlockPeriodDialog(context, ctrl),
                              icon: const Icon(LucideIcons.lockOpen, size: 15),
                              label: const Text('Unlock'),
                            ),
                          FilledButton.tonalIcon(
                            onPressed: () => _lockPeriodDialog(context, ctrl),
                            icon: const Icon(LucideIcons.lock, size: 15),
                            label: const Text('Lock Up To Date'),
                          ),
                        ],
                      ),
                    ),
                    if (ctrl.financialYears.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: ctrl.financialYears.map((fy) {
                          return Chip(
                            avatar: Icon(
                              fy.isClosed
                                  ? LucideIcons.lock
                                  : LucideIcons.calendar,
                              size: 14,
                              color: fy.isClosed ? c.warning : c.brand,
                            ),
                            label: Text(
                              'FY ${fy.label}${fy.isClosed ? " (Closed)" : " (Open)"}',
                            ),
                            onDeleted: fy.isClosed
                                ? null
                                : () async {
                                    await ctrl.closeFinancialYear(fy.label);
                                    if (context.mounted) {
                                      showSmrtSnack(
                                        context,
                                        'FY ${fy.label} closed & balances carried forward.',
                                      );
                                    }
                                  },
                            deleteIcon: const Icon(LucideIcons.archive, size: 14),
                            deleteButtonTooltipMessage: 'Close Financial Year',
                          );
                        }).toList(),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 16),

              // 4. Chart of Accounts (§3.7)
              SmrtSurface(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SectionHeader(
                      title: 'Chart of Accounts (${coa.length} Heads)',
                      subtitle:
                          'Indian double-entry ledger template — every voucher posts balanced Dr = Cr journal lines',
                      trailing: Wrap(
                        spacing: 8,
                        children: [
                          OutlinedButton.icon(
                            onPressed: () => _showAddAccountDialog(context, ctrl),
                            icon: const Icon(LucideIcons.plus, size: 15),
                            label: const Text('Add Head'),
                          ),
                          TextButton(
                            onPressed: () =>
                                setState(() => _showCoa = !_showCoa),
                            child: Text(_showCoa ? 'Hide' : 'Inspect'),
                          ),
                        ],
                      ),
                    ),
                    if (_showCoa) ...[
                      const SizedBox(height: 10),
                      ...coa.map(
                        (a) => Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Row(
                            children: [
                              SizedBox(
                                width: 58,
                                child: Text(a.code,
                                    style: SmrtTheme.mono(
                                        size: 11.5, color: c.brand)),
                              ),
                              Expanded(
                                child: Text(
                                  a.name,
                                  style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                      fontSize: 13),
                                ),
                              ),
                              StatusTag(
                                label: a.group.label,
                                fg: c.inkSecondary,
                                bg: c.surfaceSubtle,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 16),

              // 5. Recycle Bin (§3.2 Non-destructive soft delete)
              SmrtSurface(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SectionHeader(
                      title: 'Recycle Bin (${recycleBin.length})',
                      subtitle:
                          'Soft-deleted vouchers are excluded from balances and can be restored anytime',
                    ),
                    const SizedBox(height: 10),
                    if (recycleBin.isEmpty)
                      Text(
                        'Recycle Bin is empty. No deleted entries.',
                        style: Theme.of(context).textTheme.bodySmall,
                      )
                    else
                      ...recycleBin.map(
                        (e) => ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(
                            '${e.voucherNo} · ${e.partyName ?? e.category} · ${fmt(e.amount)}',
                            style: const TextStyle(
                                fontWeight: FontWeight.w600, fontSize: 13.5),
                          ),
                          subtitle: Text(
                            'Deleted ${e.deletedAt != null ? DateHelpers.shortDate.format(e.deletedAt!) : ""} · ${(e.deleteReason ?? "").isNotEmpty ? e.deleteReason : "Soft deleted"}',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                          trailing: Wrap(
                            spacing: 6,
                            children: [
                              OutlinedButton(
                                onPressed: () async {
                                  await ctrl.restoreLedgerEntry(e.id);
                                  if (context.mounted) {
                                    showSmrtSnack(context,
                                        'Restored ${e.voucherNo} to ledger.');
                                  }
                                },
                                child: const Text('Restore'),
                              ),
                              TextButton(
                                style: TextButton.styleFrom(
                                    foregroundColor: c.debit),
                                onPressed: () => _purgeEntryDialog(
                                    context, ctrl, e.id, e.voucherNo),
                                child: const Text('Purge'),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 16),

              // 6. Appearance & Numbering Preferences
              SmrtSurface(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Appearance & Formatting',
                        style: Theme.of(context).textTheme.titleMedium),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 16,
                      runSpacing: 12,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        SegmentedButton<ThemeMode>(
                          segments: const [
                            ButtonSegment(
                              value: ThemeMode.light,
                              icon: Icon(LucideIcons.sun, size: 15),
                              label: Text('Light'),
                            ),
                            ButtonSegment(
                              value: ThemeMode.dark,
                              icon: Icon(LucideIcons.moon, size: 15),
                              label: Text('Dark'),
                            ),
                            ButtonSegment(
                              value: ThemeMode.system,
                              icon: Icon(LucideIcons.monitor, size: 15),
                              label: Text('System'),
                            ),
                          ],
                          selected: {ctrl.themeMode},
                          onSelectionChanged: (s) => ctrl.setThemeMode(s.first),
                        ),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Switch.adaptive(
                              value: ctrl.profile.indianNumbering,
                              activeTrackColor: c.brand,
                              onChanged: (v) => ctrl.updateBusinessProfile(
                                ctrl.profile.copyWith(indianNumbering: v),
                              ),
                            ),
                            const SizedBox(width: 6),
                            const Text(
                              'Indian Numbering (₹1,23,456)',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),

              // 7. Business Profile Form
              SmrtSurface(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SectionHeader(
                      title: 'Business Profile & Invoice Details',
                      subtitle:
                          'Appears on PDF statements, invoices & UPI payment reminders',
                      trailing: FilledButton(
                        onPressed:
                            _savingProfile ? null : () => _saveProfile(ctrl),
                        child:
                            Text(_savingProfile ? 'Saving...' : 'Save Changes'),
                      ),
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: _nameCtrl,
                      decoration: const InputDecoration(
                          labelText: 'Business / Trade Name'),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _ownerCtrl,
                            decoration:
                                const InputDecoration(labelText: 'Owner Name'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextField(
                            controller: _phoneCtrl,
                            decoration:
                                const InputDecoration(labelText: 'Phone'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _cityCtrl,
                            decoration:
                                const InputDecoration(labelText: 'City'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: DropdownButtonFormField<String>(
                            initialValue: _stateCode,
                            isExpanded: true,
                            decoration:
                                const InputDecoration(labelText: 'State / UT'),
                            items: kIndianStates
                                .map((s) => DropdownMenuItem(
                                    value: s.code,
                                    child: Text(s.displayLabel,
                                        overflow: TextOverflow.ellipsis)))
                                .toList(),
                            onChanged: (v) => setState(() => _stateCode = v),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _addressCtrl,
                      decoration: const InputDecoration(labelText: 'Address'),
                    ),
                    if (ctrl.gstEnabled) ...[
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _gstinCtrl,
                              textCapitalization: TextCapitalization.characters,
                              decoration:
                                  const InputDecoration(labelText: 'GSTIN'),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: TextField(
                              controller: _panCtrl,
                              textCapitalization: TextCapitalization.characters,
                              decoration:
                                  const InputDecoration(labelText: 'PAN'),
                            ),
                          ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _upiCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Business UPI ID',
                              hintText: 'myshop@okhdfcbank',
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextField(
                            controller: _udyamCtrl,
                            textCapitalization: TextCapitalization.characters,
                            decoration: const InputDecoration(
                              labelText: 'Udyam / MSME No',
                              hintText: 'UDYAM-MH-00-0000000',
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _termsCtrl,
                      maxLines: 2,
                      decoration: const InputDecoration(
                        labelText: 'Default Invoice Terms & Footer Note',
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),

              // 8. SQLite Vault Audit Log
              SmrtSurface(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SectionHeader(
                      title: 'Encrypted Vault Audit Trail',
                      subtitle:
                          'Every create, edit, soft-delete, restore, period lock & key event stamped with active profile',
                    ),
                    const SizedBox(height: 10),
                    ...auditLogs.take(15).map(
                          (log) => Padding(
                            padding: const EdgeInsets.symmetric(vertical: 5),
                            child: Row(
                              children: [
                                StatusTag(
                                  label: log.eventType,
                                  fg: c.brand,
                                  bg: c.brandSoft,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    '${log.profileName}: ${log.summary}',
                                    style:
                                        Theme.of(context).textTheme.bodySmall,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  DateHelpers.compactDate.format(log.createdAt),
                                  style: SmrtTheme.mono(
                                      size: 10.5, color: c.inkMuted),
                                ),
                              ],
                            ),
                          ),
                        ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
