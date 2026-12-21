import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/constants/accounting_constants.dart';
import '../../core/constants/indian_states.dart';
import '../../core/state/ledger_controller.dart';
import '../../core/utils/date_helpers.dart';
import '../sheets/vault_security_sheets.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';

/// Vault Portability, Encryption Controls, GST Master Toggle, Business Profile,
/// Appearance, and SQLite Audit Log Screen.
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
  final _upiCtrl = TextEditingController();
  final _termsCtrl = TextEditingController();

  String _stateCode = '27';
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
    _upiCtrl.text = p.upiId;
    _termsCtrl.text = p.termsAndNotes;
    _stateCode = p.stateCode;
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
          stateCode: _stateCode,
          gstin: _gstinCtrl.text.trim().toUpperCase(),
          pan: _panCtrl.text.trim().toUpperCase(),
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

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final c = context.colors;
    if (!_loaded) _syncFromController(ctrl);

    final vaultRef = ctrl.activeVaultRef;
    final counts = ctrl.vaultCounts;
    final auditLogs = ctrl.getAuditLogs();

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
                'Single source of truth .$kVaultFileExtension portability, GST switch & business details',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 18),

              // 1. Active Encrypted Vault Portability Card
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
                                vaultRef?.fileName ?? 'active.$kVaultFileExtension',
                                style: SmrtTheme.mono(
                                  size: 14,
                                  weight: FontWeight.w600,
                                  color: c.brand,
                                ),
                              ),
                              Text(
                                '${DateHelpers.formatBytes(vaultRef?.sizeBytes ?? 0)} · AES-256-GCM · PBKDF2-SHA256 · Key ID ${ctrl.sessionKey?.keyFingerprint ?? ""}',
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
                          label: '${counts['accounts'] ?? 0} Accounts',
                          fg: c.inkPrimary,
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

              // 2. GST Master Switch Card
              SmrtSurface(
                padding: const EdgeInsets.all(18),
                child: Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: ctrl.gstEnabled ? c.creditSoft : c.surfaceSubtle,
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
                                ? 'GST is ON — GSTIN fields, HSN/SAC, CGST+SGST/IGST auto-split, and GSTR-1/ITC summaries are active.'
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
              ),
              const SizedBox(height: 16),

              // 3. Appearance & Numbering Preferences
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

              // 4. Business Profile Form
              SmrtSurface(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SectionHeader(
                      title: 'Business Profile & Invoice Details',
                      subtitle: 'Appears on PDF statements, invoices & UPI payment reminders',
                      trailing: FilledButton(
                        onPressed:
                            _savingProfile ? null : () => _saveProfile(ctrl),
                        child: Text(_savingProfile ? 'Saving...' : 'Save Changes'),
                      ),
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: _nameCtrl,
                      decoration:
                          const InputDecoration(labelText: 'Business / Trade Name'),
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
                            decoration: const InputDecoration(labelText: 'Phone'),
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
                            decoration: const InputDecoration(labelText: 'City'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: DropdownButtonFormField<String>(
                            initialValue: _stateCode,
                            isExpanded: true,
                            decoration: const InputDecoration(labelText: 'State'),
                            items: kIndianStates
                                .map((s) => DropdownMenuItem(
                                    value: s.code,
                                    child: Text(s.displayLabel,
                                        overflow: TextOverflow.ellipsis)))
                                .toList(),
                            onChanged: (v) =>
                                setState(() => _stateCode = v ?? '27'),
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
                              decoration: const InputDecoration(labelText: 'PAN'),
                            ),
                          ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 10),
                    TextField(
                      controller: _upiCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Business UPI ID (for reminders & invoices)',
                        hintText: 'myshop@okhdfcbank',
                      ),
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

              // 5. SQLite Vault Audit Log
              SmrtSurface(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SectionHeader(
                      title: 'Encrypted Vault Audit Trail',
                      subtitle:
                          'Recent security & accounting events recorded inside SQLite',
                    ),
                    const SizedBox(height: 10),
                    ...auditLogs.take(12).map(
                          (log) => Padding(
                            padding: const EdgeInsets.symmetric(vertical: 5),
                            child: Row(
                              children: [
                                StatusTag(
                                  label: log.eventType,
                                  fg: c.brand,
                                  bg: c.brandSoft,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    log.summary,
                                    style: Theme.of(context).textTheme.bodySmall,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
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
