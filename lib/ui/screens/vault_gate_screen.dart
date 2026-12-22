import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/constants/accounting_constants.dart';
import '../../core/crypto/smrt_vault_codec.dart';
import '../../core/state/ledger_controller.dart';
import '../../core/storage/vault_file_store.dart';
import '../../core/utils/date_helpers.dart';
import '../l10n/material.dart';
import '../sheets/vault_security_sheets.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';
import '../widgets/page_frame.dart';
import 'backups_screen.dart';

/// Encrypted Vault Welcome & Lock Screen (§3.3, §3.4).
class VaultGateScreen extends StatefulWidget {
  const VaultGateScreen({super.key});

  @override
  State<VaultGateScreen> createState() => _VaultGateScreenState();
}

class _VaultGateScreenState extends State<VaultGateScreen> {
  Future<void> _openCreateVault() async {
    final recoveryPhrase = await showSmrtSheet<String>(
      context: context,
      maxDialogWidth: 580,
      builder: (_) => const CreateVaultSheet(),
    );
    if (recoveryPhrase != null && recoveryPhrase.isNotEmpty && mounted) {
      final ctrl = LedgerScope.of(context);
      await showSmrtSheet(
        context: context,
        maxDialogWidth: 540,
        builder: (_) => RecoveryKeyRevealSheet(
          recoveryPhrase: recoveryPhrase,
          vaultName: ctrl.profile.businessName,
        ),
      );
    }
  }

  Future<void> _pickExternalVault() => runWithFeedback(context, () async {
        final picked = await LedgerScope.of(context).pickExternalVaultFile();
        if (picked != null && mounted) await openPickedFile(context, picked);
      });

