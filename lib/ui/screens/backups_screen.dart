import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/state/ledger_controller.dart';
import '../../core/storage/backup_store.dart';
import '../../core/utils/date_helpers.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';
import '../widgets/page_frame.dart';
import '../widgets/save_status_banner.dart';
import '../widgets/sheet_parts.dart';
import 'vault_gate_screen.dart';

/// The copies this device keeps of the open file, or of all files while none is open.
class BackupsScreen extends StatefulWidget {
  const BackupsScreen({super.key});

  @override
  State<BackupsScreen> createState() => _BackupsScreenState();
}

class _BackupsScreenState extends State<BackupsScreen> {
  List<BackupFile>? _all;
  Map<String, String> _names = const {};

  static const _why = {
    'daily': 'Before the first change of the day',
    'saves': 'While working',
    'import': 'Before an import',
    'undo': 'Before undoing an import',
    'fix': 'Before a repair',
    'asked': 'Made by hand',
  };

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_all == null) _load();
  }

  Future<void> _load() async {
    final ctrl = LedgerScope.of(context);
    final all = await ctrl.getBackups();
    final names = await ctrl.getBackupNames();
    if (!mounted) return;
    setState(() {
      _all = all;
      _names = names;
    });
  }

  Future<void> _open(BackupFile b) async {
    final ctrl = LedgerScope.of(context);
    final navigator = Navigator.of(context);
    final when = DateHelpers.dateTime.format(b.at);
    final yes = await confirmAction(
      context,
      title: 'Open the backup of $when?',
      message: 'It opens as a separate file next to the one you use now. Nothing is replaced: compare them, and go on with the one you want.',
      action: 'Open it',
    );
    if (!yes || !mounted) return;
    await runWithFeedback(context, () async {
      final ref = await ctrl.restoreBackup(b);
      if (ctrl.isUnlocked) {
        if (await ctrl.openRestored(ref)) {
          navigator.popUntil((r) => r.isFirst);
          return;
        }
        if (!mounted) return;
        await lockWithCare(context);
        if (ctrl.isUnlocked) return;
      } else {
        navigator.pop();
      }
      // The password may have been another one then, so it is asked for.
      if (navigator.mounted) await openRecentFile(navigator.context, ref);
    });
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final c = context.colors;
    final all = _all;
    final rules = ctrl.backupRules;
    final groups = <String, List<BackupFile>>{};
    for (final b in all ?? const <BackupFile>[]) {
      (groups[b.key] ??= []).add(b);
    }
    final last = ctrl.lastCopyTaken;

    return PageFrame(
      title: 'Backups',
      children: [
        if (ctrl.isUnlocked && ctrl.canExport) ...[
          SmrtSurface(
            color: ctrl.needsCopyElsewhere ? c.brassSoft : null,
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('A copy somewhere else', style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 4),
                Text(
                  'If this device is lost, only a copy in another place helps: iCloud Drive, Google Drive, a USB stick. '
                  '${last == null ? 'No copy was taken from this device yet.' : 'The last one is from ${DateHelpers.shortDate.format(last)}.'}',
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: () => runWithFeedback(context, ctrl.backUpTo),
                  icon: const Icon(LucideIcons.hardDriveDownload, size: 16),
                  label: const Text('Back up to…'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
        ],
        if (!BackupStore.supported)
          const SheetNote('A browser has no room for automatic backups. Download your file after changes.')
        else ...[
          if (ctrl.backupProblem case final p?) ...[
            SheetNote('The last automatic backup could not be made: $p', warning: true),
            const SizedBox(height: 12),
          ],
          SectionHeader(
            title: 'Kept on this device',
            subtitle: 'Encrypted, with the password the file had at the time.',
            trailing: ctrl.isUnlocked && !ctrl.isReadOnlySession
                ? OutlinedButton(
                    onPressed: () => runWithFeedback(context, () async {
                      await ctrl.backUpNow();
                      await _load();
                    }, success: 'Backup made.'),
                    child: const Text('Make one now'),
                  )
                : null,
          ),
          const SizedBox(height: 10),
          FieldRow(minWidth: 220, children: [
            DropdownButtonFormField<int>(
              initialValue: rules.everySaves,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Made'),
              items: [
                for (final n in {...BackupRules.saveChoices, rules.everySaves})
                  DropdownMenuItem(
                    value: n,
                    child: Text(n == 0 ? 'Once a day' : 'Once a day and every $n changes', overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: (n) => _set(ctrl, BackupRules(everySaves: n!, keep: rules.keep)),
            ),
            DropdownButtonFormField<int>(
              initialValue: rules.keep,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Kept', helperText: 'And the last one of each of the past 7 days.'),
              items: [
                for (final n in {...BackupRules.keepChoices, rules.keep}) DropdownMenuItem(value: n, child: Text('The last $n')),
              ],
              onChanged: (n) => _set(ctrl, BackupRules(everySaves: rules.everySaves, keep: n!)),
            ),
          ]),
          const SizedBox(height: 14),
          if (all == null)
            const Center(child: Padding(padding: EdgeInsets.all(20), child: Text('Looking…')))
          else if (all.isEmpty)
            const EmptyStateView(
              icon: LucideIcons.history,
              title: 'No backup yet',
              description: 'The first one is made by itself before your first change tomorrow.',
            )
          else
            for (final MapEntry(key: key, value: list) in groups.entries) ...[
              if (!ctrl.isUnlocked)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(_names[key] ?? 'A file that is not on this device any more', style: Theme.of(context).textTheme.titleSmall),
                ),
              SmrtSurface(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(
                  children: [
                    for (final b in list)
                      ListTile(
                        contentPadding: const EdgeInsets.only(left: 14, right: 4),
                        title: Text(DateHelpers.dateTime.format(b.at)),
                        subtitle: Text('${_why[b.why] ?? 'Backup'} · ${DateHelpers.formatBytes(b.sizeBytes)}'),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            TextButton(onPressed: () => _open(b), child: const Text('Open')),
                            IconButton(
                              tooltip: 'Delete this backup',
                              onPressed: () async {
                                final yes = await confirmAction(
                                  context,
                                  title: 'Delete this backup?',
                                  message: 'The backup of ${DateHelpers.dateTime.format(b.at)} is gone for good. Your file stays.',
                                  action: 'Delete',
                                  danger: true,
                                );
                                if (!yes || !context.mounted) return;
                                await runWithFeedback(context, () => ctrl.deleteBackup(b), success: 'Backup deleted.');
                                await _load();
                              },
                              icon: Icon(LucideIcons.trash2, size: 16, color: c.inkMuted),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
            ],
        ],
      ],
    );
  }

  Future<void> _set(LedgerController ctrl, BackupRules rules) async {
    await runWithFeedback(context, () => ctrl.setBackupRules(rules));
    await _load();
  }
}
