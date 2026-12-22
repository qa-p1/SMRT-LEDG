import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/constants/accounting_constants.dart';
import '../../core/models/money.dart';
import '../../core/models/party.dart';
import '../../core/state/ledger_controller.dart';
import '../../core/utils/date_helpers.dart';
import '../sheets/contact_import_sheet.dart';
import '../sheets/party_form_sheet.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';
import '../widgets/party_picker.dart';
import 'collect_today_screen.dart';
import 'party_detail_screen.dart';
import 'transfer_screen.dart';

enum _PartyFilter { all, favourites, customers, suppliers, receivable, payable, overdue, settled, archived }
enum _PartySort { recent, highestReceivable, highestPayable, nameAsc }

class PartiesScreen extends StatefulWidget {
  final String? initialSelectedPartyId;
  const PartiesScreen({super.key, this.initialSelectedPartyId});

  @override
  State<PartiesScreen> createState() => _PartiesScreenState();
}

class _PartiesScreenState extends State<PartiesScreen> {
  final _searchCtrl = TextEditingController();
  _PartyFilter _filter = _PartyFilter.all;
  _PartySort _sort = _PartySort.recent;
  String? _selectedPartyId;

  @override
  void initState() {
    super.initState();
    _selectedPartyId = widget.initialSelectedPartyId;
  }

