import 'dart:async';

import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/models/app_look.dart';
import '../../core/constants/accounting_constants.dart';
import '../../core/constants/indian_states.dart';
import '../../core/device/due_reminders.dart';
import '../../core/storage/vault_file_store.dart';
import '../../core/state/ledger_controller.dart';
import '../../core/utils/date_helpers.dart';
import '../l10n/material.dart';
import '../sheets/app_parts_sheet.dart';
import '../sheets/custom_fields_sheet.dart';
import '../sheets/profiles_and_branches_sheets.dart';
import '../sheets/recurring_sheets.dart';
import '../sheets/vault_security_sheets.dart';
import '../theme/app_theme.dart';
import '../widgets/page_frame.dart';
import 'accounts_setup_screen.dart';
import 'backups_screen.dart';
import 'health_screen.dart';
import 'transfer_screen.dart';
import 'bill_settings_screen.dart';
import '../widgets/attachments.dart';
import '../widgets/common_widgets.dart';
import '../widgets/save_status_banner.dart';
import '../widgets/sheet_parts.dart';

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
  final _bankNameCtrl = TextEditingController();
  final _bankAccountCtrl = TextEditingController();
  final _bankIfscCtrl = TextEditingController();
  String _logo = '';
  String _signature = '';
  bool _reminders = false;

  /// What this device can ask for, such as "Face ID". Null when it cannot.
  String? _deviceLock;
  bool _opensWithDevice = false;

  String? _stateCode;
  bool _loaded = false;
  bool _savingProfile = false;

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
    _bankNameCtrl.text = p.bankName;
    _bankAccountCtrl.text = p.bankAccountNo;
    _bankIfscCtrl.text = p.bankIfsc;
    _logo = p.logoBase64;
    _signature = p.signatureBase64;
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
    _bankNameCtrl.dispose();
    _bankAccountCtrl.dispose();
    _bankIfscCtrl.dispose();
    super.dispose();
  }

  Future<void> _setReminders(LedgerController ctrl, bool on) => runWithFeedback(context, () async {
        final file = ctrl.activeVaultRef!.id;
        if (!on) {
          await dueReminders.turnOff(file);
        } else if (await dueReminders.turnOn(file)) {
          await dueReminders.update(file, ctrl.getDueCounts(days: DueReminders.daysAhead));
        } else {
          throw const FormatException(
            'Notifications are not allowed. You can allow them for SMRT Ledger in Settings.',
          );
        }
        if (mounted) setState(() => _reminders = on);
      });

  Future<void> _setOpensWithDevice(LedgerController ctrl, bool on) async {
    await runWithFeedback(context, () async {
      on ? await ctrl.turnOnDeviceOpening() : await ctrl.turnOffDeviceOpening(ctrl.activeVaultRef!);
    });
    await _readDeviceLock(ctrl);
  }

  Future<void> _readDeviceLock(LedgerController ctrl) async {
    final ref = ctrl.activeVaultRef;
    final lock = await ctrl.deviceLock();
    final on = ref != null && await ctrl.isDeviceOpeningOn(ref);
    if (mounted) {
      setState(() {
        _deviceLock = lock;
        _opensWithDevice = on;
      });
    }
  }

  Widget _peopleAndHabits(BuildContext context, LedgerController ctrl) {
    final c = context.colors;
    Widget row(IconData icon, String title, String subtitle, VoidCallback onTap) => ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Icon(icon, size: 20, color: c.brand),
          title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
          subtitle: Text(subtitle, style: Theme.of(context).textTheme.bodySmall),
          trailing: const Icon(LucideIcons.chevronRight, size: 16),
          onTap: onTap,
        );
    void open(Widget sheet) =>
        unawaited(showSmrtSheet<void>(context: context, builder: (_) => sheet));
    final (people, branches) = (ctrl.profiles.length, ctrl.branches.length);

    return SmrtSurface(
      padding: const EdgeInsets.fromLTRB(18, 8, 18, 8),
      child: Column(
        children: [
          row(
            LucideIcons.users,
            'People who use this file',
            people == 1 ? 'Only you. Add staff with their own PIN.' : '$people people',
            () => open(const ProfilesManagerSheet()),
          ),
          if (ctrl.canManageSettings)
            row(
              LucideIcons.store,
              'Branches',
              branches == 0 ? 'Not used' : '$branches in this file',
              () => open(const BranchesManagerSheet()),
            ),
          if (ctrl.canManageSettings)
            row(
              LucideIcons.printer,
              'Bills and GST',
              'Paper, numbers, GST rates, extra fields',
              () => unawaited(openPage<void>(context, const BillSettingsScreen())),
            ),
          if (ctrl.canManageSettings) ...[
            row(
              LucideIcons.layoutGrid,
              'Parts of the app',
              'Hide what you do not need, show staff and pay',
              () => open(const AppPartsSheet()),
            ),
            row(
              LucideIcons.textCursorInput,
              'Your own fields',
              'Extra details of parties and items',
              () => open(const CustomFieldsSheet()),
            ),
          ],
          row(
            LucideIcons.repeat,
            'Recurring entries and templates',
            '${ctrl.recurringRules.length} recurring · ${ctrl.entryTemplates.length} templates',
            () => open(const RecurringAndTemplatesSheet()),
          ),
          if (DueReminders.supported && ctrl.canViewBusinessTotals)
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              secondary: Icon(LucideIcons.bell, size: 20, color: c.brand),
              value: _reminders,
              activeTrackColor: c.brand,
              onChanged: (v) => _setReminders(ctrl, v),
              title: const Text(
                'Tell me when payments are due',
                style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
              ),
              subtitle: Text(
                'At 10 in the morning, set on this device. No names or amounts are shown.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          if (_deviceLock != null && ctrl.isOwner && !ctrl.isReadOnlySession)
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              secondary: Icon(LucideIcons.fingerprintPattern, size: 20, color: c.brand),
              value: _opensWithDevice,
              activeTrackColor: c.brand,
              onChanged: (v) => _setOpensWithDevice(ctrl, v),
              title: Text(
                'Open with $_deviceLock',
                style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
              ),
              subtitle: Text(
                'Only this file on this device. Whoever can unlock the device can then open it. The password is asked for every two weeks.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(LucideIcons.timer, size: 20, color: c.brand),
            title: const Text(
              'Lock when it is not used',
              style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
            ),
            trailing: DropdownButton<int>(
              value: ctrl.autoLockMinutes,
              underline: const SizedBox.shrink(),
              items: [
                for (final m in {1, 5, 15, 30, 60, 0, ctrl.autoLockMinutes})
                  DropdownMenuItem(
                    value: m,
                    child: Text(m == 0 ? 'Never' : 'After $m min', style: const TextStyle(fontSize: 13)),
                  ),
              ],
              onChanged: (m) => ctrl.setAutoLockMinutes(m ?? 15),
            ),
          ),
        ],
      ),
    );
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
    await runWithFeedback(context, success: 'Business details saved.', () {
      return ctrl.updateBusinessProfile(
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
          bankName: _bankNameCtrl.text.trim(),
          bankAccountNo: _bankAccountCtrl.text.trim(),
          bankIfsc: _bankIfscCtrl.text.trim(),
          logoBase64: _logo,
          signatureBase64: _signature,
        ),
      );
    });
    if (mounted) setState(() => _savingProfile = false);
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

  Future<void> _lockPeriodDialog(
    BuildContext context,
    LedgerController ctrl,
  ) async {
    final picked = await showDatePicker(
      context: context,
      initialDate: ctrl.profile.periodLockedUntil ?? DateTime.now(),
      firstDate: DateTime(2015),
      lastDate: DateTime(2040),
      helpText: tr('Lock books up to date (entries on/before become read-only)'),
    );
    if (picked == null || !context.mounted) return;
    await runWithFeedback(
      context,
      () => ctrl.lockPeriodUntil(picked, reason: 'GST / Period Close Lock'),
      success: 'Books locked through ${DateHelpers.shortDate.format(picked)}.',
    );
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
    if (ok != true || !context.mounted) return;
    if (reason.isEmpty) {
      showSmrtSnack(context, 'Enter a reason to unlock the period.', isError: true);
      return;
    }
    await runWithFeedback(
      context,
      () => ctrl.unlockPeriod(reason),
      success: 'Period lock lifted (audit-logged).',
    );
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
            onPressed: () => Navigator.pop(dCtx),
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
    if (ok == null || !context.mounted) return;
    if (!ok) {
      showSmrtSnack(context, 'Not deleted. Type PURGE in capitals to confirm.', isError: true);
      return;
    }
    await runWithFeedback(
      context,
      () => ctrl.purgeFromRecycleBin(entryId),
      success: '$voucherNo permanently purged (audit-logged).',
    );
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final c = context.colors;
    if (!_loaded) {
      _syncFromController(ctrl);
      final file = ctrl.activeVaultRef?.id;
      if (file != null) {
        unawaited(_readDeviceLock(ctrl));
        dueReminders.isOn(file).then((on) {
          if (mounted && on) setState(() => _reminders = true);
        });
      }
    }

    final vaultRef = ctrl.activeVaultRef;
    final meta = ctrl.vaultMeta;
    final counts = ctrl.vaultCounts;
    final auditLogs = ctrl.getAuditLogs();
    final recycleBin = ctrl.recycleBin;
    final quotes = ctrl.deletedQuotes;
    final coa = ctrl.chartOfAccounts;

    final fmt = ctrl.formatMoney;

    final modeSwitch = SegmentedButton<AccountingMode>(
      showSelectedIcon: false,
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
      onSelectionChanged: !ctrl.canManageSettings
          ? null
          : (s) => runWithFeedback(
                context,
                () => ctrl.setAccountingMode(s.first),
              ),
    );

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
              Text('Your file and settings',
                  style: Theme.of(context).textTheme.headlineMedium),
              Text(
                'Everything is kept in this one encrypted file. Copy it to carry your books.',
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
                                [
                                  DateHelpers.formatBytes(vaultRef?.sizeBytes ?? 0),
                                  if (meta != null)
                                    'saved ${DateHelpers.dateTime.format(meta.lastSavedAt.toLocal())}',
                                ].join(' · '),
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                              if (vaultRef != null)
                                Text(
                                  vaultRef.locationHint,
                                  style: Theme.of(context).textTheme.bodySmall,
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
                          label: '${counts['entries'] ?? 0} Entries',
                          fg: c.inkPrimary,
                          bg: c.surface,
                        ),
                        StatusTag(
                          label: '${counts['invoices'] ?? 0} Bills',
                          fg: c.inkPrimary,
                          bg: c.surface,
                        ),
                        StatusTag(
                          label: vaultRef?.canWriteOriginal == true
                              ? 'Saves into your file'
                              : 'Export needed after changes',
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
                        if (ctrl.canExport) FilledButton.icon(
                          onPressed: () => runWithFeedback(context, ctrl.exportEncryptedVaultCopy),
                          icon: const Icon(LucideIcons.share2, size: 16),
                          label: const Text('Save or send a copy'),
                        ),
                        if (ctrl.isOwner)
                          OutlinedButton.icon(
                            onPressed: () => openPage<void>(context, const BackupsScreen()),
                            icon: const Icon(LucideIcons.history, size: 16),
                            label: const Text('Backups'),
                          ),
                        if (ctrl.isOwner)
                          OutlinedButton.icon(
                            onPressed: () => openPage<void>(context, const HealthScreen()),
                            icon: const Icon(LucideIcons.heartPulse, size: 16),
                            label: const Text('Health check'),
                          ),
                        if (ctrl.canImport || ctrl.canExport)
                          OutlinedButton.icon(
                            onPressed: () => openPage<void>(context, const TransferScreen()),
                            icon: const Icon(LucideIcons.arrowLeftRight, size: 16),
                            label: const Text('Import and export'),
                          ),
                        if (vaultRef != null && VaultFileStore.canShowInFolder(vaultRef))
                          OutlinedButton.icon(
                            onPressed: () => runWithFeedback(
                              context,
                              () => VaultFileStore.showInFolder(vaultRef),
                            ),
                            icon: const Icon(LucideIcons.folderOpen, size: 16),
                            label: const Text('Show in folder'),
                          ),
                        if (ctrl.isOwner) OutlinedButton.icon(
                          onPressed: () => showSmrtSheet(
                            context: context,
                            maxDialogWidth: 460,
                            builder: (_) => const ChangePasswordSheet(),
                          ),
                          icon: const Icon(LucideIcons.keyRound, size: 16),
                          label: const Text('Change Password'),
                        ),
                        if (ctrl.isOwner) OutlinedButton.icon(
                          onPressed: () =>
                              _regenerateRecoveryKeyFlow(context, ctrl),
                          icon: const Icon(LucideIcons.fileKey, size: 16),
                          label: const Text('New recovery key'),
                        ),
                        OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: c.debit,
                            side: BorderSide(
                                color: c.debit.withValues(alpha: 0.4)),
                          ),
                          onPressed: () => lockWithCare(context),
                          icon: const Icon(LucideIcons.lock, size: 16),
                          label: const Text('Lock'),
                        ),
                      ],
                    ),
                    MoreOptions(
                      title: 'Technical details',
                      children: [
                        Text(
                          'File format v$kVaultFormatVersion. AES-256-GCM encryption. The key comes '
                          'from your password through Argon2id '
                          '(${ctrl.sessionKey?.kdfParams.memoryKiB ?? 0} KiB, '
                          '${ctrl.sessionKey?.kdfParams.iterations ?? 0} rounds). '
                          'Key ${ctrl.sessionKey?.keyFingerprint ?? ''}.'
                          '${meta == null ? '' : ' Revision ${meta.revision}, last saved on '
                              '${meta.lastSavedDevice}.'}',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),

              _peopleAndHabits(context, ctrl),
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
                          onChanged: !ctrl.canManageSettings
                              ? null
                              : (v) => switchGst(context, ctrl, on: v),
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
                        if (!context.isMobile) ...[const SizedBox(width: 10), modeSwitch],
                      ],
                    ),
                    if (context.isMobile) ...[
                      const SizedBox(height: 12),
                      SizedBox(width: double.infinity, child: modeSwitch),
                    ],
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
                          if (ctrl.profile.periodLockedUntil != null && ctrl.isOwner)
                            OutlinedButton.icon(
                              onPressed: () => _unlockPeriodDialog(context, ctrl),
                              icon: const Icon(LucideIcons.lockOpen, size: 15),
                              label: const Text('Unlock'),
                            ),
                          if (ctrl.canManageSettings) FilledButton.tonalIcon(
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
                            onDeleted: fy.isClosed || !ctrl.isOwner
                                ? null
                                : () => runWithFeedback(
                                      context,
                                      () => ctrl.closeFinancialYear(fy.label),
                                      success:
                                          'FY ${fy.label} closed & balances carried forward.',
                                    ),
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
              if (ctrl.canUseBooks) ...[
                SmrtSurface(
                  padding: const EdgeInsets.all(18),
                  child: SectionHeader(
                    title: 'Accounts (${coa.length})',
                    subtitle: 'The chart of accounts behind every entry, and partners',
                    trailing: OutlinedButton(
                      onPressed: () => openPage<void>(context, const ChartOfAccountsScreen(), maxWidth: 1000),
                      child: const Text('Open'),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
              ],

              // 5. Recycle Bin (§3.2 Non-destructive soft delete)
              SmrtSurface(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SectionHeader(
                      title: 'Recycle Bin (${recycleBin.length + quotes.length})',
                      subtitle:
                          'Soft-deleted vouchers are excluded from balances and can be restored anytime',
                    ),
                    const SizedBox(height: 10),
                    if (recycleBin.isEmpty && quotes.isEmpty)
                      Text(
                        'Recycle Bin is empty. No deleted entries.',
                        style: Theme.of(context).textTheme.bodySmall,
                      )
                    else ...[
                      for (final q in quotes)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(
                            '${q.isDraft ? 'Draft' : q.invoiceNo} · ${q.partyName} · ${fmt(q.grandTotal)}',
                            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
                          ),
                          subtitle: Text(
                            '${q.invoiceType.label} · deleted ${DateHelpers.shortDate.format(q.deletedAt!)}',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                          trailing: !ctrl.canDelete
                              ? null
                              : OutlinedButton(
                                  onPressed: () => runWithFeedback(
                                    context,
                                    () => ctrl.restoreBill(q.id),
                                    success: 'Brought back.',
                                  ),
                                  child: const Text('Restore'),
                                ),
                        ),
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
                              if (ctrl.canDelete) OutlinedButton(
                                onPressed: () => runWithFeedback(
                                  context,
                                  () => ctrl.restoreLedgerEntry(e.id),
                                  success: 'Restored ${e.voucherNo} to ledger.',
                                ),
                                child: const Text('Restore'),
                              ),
                              if (ctrl.canDelete && ctrl.canManageSettings) TextButton(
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
                          showSelectedIcon: false,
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
                              onChanged: !ctrl.canManageSettings
                                  ? null
                                  : (v) => runWithFeedback(
                                        context,
                                        () => ctrl.updateBusinessProfile(
                                          ctrl.profile.copyWith(indianNumbering: v),
                                        ),
                                      ),
                            ),
                            const SizedBox(width: 6),
                            const Flexible(
                              child: Text(
                                'Indian Numbering (₹1,23,456)',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    FieldRow(
                      minWidth: 200,
                      children: [
                        DropdownButtonFormField<String>(
                          initialValue: ctrl.look.language,
                          isExpanded: true,
                          decoration: const InputDecoration(labelText: 'Language'),
                          items: [
                            const DropdownMenuItem(value: '', child: Text('Same as this device')),
                            for (final l in AppLanguage.values) DropdownMenuItem(value: l.code, child: Text(l.label)),
                          ],
                          onChanged: (v) => ctrl.setLook(ctrl.look.copyWith(language: v)),
                        ),
                        DropdownButtonFormField<double>(
                          initialValue: ctrl.look.textScale,
                          isExpanded: true,
                          decoration: const InputDecoration(labelText: 'Text size'),
                          items: [
                            for (final (scale, name) in AppLook.textScales)
                              DropdownMenuItem(value: scale, child: Text(name)),
                          ],
                          onChanged: (v) => ctrl.setLook(ctrl.look.copyWith(textScale: v)),
                        ),
                        DropdownButtonFormField<String>(
                          initialValue: DateHelpers.shortDate.pattern,
                          isExpanded: true,
                          decoration: const InputDecoration(labelText: 'Dates'),
                          items: [
                            for (final MapEntry(key: format, value: example) in DateHelpers.formats.entries)
                              DropdownMenuItem(value: format, child: Text(example)),
                          ],
                          onChanged: ctrl.canManageSettings
                              ? (v) => runWithFeedback(context, () => ctrl.updateBusinessProfile(ctrl.profile.copyWith(dateFormat: v)))
                              : null,
                        ),
                      ],
                    ),
                    SwitchListTile.adaptive(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('High contrast'),
                      subtitle: const Text('Darker text and clearer lines'),
                      value: ctrl.look.highContrast,
                      onChanged: (v) => ctrl.setLook(ctrl.look.copyWith(highContrast: v)),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),

              // 7. Business Profile Form
              if (ctrl.canManageSettings) SmrtSurface(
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
                      controller: _bankNameCtrl,
                      decoration: const InputDecoration(labelText: 'Bank'),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _bankAccountCtrl,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(labelText: 'Account number'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextField(
                            controller: _bankIfscCtrl,
                            textCapitalization: TextCapitalization.characters,
                            decoration: const InputDecoration(labelText: 'IFSC'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        PictureField(
                          label: 'Logo',
                          base64: _logo,
                          asPng: true,
                          onChanged: (v) => setState(() => _logo = v),
                        ),
                        const SizedBox(width: 16),
                        PictureField(
                          label: 'Signature',
                          base64: _signature,
                          asPng: true,
                          width: 150,
                          onChanged: (v) => setState(() => _signature = v),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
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
              if (ctrl.canManageSettings) SmrtSurface(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SectionHeader(
                      title: 'History of changes',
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
