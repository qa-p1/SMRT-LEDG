import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/constants/accounting_constants.dart';
import '../../core/crypto/smrt_vault_codec.dart';
import '../../core/state/ledger_controller.dart';
import '../../core/storage/vault_file_store.dart';
import '../../core/utils/date_helpers.dart';
import '../sheets/vault_security_sheets.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';

/// Encrypted Vault Welcome & Lock Screen.
/// Lets users unlock local `.smrtledg` vaults, open any carried `.smrtledg` file
/// from iCloud / Files / Drive / USB, create a new vault, or launch the Indian Business Demo.
class VaultGateScreen extends StatefulWidget {
  const VaultGateScreen({super.key});

  @override
  State<VaultGateScreen> createState() => _VaultGateScreenState();
}

class _VaultGateScreenState extends State<VaultGateScreen> {
  Future<void> _openCreateVault() async {
    await showSmrtSheet(
      context: context,
      maxDialogWidth: 560,
      builder: (_) => const CreateVaultSheet(),
    );
  }

  Future<void> _openLocalVault(VaultFileRef ref) async {
    final ctrl = LedgerScope.of(context);
    await showSmrtSheet(
      context: context,
      maxDialogWidth: 440,
      builder: (_) => UnlockVaultSheet(
        vaultTitle: ref.displayName,
        fileName: ref.fileName,
        encryptionLabel: ref.encryptionLabel,
        onUnlock: (password) => ctrl.unlockVault(ref, password),
      ),
    );
  }

  Future<void> _pickExternalVault() async {
    final ctrl = LedgerScope.of(context);
    try {
      final picked = await ctrl.pickExternalVaultFile();
      if (picked == null || !mounted) return;

      VaultHeaderInfo header;
      try {
        header = SmrtVaultCodec.inspectHeader(picked.bytes);
      } catch (e) {
        if (mounted) {
          showSmrtSnack(context, e.toString(), isError: true);
        }
        return;
      }

      if (!mounted) return;
      await showSmrtSheet(
        context: context,
        maxDialogWidth: 440,
        builder: (_) => UnlockVaultSheet(
          vaultTitle: header.displayName,
          fileName: picked.fileName,
          encryptionLabel: header.encryptionLabel,
          onUnlock: (password) => ctrl.unlockPickedExternalVault(
            picked: picked,
            password: password,
          ),
        ),
      );
    } catch (e) {
      if (mounted) {
        showSmrtSnack(context, 'Could not read vault file: $e', isError: true);
      }
    }
  }

  Future<void> _launchSampleDemo() async {
    final ctrl = LedgerScope.of(context);
    try {
      await ctrl.createSampleDemoVault();
      if (mounted) {
        showSmrtSnack(
          context,
          'Demo vault created & encrypted (password: demo1234).',
        );
      }
    } catch (e) {
      if (mounted) {
        showSmrtSnack(context, 'Demo creation failed: $e', isError: true);
      }
    }
  }

