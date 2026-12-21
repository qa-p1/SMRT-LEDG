import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/models/party.dart';
import '../../core/state/ledger_controller.dart';
import '../sheets/party_form_sheet.dart';
import '../theme/app_theme.dart';
import 'common_widgets.dart';
import 'sheet_parts.dart';

bool partyMatches(PartySummary s, String query) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return true;
  final p = s.party;
  final digits = q.replaceAll(RegExp(r'[^0-9]'), '');
  return [p.name, p.city, p.areaRoute, p.gstin, p.tags, p.partyGroup, p.category]
          .any((t) => t.toLowerCase().contains(q)) ||
      (digits.length >= 3 &&
          '${p.phone},${p.secondaryPhones}'.replaceAll(RegExp(r'[^0-9,]'), '').contains(digits));
}

/// A field that shows the chosen party and opens a list with search.
class PartyPickerField extends StatelessWidget {
  final String? partyId;
  final ValueChanged<String>? onChanged;
  final String label;

  const PartyPickerField({
    super.key,
    required this.partyId,
    required this.onChanged,
    this.label = 'Party *',
  });

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final id = partyId;
    final chosen = id == null ? null : ctrl.getPartySummary(id);
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onChanged == null
          ? null
          : () async {
              final picked = await showSmrtSheet<String>(
                context: context,
                builder: (_) => const PartyPickerSheet(),
              );
              if (picked != null) onChanged!(picked);
            },
      child: InputDecorator(
        isEmpty: chosen == null,
        decoration: InputDecoration(
          labelText: label,
          enabled: onChanged != null,
          prefixIcon: const Icon(LucideIcons.users, size: 17),
          suffixIcon: onChanged == null ? null : const Icon(LucideIcons.chevronDown, size: 16),
        ),
        child: chosen == null
            ? null
            : Text(chosen.party.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
    );
  }
}

/// Returns the id of the chosen party.
class PartyPickerSheet extends StatefulWidget {
  final String title;
  final bool Function(PartySummary)? where;
  final bool canAdd;

  const PartyPickerSheet({
    super.key,
    this.title = 'Choose a party',
    this.where,
    this.canAdd = true,
  });

  @override
  State<PartyPickerSheet> createState() => _PartyPickerSheetState();
}

class _PartyPickerSheetState extends State<PartyPickerSheet> {
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    final id = await showSmrtSheet<String>(
      context: context,
      builder: (_) => PartyFormSheet(initialName: _search.text.trim()),
    );
    if (id != null && mounted) Navigator.of(context).pop(id);
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final c = context.colors;
    final text = Theme.of(context).textTheme;
    final list = [
      for (final s in ctrl.parties)
        if ((widget.where?.call(s) ?? true) && partyMatches(s, _search.text)) s,
    ]..sort((a, b) => a.party.name.toLowerCase().compareTo(b.party.name.toLowerCase()));
    final canAdd = widget.canAdd && ctrl.canCreate;

    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.75,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 16, 12, 10),
            child: Row(
              children: [
                Expanded(child: Text(widget.title, style: text.headlineSmall)),
                IconButton(
                  tooltip: 'Close',
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(LucideIcons.x, size: 18),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 22),
            child: TextField(
              controller: _search,
              autofocus: ctrl.parties.length > 8,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                hintText: 'Name, phone, city or area',
                prefixIcon: Icon(LucideIcons.search, size: 17),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: list.isEmpty && !canAdd
                ? const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 22),
                    child: SheetNote('No party matches.'),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(10, 0, 10, 16),
                    itemCount: list.length + (canAdd ? 1 : 0),
                    itemBuilder: (context, i) {
                      if (canAdd && i == 0) {
                        return ListTile(
                          leading: Icon(LucideIcons.userPlus, size: 20, color: c.brand),
                          title: Text(
                            _search.text.trim().isEmpty
                                ? 'Add a new party'
                                : 'Add "${_search.text.trim()}"',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: c.brand, fontWeight: FontWeight.w600),
                          ),
                          onTap: _add,
                        );
                      }
                      final s = list[i - (canAdd ? 1 : 0)];
                      return ListTile(
                        leading: PartyAvatar(
                          initials: s.party.initials,
                          seed: s.party.id,
                          size: 36,
                          photoBase64: s.party.photoBase64,
                        ),
                        title: Text(s.party.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                        subtitle: Text(
                          [
                            s.party.partyType.label,
                            if (s.party.phone.isNotEmpty) s.party.phone,
                            if (s.party.city.isNotEmpty) s.party.city,
                          ].join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: text.bodySmall,
                        ),
                        trailing: !ctrl.canViewBalances || s.isSettled
                            ? null
                            : Text(
                                ctrl.formatBalance(s.netBalance.abs()),
                                style: SmrtTheme.numeric(
                                  size: 13,
                                  color: s.isReceivable ? c.credit : c.debit,
                                ),
                              ),
                        onTap: () => Navigator.of(context).pop(s.party.id),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