  @override
  void didUpdateWidget(covariant PartiesScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialSelectedPartyId != null &&
        widget.initialSelectedPartyId != oldWidget.initialSelectedPartyId) {
      _selectedPartyId = widget.initialSelectedPartyId;
    }
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  List<PartySummary> _applyFilters(List<PartySummary> source, List<String> stars) {
    var list = source.where((s) {
      if (!partyMatches(s, _searchCtrl.text)) return false;
      switch (_filter) {
        case _PartyFilter.all:
          return true;
        case _PartyFilter.favourites:
          return stars.contains('party:${s.party.id}');
        case _PartyFilter.customers:
          return s.party.partyType == PartyType.customer ||
              s.party.partyType == PartyType.both;
        case _PartyFilter.suppliers:
          return s.party.partyType == PartyType.supplier ||
              s.party.partyType == PartyType.both;
        case _PartyFilter.receivable:
          return s.isReceivable;
        case _PartyFilter.payable:
          return s.isPayable;
        case _PartyFilter.overdue:
          return s.hasOverdue || s.isOverCreditLimit;
        case _PartyFilter.settled:
          return s.isSettled;
        case _PartyFilter.archived:
          return true;
      }
    }).toList();

    switch (_sort) {
      case _PartySort.recent:
        list.sort((a, b) {
          final da = a.lastEntryDate ?? a.party.updatedAt;
          final db = b.lastEntryDate ?? b.party.updatedAt;
          return db.compareTo(da);
        });
      case _PartySort.highestReceivable:
        list.sort((a, b) => b.netBalance.compareTo(a.netBalance));
      case _PartySort.highestPayable:
        list.sort((a, b) => a.netBalance.compareTo(b.netBalance));
      case _PartySort.nameAsc:
        list.sort((a, b) =>
            a.party.name.toLowerCase().compareTo(b.party.name.toLowerCase()));
    }
    return list;
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final c = context.colors;
    // The last archived party was brought back: there is nothing left to show under that filter.
    if (_filter == _PartyFilter.archived && ctrl.archivedParties.isEmpty) _filter = _PartyFilter.all;
    final hasStars = ctrl.favourites.any((k) => k.startsWith('party:'));
    if (_filter == _PartyFilter.favourites && !hasStars) _filter = _PartyFilter.all;
    final archived = _filter == _PartyFilter.archived;
    final source = archived ? ctrl.archivedParties : ctrl.parties;
    final filtered = _applyFilters(source, ctrl.favourites);
    final isSplit = MediaQuery.sizeOf(context).width >= 860;

    final totalRec = ctrl.parties
        .where((p) => p.isReceivable)
        .fold(Money.zero, (s, p) => s + p.netBalance);
    final totalPay = ctrl.parties
        .where((p) => p.isPayable)
        .fold(Money.zero, (s, p) => s + p.netBalance.abs());

    final fmt = ctrl.formatBalance;
    final showBalances = ctrl.canViewBalances;

    if (isSplit &&
        filtered.isNotEmpty &&
        (_selectedPartyId == null ||
            !source.any((p) => p.party.id == _selectedPartyId))) {
      _selectedPartyId = filtered.first.party.id;
    }

    final listColumn = Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
          child: Column(
            children: [
              if (showBalances) ...[
              Row(
                children: [
                  Expanded(
                    child: SmrtSurface(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      color: c.creditSoft,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'YOU WILL GET',
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              color: c.credit,
                            ),
                          ),
                          const SizedBox(height: 2),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              fmt(totalRec),
                              style: SmrtTheme.numeric(size: 18, color: c.credit),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: SmrtSurface(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      color: c.debitSoft,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'YOU WILL GIVE',
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              color: c.debit,
                            ),
                          ),
                          const SizedBox(height: 2),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              fmt(totalPay),
                              style: SmrtTheme.numeric(size: 18, color: c.debit),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),

              ],
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _searchCtrl,
                      onChanged: (_) => setState(() {}),
                      decoration: InputDecoration(
                        hintText: 'Search name, phone, city, area',
                        prefixIcon: const Icon(LucideIcons.search, size: 17),
                        isDense: true,
                        suffixIcon: _searchCtrl.text.isNotEmpty
                            ? IconButton(
                                onPressed: () {
                                  _searchCtrl.clear();
                                  setState(() {});
                                },
                                icon: const Icon(LucideIcons.x, size: 16),
                              )
                            : null,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  PopupMenuButton<_PartySort>(
                    tooltip: 'Sort Parties',
                    initialValue: _sort,
                    onSelected: (s) => setState(() => _sort = s),
                    icon: Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: c.surface,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: c.border),
                      ),
                      child: const Icon(LucideIcons.arrowUpDown, size: 17),
                    ),
                    itemBuilder: (_) => [
                      const PopupMenuItem(
                        value: _PartySort.recent,
                        child: Text('Most Recent Activity'),
                      ),
                      if (showBalances) ...const [
                        PopupMenuItem(
                          value: _PartySort.highestReceivable,
                          child: Text('Highest To Collect'),
                        ),
                        PopupMenuItem(
                          value: _PartySort.highestPayable,
                          child: Text('Highest To Pay'),
                        ),
                      ],
                      const PopupMenuItem(
                        value: _PartySort.nameAsc,
                        child: Text('Alphabetical (A–Z)'),
                      ),
                    ],
                  ),
                  const SizedBox(width: 6),
                  if (ctrl.canCreate)
                    PopupMenuButton<bool>(
                      tooltip: 'Add a party',
                      onSelected: (contacts) async {
                        if (contacts) {
                          await showSmrtSheet<bool>(
                            context: context,
                            builder: (_) => const ContactImportSheet(),
                          );
                          return;
                        }
                        final id = await showSmrtSheet<String>(
                          context: context,
                          builder: (_) => const PartyFormSheet(),
                        );
                        if (id != null && mounted) setState(() => _selectedPartyId = id);
                      },
                      icon: Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: c.brand,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Icon(LucideIcons.userPlus, size: 18, color: c.brandOn),
                      ),
                      itemBuilder: (_) => const [
                        PopupMenuItem(value: false, child: Text('New party')),
                        PopupMenuItem(value: true, child: Text('From contacts')),
                      ],
                    ),
                ],
              ),
              if (showBalances && ctrl.parties.any((p) => p.isReceivable)) ...[
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: () => CollectTodayScreen.open(context),
                    icon: const Icon(LucideIcons.route, size: 16),
                    label: const Text('Collect today'),
                  ),
                ),
              ],
              const SizedBox(height: 10),

              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    _filterChip('All (${ctrl.parties.length})', _PartyFilter.all),
                    if (hasStars) _filterChip('Favourites', _PartyFilter.favourites),
                    _filterChip('Customers', _PartyFilter.customers),
                    _filterChip('Suppliers', _PartyFilter.suppliers),
                    if (showBalances) ...[
                      _filterChip('To Collect', _PartyFilter.receivable),
                      _filterChip('To Pay', _PartyFilter.payable),
                      _filterChip('Overdue', _PartyFilter.overdue),
                      _filterChip('Settled', _PartyFilter.settled),
                    ],
                    if (ctrl.archivedParties.isNotEmpty)
                      _filterChip(
                        'Archived (${ctrl.archivedParties.length})',
                        _PartyFilter.archived,
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const Divider(height: 1),

        Expanded(
          child: filtered.isEmpty
              ? EmptyStateView(
                  icon: LucideIcons.users,
                  title: ctrl.parties.isEmpty
                      ? 'No parties in your Khata yet'
                      : 'No matching parties',
                  description: ctrl.parties.isEmpty
                      ? 'Add customers and suppliers to keep track of who owes what.'
                      : 'Try clearing your search or switching filter chips.',
                  actionLabel:
                      ctrl.parties.isEmpty && ctrl.canCreate ? 'Add a party' : null,
                  onAction: ctrl.parties.isEmpty
                      ? () => showSmrtSheet(
                            context: context,
                            builder: (_) => const PartyFormSheet(),
                          )
                      : null,
                  otherLabel: ctrl.parties.isEmpty && ctrl.canImport ? 'Bring them from another app' : null,
                  onOther: () => TransferScreen.startImport(context),
                )
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(14, 10, 14, 90),
                  itemCount: filtered.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, idx) {
                    final s = filtered[idx];
                    final isSelected = isSplit && s.party.id == _selectedPartyId;
                    return _partyCard(context, s, isSelected, isSplit, fmt, showBalances);
                  },
                ),
        ),
      ],
    );

    if (!isSplit) return listColumn;

    return Row(
      children: [
        SizedBox(width: 410, child: listColumn),
        VerticalDivider(width: 1, color: c.border),
        Expanded(
          child: _selectedPartyId == null
              ? const EmptyStateView(
                  icon: LucideIcons.bookOpen,
                  title: 'Select a Party',
                  description:
                      'Choose any customer or supplier on the left to inspect their running balance statement and post entries.',
                )
              : PartyDetailScreen(
                  key: ValueKey(_selectedPartyId),
                  partyId: _selectedPartyId!,
                  embedded: true,
                  onDeleted: () => setState(() => _selectedPartyId = null),
                ),
        ),
      ],
    );
  }

  Widget _filterChip(String label, _PartyFilter value) {
    final c = context.colors;
    final sel = _filter == value;
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: ChoiceChip(
        label: Text(label),
        selected: sel,
        visualDensity: VisualDensity.compact,
        selectedColor: c.brandSoft,
        labelStyle: TextStyle(
          fontSize: 12,
          fontWeight: sel ? FontWeight.w700 : FontWeight.w500,
          color: sel ? c.brand : c.inkSecondary,
        ),
        onSelected: (_) => setState(() => _filter = value),
      ),
    );
  }

  Widget _partyCard(
    BuildContext context,
    PartySummary s,
    bool isSelected,
    bool isSplit,
    String Function(Money) fmt,
    bool showBalances,
  ) {
    final c = context.colors;
    final p = s.party;
    final balColor = !showBalances
        ? c.inkMuted
        : s.isReceivable ? c.credit : (s.isPayable ? c.debit : c.inkMuted);

    return Material(
      color: isSelected ? c.brandSoft.withValues(alpha: 0.65) : c.surface,
      borderRadius: BorderRadius.circular(13),
      child: InkWell(
        borderRadius: BorderRadius.circular(13),
        onTap: () {
          LedgerScope.of(context).noteOpenedRecord('party:${p.id}');
          if (isSplit) {
            setState(() => _selectedPartyId = p.id);
          } else {
            Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => PartyDetailScreen(partyId: p.id),
              ),
            );
          }
        },
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(13),
            border: Border.all(
              color: isSelected ? c.brand : c.border,
              width: isSelected ? 1.4 : 1,
            ),
          ),
          child: Row(
            children: [
              PartyAvatar(
                initials: p.initials,
                seed: p.id,
                size: 40,
                photoBase64: p.photoBase64,
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            p.name,
                            style: const TextStyle(
                              fontWeight: FontWeight.w600,
                              fontSize: 14,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (showBalances && s.hasOverdue)
                          Padding(
                            padding: const EdgeInsets.only(left: 4),
                            child: Icon(
                              LucideIcons.triangleAlert,
                              size: 13,
                              color: c.warning,
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      [
                        p.partyType.label,
                        if (p.city.isNotEmpty) p.city,
                        if (p.areaRoute.isNotEmpty) p.areaRoute,
                        if (s.lastEntryDate != null)
                          DateHelpers.relativeLabel(s.lastEntryDate!),
                      ].join(' · '),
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
              const SizedBox(width: 10),
              if (showBalances) Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    fmt(s.netBalance.abs()),
                    style: SmrtTheme.numeric(size: 15, color: balColor),
                  ),
                  Text(
                    s.isReceivable
                        ? 'You\'ll Get'
                        : (s.isPayable ? 'You\'ll Give' : 'Settled'),
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: balColor,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
