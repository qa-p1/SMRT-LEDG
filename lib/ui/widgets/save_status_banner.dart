import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/state/ledger_controller.dart';
import '../../core/storage/vault_file_store.dart';
import '../sheets/vault_security_sheets.dart';
import '../theme/app_theme.dart';
import 'common_widgets.dart';

/// Tells the user when the file does not hold what is on screen, and what they can do about it.
/// Stays until it is dealt with (§3.4).
class SaveStatusBanners extends StatelessWidget {
  const SaveStatusBanners({super.key});

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final c = context.colors;
    final conflict = ctrl.pendingConflict;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (ctrl.needsV1FormatUpgrade)
          _Banner(
            icon: LucideIcons.arrowUpCircle,
            color: c.brass,
            background: c.brassSoft,
            text:
                'This file is from an older version, so it is open for reading only. Upgrade it to make changes. A backup of the original is kept.',
            actions: [
              FilledButton(
                onPressed: () => _upgrade(context, ctrl),
                child: const Text('Upgrade'),
              ),
            ],
          ),
        if (ctrl.saveStatus == VaultSaveStatus.failed)
          _Banner(
            icon: LucideIcons.triangleAlert,
            color: c.debit,
            background: c.debitSoft,
            text: 'Not saved: ${ctrl.saveError}. ${_whereChangesAre(ctrl)}',
            actions: [
              FilledButton(onPressed: ctrl.saveNow, child: const Text('Try again')),
              OutlinedButton(
                onPressed: () => runWithFeedback(context, ctrl.exportEncryptedVaultCopy),
                child: const Text('Export a copy'),
              ),
            ],
          ),
        if (conflict != null)
          _Banner(
            icon: LucideIcons.triangleAlert,
            color: c.debit,
            background: c.debitSoft,
            text: '${conflict.message} Your last changes are not in the file yet. '
                '${_whereChangesAre(ctrl)}',
            actions: [
              if (conflict.kind == VaultConflictKind.cannotCheck)
                FilledButton(onPressed: ctrl.saveNow, child: const Text('Try again')),
              if (conflict.kind == VaultConflictKind.changed)
                OutlinedButton(
                  onPressed: () => _confirmThen(
                    context,
                    title: 'Open the other version?',
                    body: 'The changes you made here since then will be lost.',
                    action: 'Open the other version',
                    run: ctrl.resolveConflictReloadTheirs,
                  ),
                  child: const Text('Reload theirs'),
                ),
              OutlinedButton(
                onPressed: () => runWithFeedback(
                  context,
                  () async => 'Saved as a new file: '
                      '${(await ctrl.resolveConflictSaveAsCopy()).fileName}',
                ),
                child: const Text('Save mine as a copy'),
              ),
              OutlinedButton(
                style: OutlinedButton.styleFrom(foregroundColor: c.debit),
                onPressed: () => conflict.kind == VaultConflictKind.missing
                    ? runWithFeedback(context, ctrl.resolveConflictOverwrite)
                    : _confirmThen(
                        context,
                        title: 'Overwrite the file?',
                        body:
                            'Changes made on the other device will be lost. This cannot be undone.',
                        action: 'Overwrite',
                        run: ctrl.resolveConflictOverwrite,
                      ),
                child: Text(
                  conflict.kind == VaultConflictKind.missing ? 'Save it there again' : 'Overwrite',
                ),
              ),
            ],
          ),
        if (ctrl.saveStatus == VaultSaveStatus.unsavedToOriginal)
          _Banner(
            icon: LucideIcons.cloudOff,
            color: c.warning,
            background: c.warningSoft,
            text:
                'Your own file does not have your latest changes. They are saved on this device only.',
            actions: [
              OutlinedButton(
                onPressed: () => runWithFeedback(context, ctrl.exportEncryptedVaultCopy),
                child: const Text('Export now'),
              ),
            ],
          ),
      ],
    );
  }

  static String _whereChangesAre(LedgerController ctrl) => ctrl.unsavedChangesAreKept
      ? 'They are kept safely on this device.'
      : 'They are only in this window. Do not close it.';

  static Future<void> _upgrade(BuildContext context, LedgerController ctrl) async {
    await runWithFeedback(context, () async {
      final (backup, phrase) = await ctrl.approveV1ToV2Upgrade();
      if (!context.mounted) return null;
      await showSmrtSheet<void>(
        context: context,
        maxDialogWidth: 540,
        builder: (_) => RecoveryKeyRevealSheet(
          recoveryPhrase: phrase,
          vaultName: ctrl.profile.businessName,
        ),
      );
      return 'File upgraded. The original is kept as $backup';
    });
  }

  static Future<void> _confirmThen(
    BuildContext context, {
    required String title,
    required String body,
    required String action,
    required Future<void> Function() run,
  }) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dCtx) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dCtx, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: dCtx.colors.debit),
            onPressed: () => Navigator.pop(dCtx, true),
            child: Text(action),
          ),
        ],
      ),
    );
    if (ok == true && context.mounted) await runWithFeedback(context, run);
  }
}

/// Locks the file, asking first if that would lose changes.
Future<void> lockWithCare(BuildContext context) async {
  final ctrl = LedgerScope.of(context);
  if (await ctrl.lockVault() || !context.mounted) return;
  final choice = await showDialog<String>(
    context: context,
    builder: (dCtx) => AlertDialog(
      title: const Text('Your last changes are not saved'),
      content: Text(
        'They could not be written to the file or kept on this device. If you lock now they are gone. (${ctrl.saveError ?? ctrl.pendingConflict?.message ?? ""})',
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(dCtx), child: const Text('Stay')),
        TextButton(
          style: TextButton.styleFrom(foregroundColor: dCtx.colors.debit),
          onPressed: () => Navigator.pop(dCtx, 'discard'),
          child: const Text('Lock and lose them'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(dCtx, 'export'),
          child: const Text('Export a copy'),
        ),
      ],
    ),
  );
  if (choice == 'discard') await ctrl.lockVault(discardUnsaved: true);
  if (choice == 'export' && context.mounted) {
    await runWithFeedback(context, ctrl.exportEncryptedVaultCopy);
  }
}

class _Banner extends StatelessWidget {
  final IconData icon;
  final Color color;
  final Color background;
  final String text;
  final List<Widget> actions;

  const _Banner({
    required this.icon,
    required this.color,
    required this.background,
    required this.text,
    required this.actions,
  });

  @override
  Widget build(BuildContext context) {
    final message = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 1),
          child: Icon(icon, size: 16, color: color),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            text,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: context.colors.inkPrimary,
            ),
          ),
        ),
      ],
    );
    final buttons = Wrap(spacing: 8, runSpacing: 8, children: actions);
    const compact = ButtonStyle(
      padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 12, vertical: 8)),
      visualDensity: VisualDensity.compact,
    );

    return Semantics(
      liveRegion: true,
      child: Material(
        color: background,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Theme(
            data: Theme.of(context).copyWith(
              filledButtonTheme: FilledButtonThemeData(
                style: compact
                    .copyWith(backgroundColor: WidgetStatePropertyAll(color))
                    .merge(Theme.of(context).filledButtonTheme.style),
              ),
              outlinedButtonTheme: OutlinedButtonThemeData(
                style: compact.merge(Theme.of(context).outlinedButtonTheme.style),
              ),
            ),
            child: LayoutBuilder(
              builder: (context, box) => box.maxWidth > 760
                  ? Row(children: [
                      Expanded(child: message),
                      const SizedBox(width: 12),
                      buttons,
                    ])
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [message, const SizedBox(height: 8), buttons],
                    ),
            ),
          ),
        ),
      ),
    );
  }
}
