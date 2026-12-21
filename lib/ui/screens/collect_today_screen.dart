import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/constants/accounting_constants.dart';
import '../../core/models/money.dart';
import '../../core/models/vault_entities.dart';
import '../../core/state/ledger_controller.dart';
import '../sheets/khata_tools_sheets.dart';
import '../sheets/quick_entry_sheet.dart';
import '../sheets/vault_security_sheets.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';
import 'party_detail_screen.dart';

/// Who to collect from today, grouped by area so that it can be walked as a round.
class CollectTodayScreen extends StatefulWidget {
  const CollectTodayScreen({super.key});

  static Future<void> open(BuildContext context) => Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => const CollectTodayScreen()),
      );

  @override
  State<CollectTodayScreen> createState() => _CollectTodayScreenState();
}

class _CollectTodayScreenState extends State<CollectTodayScreen> {
  bool _everyone = false;
  String? _area;

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final c = context.colors;
    final all = ctrl.canViewBalances ? ctrl.getCollectTodayList() : const <CollectTodayItem>[];
    final wanted = _everyone ? all : all.where((i) => i.isDueNow).toList();
    final areas = {for (final i in wanted) i.routeGroup}.toList()..sort();
    final area = areas.contains(_area) ? _area : null;
    final shown = area == null ? wanted : wanted.where((i) => i.routeGroup == area).toList();
    final total = shown.fold(Money.zero, (t, i) => t + i.toCollect(everything: _everyone));

    // The database puts the most urgent first. Areas follow the order of their most urgent party.
    final byArea = <String, List<CollectTodayItem>>{};
    for (final i in shown) {
      (byArea[i.routeGroup] ??= []).add(i);
    }
    final rows = <Widget>[
      for (final MapEntry(key: name, value: items) in byArea.entries) ...[
        if (areas.length > 1)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 14, 4, 6),
            child: Text(name.toUpperCase(), style: Theme.of(context).textTheme.labelSmall),
          ),
        for (final i in items) _CollectCard(item: i, everything: _everyone),
      ],
    ];

    return Scaffold(
      backgroundColor: c.canvas,
      appBar: AppBar(title: const Text('Collect today')),
      body: !ctrl.canViewBalances
          ? const RestrictedView(what: 'Balances are')
          : Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 760),
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${shown.length} ${shown.length == 1 ? 'party' : 'parties'}',
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                                FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(
                                    ctrl.formatBalance(total),
                                    style: SmrtTheme.numeric(size: 24, color: c.credit),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          SegmentedButton<bool>(
                            showSelectedIcon: false,
                            segments: const [
                              ButtonSegment(value: false, label: Text('Due')),
                              ButtonSegment(value: true, label: Text('Everyone')),
                            ],
                            selected: {_everyone},
                            onSelectionChanged: (s) => setState(() => _everyone = s.first),
                          ),
                        ],
                      ),
                    ),
                    if (areas.length > 1)
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                        child: Row(
                          children: [
                            for (final a in [null, ...areas])
                              Padding(
                                padding: const EdgeInsets.only(right: 6),
                                child: ChoiceChip(
                                  label: Text(a ?? 'All areas'),
                                  selected: area == a,
                                  visualDensity: VisualDensity.compact,
                                  onSelected: (_) => setState(() => _area = a),
                                ),
                              ),
                          ],
                        ),
                      ),
                    Expanded(
                      child: rows.isEmpty
                          ? EmptyStateView(
                              icon: LucideIcons.partyPopper,
                              title: all.isEmpty ? 'Nobody owes you money' : 'Nothing is due today',
                              description: all.isEmpty
                                  ? 'Parties appear here when a payment is due.'
                                  : 'Choose "Everyone" to see all who owe you.',
                            )
                          : ListView.builder(
                              padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
                              itemCount: rows.length,
                              itemBuilder: (_, i) => rows[i],
                            ),
                    ),
                  ],
                ),
              ),
            ),
    );
  }
}

class _CollectCard extends StatelessWidget {
  final CollectTodayItem item;
  final bool everything;
  const _CollectCard({required this.item, required this.everything});

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final c = context.colors;
    final s = item.summary;
    final p = s.party;
    final amount = item.toCollect(everything: everything);
    final promise = item.scheduled;
    final late = item.overdueDays;

    final (String why, Color color) = item.isScheduledNow
        ? (FollowupTile.describe(promise!, ctrl.formatBalance), c.brass)
        : late > 0
            ? ('$late ${late == 1 ? 'day' : 'days'} late', c.debit)
            : promise != null
                ? (FollowupTile.describe(promise, ctrl.formatBalance), c.inkSecondary)
                : item.isDueNow
                    ? ('Due today', c.warning)
                    : ('Not due yet', c.inkSecondary);

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: SmrtSurface(
        padding: const EdgeInsets.fromLTRB(14, 12, 8, 6),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => PartyDetailScreen(partyId: p.id)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                PartyAvatar(initials: p.initials, seed: p.id, size: 38, photoBase64: p.photoBase64),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        p.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                      ),
                      Text(
                        why,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: color),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: Text(
                    ctrl.formatBalance(amount),
                    style: SmrtTheme.numeric(size: 16, color: c.credit),
                  ),
                ),
              ],
            ),
            Row(
              children: [
                if (p.phone.isNotEmpty)
                  IconButton(
                    tooltip: 'Call ${p.name}',
                    onPressed: () => runWithFeedback(context, () async {
                      final number = p.phone.replaceAll(RegExp(r'[^0-9+]'), '');
                      if (!await launchUrl(Uri(scheme: 'tel', path: number))) {
                        throw FormatException('This device cannot make calls. The number is ${p.phone}.');
                      }
                    }),
                    icon: Icon(LucideIcons.phone, size: 17, color: c.brand),
                  ),
                IconButton(
                  tooltip: 'Send a reminder',
                  onPressed: () => showSmrtSheet<void>(
                    context: context,
                    builder: (_) => PaymentReminderSheet(partySummary: s),
                  ),
                  icon: Icon(LucideIcons.send, size: 17, color: c.brand),
                ),
                IconButton(
                  tooltip: 'Follow-ups and promises',
                  onPressed: () => showSmrtSheet<void>(
                    context: context,
                    builder: (_) => PartyFollowupSheet(summary: s),
                  ),
                  icon: Icon(LucideIcons.notebookPen, size: 17, color: c.brand),
                ),
                const Spacer(),
                if (ctrl.canCreate)
                  TextButton.icon(
                    onPressed: () => showSmrtSheet<void>(
                      context: context,
                      builder: (_) => QuickEntrySheet(
                        initialType: VoucherType.youGot,
                        preselectedPartyId: p.id,
                        prefillAmount: amount,
                        lockParty: true,
                      ),
                    ),
                    icon: Icon(LucideIcons.arrowDownLeft, size: 16, color: c.credit),
                    label: Text('Got money', style: TextStyle(color: c.credit)),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