  Future<void> _launchSampleDemo() async {
    final ctrl = LedgerScope.of(context);
    try {
      await ctrl.createSampleDemoVault();
      if (mounted) {
        showSmrtSnack(
          context,
          'Sample business created. Its password is demo1234.',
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
        title: Text(ref.isExternalOriginal
            ? 'Forget from Recents?'
            : 'Delete this file?'),
        content: Text(
          ref.isExternalOriginal
              ? 'Remove "${ref.fileName}" from this list? The file itself stays where it is.'
              : 'Permanently delete "${ref.fileName}" from this device? Backups this device has made of it stay until you delete them under Backups.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dCtx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: c.debit),
            onPressed: () => Navigator.pop(dCtx, true),
            child: Text(ref.isExternalOriginal ? 'Forget' : 'Delete File'),
          ),
        ],
      ),
    );
    if (ok == true && mounted) {
      final ctrl = LedgerScope.of(context);
      if (ref.isExternalOriginal) {
        await ctrl.forgetRecentVault(ref);
      } else {
        await ctrl.deleteLocalVault(ref);
      }
      if (mounted) {
        showSmrtSnack(
          context,
          ref.isExternalOriginal
              ? 'Removed ${ref.fileName} from recents.'
              : 'Deleted ${ref.fileName}',
        );
      }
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
                    'PRIVATE BUSINESS ACCOUNTS',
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
            'Khata, bills, GST and accounts in a single file locked with your password. No sign-in and no server: the file is yours to keep and carry.',
            style: TextStyle(
              fontSize: 15,
              height: 1.55,
              color: heroMuted,
            ),
          ),
          const SizedBox(height: 32),
          _heroFeature(
            LucideIcons.shieldCheck,
            'Locked with your password',
            'Not even your business name can be read from outside. A 24-word recovery key to print is included.',
          ),
          const SizedBox(height: 16),
          _heroFeature(
            LucideIcons.folderSync,
            'One file for every device',
            'Changes are saved in the file you opened. If another device changed it too, you are asked which to keep.',
          ),
          const SizedBox(height: 16),
          _heroFeature(
            LucideIcons.scale,
            'Exact to the paisa, with a full history',
            'Every change is recorded, and deleted entries can be brought back.',
          ),
          const Spacer(),
          Text(
            'NO SIGN-IN · WORKS OFFLINE',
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

  Widget _buildCompactMobileHeader(BuildContext context, LedgerController ctrl) {
    final c = context.colors;
    return Row(
      children: [
        const SmrtBrandMark(size: 46, borderRadius: 12),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('SMRT Ledger',
                  style: Theme.of(context).textTheme.headlineMedium),
              Text(
                'Private and offline. No sign-in.',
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
            Expanded(
              child: Text(
                'Open or start a business',
                style: Theme.of(context).textTheme.headlineMedium,
              ),
            ),
            const LanguageButton(),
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
          'Each business is one .$kVaultFileExtension file, locked with your password.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 20),

        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: _openCreateVault,
                icon: const Icon(LucideIcons.plus, size: 17),
                label: const Text('New business'),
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
                      'Try a sample business',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    Text(
                      'Demo business with GST bills, Khata & reports (pass: demo1234)',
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

        SectionHeader(
          title: 'Recent files (${vaults.length})',
          subtitle: vaults.isEmpty
              ? 'Start a business or open a .smrtledg file'
              : 'Their names are known only to this device',
          trailing: TextButton(
            onPressed: () => openPage<void>(context, const BackupsScreen()),
            child: const Text('Backups'),
          ),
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
                  'No files yet',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 4),
                Text(
                  'Create a new business ledger above, open an existing .smrtledg file from iCloud / Files / Drive / USB, or launch the Sample Demo.',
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
                onTap: () => openRecentFile(context, v),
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
                          Row(
                            children: [
                              Flexible(
                                child: PlainText(
                                  v.displayName,
                                  style: Theme.of(context).textTheme.titleMedium,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              if (v.hasUnsavedCopy) ...[
                                const SizedBox(width: 6),
                                StatusTag(
                                  label: 'Unsaved changes',
                                  fg: c.debit,
                                  bg: c.debitSoft,
                                ),
                              ],
                              if (v.isSampleDemo) ...[
                                const SizedBox(width: 6),
                                StatusTag(
                                  label: 'DEMO',
                                  fg: c.brass,
                                  bg: c.brassSoft,
                                ),
                              ],
                            ],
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
                      tooltip: v.isExternalOriginal
                          ? 'Forget from recents'
                          : 'Delete this file',
                      onPressed: () => _confirmDeleteVault(v),
                      icon: Icon(
                        v.isExternalOriginal
                            ? LucideIcons.eyeOff
                            : LucideIcons.trash2,
                        size: 16,
                        color: c.inkMuted,
                      ),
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

/// Asks for the password of a file the user chose, then opens it.
Future<void> openPickedFile(BuildContext context, PickedVaultFile picked) async {
  final ctrl = LedgerScope.of(context);
  final header = SmrtVaultCodec.inspectHeader(picked.bytes);
  await showSmrtSheet<void>(
    context: context,
    maxDialogWidth: 460,
    builder: (_) => UnlockVaultSheet(
      vaultTitle: header.legacyDisplayName ?? picked.fileName,
      fileName: picked.fileName,
      encryptionLabel: header.encryptionLabel,
      hasRecoverySlot: header.hasRecoverySlot,
      onUnlock: (secret) => ctrl.unlockPickedExternalVault(
        picked: picked,
        passwordOrRecoveryKey: secret,
      ),
    ),
  );
}

/// Checks `.smrtlock` before opening a file on disk (§3.4 single-writer warning).
/// Returns `null` if cancelled, `true` for read-only, `false` for read-write takeover.
Future<bool?> _checkSingleWriterLock(BuildContext context, VaultFileRef ref) async {
  final ctrl = LedgerScope.of(context);
  final marker = await ctrl.checkLockMarker(ref);
  if (marker == null || !context.mounted) return false;
  if (marker.deviceName == VaultFileStore.currentDeviceName && !marker.isStale) {
    return false;
  }
  return showDialog<bool>(
    context: context,
    builder: (dCtx) => AlertDialog(
      title: Text(marker.isStale
          ? 'Left open on another device'
          : 'Open on another device'),
      content: Text(
        'This file is open on "${marker.deviceName}" since ${DateHelpers.dateTime.format(marker.openedAt.toLocal())}.\n\n'
        '${marker.isStale ? "That was over 12 hours ago, so it was probably not closed properly." : "If you change it on both, you will have to choose which version to keep."}',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dCtx, null),
          child: const Text('Cancel'),
        ),
        OutlinedButton(
          onPressed: () => Navigator.pop(dCtx, true),
          child: const Text('Only look'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(dCtx, false),
          child: Text(marker.isStale ? 'Open anyway' : 'Open anyway'),
        ),
      ],
    ),
  );
}

/// Asks for the password of a file in the recent list, then opens it.
Future<void> openRecentFile(BuildContext context, VaultFileRef ref) async {
  final readOnlyChoice = await _checkSingleWriterLock(context, ref);
  if (readOnlyChoice == null || !context.mounted) return;

  final ctrl = LedgerScope.of(context);
  if (await ctrl.opensWithDevice(ref)) {
    if (!context.mounted) return;
    var opened = false;
    await runWithFeedback(context, () async => opened = await ctrl.openWithDevice(ref, openReadOnly: readOnlyChoice));
    if (opened || !context.mounted) return;
  }
  bool hasRecovery = true;
  String? encLabel = ref.encryptionLabel;
  try {
    final bytes = await VaultFileStore.readVaultBytes(ref);
    final h = SmrtVaultCodec.inspectHeader(bytes);
    hasRecovery = h.hasRecoverySlot;
    encLabel = h.encryptionLabel;
  } catch (_) {}

  if (!context.mounted) return;
  await showSmrtSheet(
    context: context,
    maxDialogWidth: 460,
    builder: (_) => UnlockVaultSheet(
      vaultTitle: ref.displayName,
      fileName: ref.fileName,
      encryptionLabel: encLabel,
      hasRecoverySlot: hasRecovery,
      onUnlock: (secret) => ctrl.unlockVault(
        ref,
        secret,
        openReadOnly: readOnlyChoice,
      ),
    ),
  );
}

/// Before a file is open the settings are out of reach, and that is when somebody needs their language.
class LanguageButton extends StatelessWidget {
  const LanguageButton({super.key});

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    return PopupMenuButton<AppLanguage>(
      // In both, for whoever cannot read the other one.
      tooltip: 'Language · भाषा',
      icon: const Icon(LucideIcons.languages, size: 20),
      initialValue: Tr.language,
      onSelected: (l) => ctrl.setLook(ctrl.look.copyWith(language: l.code)),
      itemBuilder: (_) => [for (final l in AppLanguage.values) PopupMenuItem(value: l, child: Text(l.label))],
    );
  }
}
