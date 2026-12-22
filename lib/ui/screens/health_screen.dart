import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/models/health.dart';
import '../../core/state/ledger_controller.dart';
import '../sheets/entry_detail_sheet.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';
import '../widgets/page_frame.dart';
import 'item_detail_screen.dart';

/// Checks the whole file and shows what is wrong, what is right, and what can be repaired.
class HealthScreen extends StatefulWidget {
  const HealthScreen({super.key});

  @override
  State<HealthScreen> createState() => _HealthScreenState();
}

class _HealthScreenState extends State<HealthScreen> {
  List<HealthFinding>? _found;
  Object? _error;
  bool _repairing = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _check());
  }

  void _check() {
    if (!mounted) return;
    setState(() {
      try {
        _found = LedgerScope.of(context).checkHealth();
        _error = null;
      } catch (e) {
        _error = e;
      }
    });
  }

  Future<void> _repair(Set<HealthKind> kinds) async {
    setState(() => _repairing = true);
    await runWithFeedback(context, () => LedgerScope.of(context).repairHealth(kinds), success: 'Repaired.');
    _repairing = false;
    _check();
  }

  Future<void> _openEntry(String id) async {
    final entry = LedgerScope.of(context).getEntryById(id);
    if (entry == null) return;
    await showSmrtSheet<void>(context: context, builder: (_) => EntryDetailSheet(entry: entry));
    _check();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final text = Theme.of(context).textTheme;
    final found = _found;
    final wrong = {for (final f in found ?? const <HealthFinding>[]) f.kind};
    final broken = wrong.contains(HealthKind.storage);
    final fixable = {for (final f in found ?? const <HealthFinding>[]) if (f.canRepair) f.kind};

    return PageFrame(
      title: 'Health check',
      bottom: fixable.length > 1
          ? FilledButton(
              onPressed: _repairing ? null : () => _repair(fixable),
              child: Text(_repairing ? 'Repairing…' : 'Repair all that can be'),
            )
          : null,
      children: [
        if (_error != null)
          Text('$_error', style: TextStyle(color: c.debit))
        else if (found == null)
          const Center(child: Padding(padding: EdgeInsets.all(24), child: Text('Checking…')))
        else ...[
          SmrtSurface(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Icon(found.isEmpty ? LucideIcons.circleCheck : LucideIcons.triangleAlert, color: found.isEmpty ? c.credit : c.warning),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    found.isEmpty ? 'Everything in this file adds up.' : '${found.length} ${found.length == 1 ? 'thing needs' : 'things need'} a look.',
                    style: text.titleMedium,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          for (final f in found) ...[_finding(f), const SizedBox(height: 12)],
          if (!broken) ...[
            Text('Checked and right', style: text.titleSmall),
            const SizedBox(height: 6),
            SmrtSurface(
              padding: const EdgeInsets.all(14),
              child: Column(
                children: [
                  for (final k in HealthKind.values)
                    if (!wrong.contains(k))
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 5),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(LucideIcons.check, size: 16, color: c.credit),
                            const SizedBox(width: 10),
                            Expanded(child: Text(k.good)),
                          ],
                        ),
                      ),
                ],
              ),
            ),
          ],
        ],
      ],
    );
  }

  Widget _finding(HealthFinding f) {
    final c = context.colors;
    Widget link(String name, VoidCallback open) => ActionChip(
          label: Text(name, overflow: TextOverflow.ellipsis),
          onPressed: open,
        );
    return SmrtSurface(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(f.title, style: Theme.of(context).textTheme.titleMedium?.copyWith(color: c.debit)),
          const SizedBox(height: 4),
          Text(f.detail),
          if (f.entries.isNotEmpty || f.items.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final e in f.entries.take(12)) link(e.name, () => _openEntry(e.id)),
                for (final i in f.items.take(12))
                  link(i.name, () async {
                    await openPage<void>(context, ItemDetailScreen(itemId: i.id));
                    _check();
                  }),
                if (f.entries.length + f.items.length > 12) Text('and ${f.entries.length + f.items.length - 12} more'),
              ],
            ),
          ],
          if (f.canRepair) ...[
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: _repairing ? null : () => _repair({f.kind}),
              icon: const Icon(LucideIcons.wrench, size: 16),
              label: const Text('Repair'),
            ),
          ],
        ],
      ),
    );
  }
}