  Future<void> _confirmDeleteVault(VaultFileRef ref) async {
    final c = context.colors;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dCtx) => AlertDialog(
        title: const Text('Remove Local Vault File?'),
        content: Text(
          'Permanently delete "${ref.fileName}" from this device? Make sure you have exported a backup if you still need it.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dCtx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: c.debit),
            onPressed: () => Navigator.pop(dCtx, true),
            child: const Text('Delete File'),
          ),
        ],
      ),
    );
    if (ok == true && mounted) {
      await LedgerScope.of(context).deleteLocalVault(ref);
      if (mounted) showSmrtSnack(context, 'Deleted ${ref.fileName}');
    }
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final c = context.colors;
    final isWide = MediaQuery.sizeOf(context).width >= 940;

    return Scaffold(
      backgroundColor: c.canvas,
      body: Stack(
        children: [
          if (isWide)
            Row(
              children: [
                Expanded(flex: 5, child: _buildEditorialHero(context)),
                Expanded(
                  flex: 6,
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 540),
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 36,
                          vertical: 36,
                        ),
                        child: _buildLauncherContent(context, ctrl),
                      ),
                    ),
                  ),
                ),
              ],
            )
          else
            SafeArea(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 20, 20, 32),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildCompactMobileHeader(context, ctrl),
                    const SizedBox(height: 22),
                    _buildLauncherContent(context, ctrl),
                  ],
                ),
              ),
            ),

          if (ctrl.isBusy)
            Positioned.fill(
              child: Container(
                color: Colors.black.withValues(alpha: 0.45),
                child: Center(
                  child: SmrtSurface(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 24,
                      vertical: 20,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        CircularProgressIndicator(color: c.brand),
                        const SizedBox(height: 14),
                        Text(
                          ctrl.statusMessage ?? 'Securing vault...',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildEditorialHero(BuildContext context) {
    const heroBg = Color(0xFF0C2E2F);
    const heroInk = Color(0xFFF3F6F5);
    const heroMuted = Color(0xFFA7C2BF);
    const brass = Color(0xFFD9A354);

    return Container(
      color: heroBg,
      padding: const EdgeInsets.symmetric(horizontal: 48, vertical: 44),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const SmrtBrandMark(size: 46, borderRadius: 12),
              const SizedBox(width: 14),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'SMRT Ledger',
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      color: heroInk,
                      letterSpacing: -0.4,
                    ),
                  ),
                  Text(
                    'v0.1.0 · PORTABLE ENCRYPTED ACCOUNTING',
                    style: SmrtTheme.mono(size: 10.5, color: brass),
                  ),
                ],
              ),
            ],
          ),
          const Spacer(),
          const Text(
            'One encrypted file.\nEvery business ledger.\nOn every device.',
            style: TextStyle(
              fontSize: 38,
              height: 1.12,
              fontWeight: FontWeight.w700,
              color: heroInk,
              letterSpacing: -1.1,
            ),
          ),
          const SizedBox(height: 18),
          const Text(
            'Maintain party khatas, debit & credit balances, GST or non-GST tax invoices, daily cashbook, and full financial statements inside a single password-locked .smrtledg SQLite database you carry anywhere.',
            style: TextStyle(
              fontSize: 15,
              height: 1.55,
              color: heroMuted,
            ),
          ),
          const SizedBox(height: 32),
          _heroFeature(
            LucideIcons.shieldCheck,
            'AES-256-GCM + PBKDF2-SHA256 Locked',
            'Zero plaintext database on disk — unreadable without your master password.',
          ),
          const SizedBox(height: 16),
          _heroFeature(
            LucideIcons.folderSync,
            'Single Carryable .$kVaultFileExtension Source of Truth',
            'Drop your file onto iPhone, Android, Mac, Windows, Linux, or Web and resume instantly.',
          ),
          const SizedBox(height: 16),
          _heroFeature(
            LucideIcons.receiptIndianRupee,
            'Built for Indian Business · Instant GST ON / OFF',
            'Party Khata, CGST+SGST / IGST invoicing, UPI reminders, Aging, P&L & Trial Balance.',
          ),
          const Spacer(),
          Text(
            'OFFLINE-FIRST · ZERO CLOUD LOCK-IN · OPEN SQLITE CORE',
            style: SmrtTheme.mono(
              size: 10.5,
              color: heroMuted.withValues(alpha: 0.7),
            ),
          ),
        ],
      ),
    );
  }

  Widget _heroFeature(IconData icon, String title, String desc) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: const Color(0xFF164344),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(icon, size: 18, color: const Color(0xFFD9A354)),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  color: Color(0xFFF3F6F5),
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                desc,
                style: const TextStyle(
                  color: Color(0xFF9EBAB7),
                  fontSize: 12.5,
                  height: 1.4,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildCompactMobileHeader(
    BuildContext context,
    LedgerController ctrl,
  ) {
    final c = context.colors;
    return Row(
      children: [
        const SmrtBrandMark(size: 46, borderRadius: 12),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'SMRT Ledger',
                style: Theme.of(context).textTheme.headlineMedium,
              ),
              Text(
                'Encrypted .$kVaultFileExtension Vaults · v0.1.0',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
        IconButton(
          tooltip: 'Toggle Light / Dark Theme',
          onPressed: () => ctrl.setThemeMode(
            Theme.of(context).brightness == Brightness.dark
                ? ThemeMode.light
                : ThemeMode.dark,
          ),
          icon: Icon(
            Theme.of(context).brightness == Brightness.dark
                ? LucideIcons.sun
                : LucideIcons.moon,
            size: 20,
            color: c.inkSecondary,
          ),
        ),
      ],
    );
  }

  Widget _buildLauncherContent(BuildContext context, LedgerController ctrl) {
    final c = context.colors;
    final vaults = ctrl.availableVaults;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'Open or Create Vault',
              style: Theme.of(context).textTheme.headlineMedium,
            ),
            if (MediaQuery.sizeOf(context).width >= 940)
              IconButton(
                tooltip: 'Switch Theme',
                onPressed: () => ctrl.setThemeMode(
                  Theme.of(context).brightness == Brightness.dark
                      ? ThemeMode.light
                      : ThemeMode.dark,
                ),
                icon: Icon(
                  Theme.of(context).brightness == Brightness.dark
                      ? LucideIcons.sun
                      : LucideIcons.moon,
                  size: 19,
                  color: c.inkSecondary,
                ),
              ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          'Your accounting database lives in a single password-encrypted .$kVaultFileExtension file.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 20),

        // Primary Vault Actions
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: _openCreateVault,
                icon: const Icon(LucideIcons.plus, size: 17),
                label: const Text('New Vault'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _pickExternalVault,
                icon: const Icon(LucideIcons.folderOpen, size: 17),
                label: const Text('Open .smrtledg'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),

        // Sample Demo Launcher
        SmrtSurface(
          onTap: _launchSampleDemo,
          color: c.brassSoft.withValues(alpha: 0.7),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: c.brass.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(LucideIcons.sparkles, size: 18, color: c.brass),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Try Sample Indian Business Vault',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    Text(
                      'Pre-loaded with parties, GST bills, Khata & reports (pass: demo1234)',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              Icon(LucideIcons.chevronRight, size: 18, color: c.brass),
            ],
          ),
        ),
        const SizedBox(height: 24),

        // Saved Vaults List
        SectionHeader(
          title: 'Vaults on This Device (${vaults.length})',
          subtitle: vaults.isEmpty
              ? 'Create your first encrypted vault or import a .smrtledg file'
              : 'Tap any vault and enter its master password to unlock',
        ),
        const SizedBox(height: 10),

        if (vaults.isEmpty)
          SmrtSurface(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
            color: c.surfaceElevated,
            child: Column(
              children: [
                Icon(LucideIcons.lockKeyhole, size: 28, color: c.inkMuted),
                const SizedBox(height: 10),
                Text(
                  'No local .smrtledg vaults yet',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 4),
                Text(
                  'Create a new business ledger above, open an existing .smrtledg file from iCloud / Files / Drive, or explore the Sample Business Vault.',
                  style: Theme.of(context).textTheme.bodySmall,
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          )
        else
          ...vaults.map(
            (v) => Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: SmrtSurface(
                onTap: () => _openLocalVault(v),
                padding: const EdgeInsets.all(14),
                child: Row(
                  children: [
                    Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        color: c.brandSoft,
                        borderRadius: BorderRadius.circular(11),
                      ),
                      child: Icon(LucideIcons.database, size: 20, color: c.brand),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            v.displayName,
                            style: Theme.of(context).textTheme.titleMedium,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${v.fileName} · ${DateHelpers.formatBytes(v.sizeBytes)}',
                            style: SmrtTheme.mono(size: 11, color: c.inkMuted),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          Text(
                            'Updated ${DateHelpers.relativeLabel(v.lastModified)} · ${v.locationHint}',
                            style: Theme.of(context)
                                .textTheme
                                .bodySmall
                                ?.copyWith(fontSize: 11.5),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Remove local vault',
                      onPressed: () => _confirmDeleteVault(v),
                      icon: Icon(LucideIcons.trash2, size: 16, color: c.inkMuted),
                    ),
                    Icon(LucideIcons.lock, size: 17, color: c.brand),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}
