import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/constants/accounting_constants.dart';
import '../../core/models/account.dart';
import '../../core/models/books.dart';
import '../../core/state/ledger_controller.dart';
import '../sheets/vault_security_sheets.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';
import '../widgets/form_fields.dart';
import '../widgets/page_frame.dart';
import '../widgets/sheet_parts.dart';
import 'statement_page.dart';

/// The chart of accounts: look into an account, add, change or archive one.
class ChartOfAccountsScreen extends StatefulWidget {
  const ChartOfAccountsScreen({super.key});

  @override
  State<ChartOfAccountsScreen> createState() => _ChartOfAccountsScreenState();
}

class _ChartOfAccountsScreenState extends State<ChartOfAccountsScreen> {
  bool _archived = false;
  bool _withoutEmpty = false;

  void _change(LedgerAccount a) => showSmrtSheet<void>(
        context: context,
        builder: (_) {
          final money = LedgerScope.of(context).accounts.where((p) => p.id == a.id).firstOrNull;
          return money != null ? PaymentAccountSheet(existing: money) : AccountSheet(existing: a);
        },
      );

  Future<void> _partner() async {
    final ctrl = LedgerScope.of(context);
    final name = await askForText(context, title: 'New partner', label: 'Name');
    if (name == null || !mounted) return;
    await runWithFeedback(context, () => ctrl.addPartner(name), success: 'Capital and drawings of $name added.');
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final c = context.colors;
    final accounts = [
      for (final a in _archived ? ctrl.archivedAccounts : ctrl.chartOfAccounts)
        if (!_withoutEmpty || !a.currentBalance.isZero) a,
    ];
    return PageFrame(
      title: 'Accounts',
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (ctrl.canEdit)
              FilledButton.icon(
                onPressed: () => showSmrtSheet<void>(context: context, builder: (_) => const AccountSheet()),
                icon: const Icon(LucideIcons.plus, size: 16),
                label: const Text('Account'),
              ),
            if (ctrl.canManageSettings)
              OutlinedButton.icon(
                onPressed: _partner,
                icon: const Icon(LucideIcons.userPlus, size: 16),
                label: const Text('Partner'),
              ),
            FilterChip(
              label: const Text('Only with a balance'),
              selected: _withoutEmpty,
              onSelected: (v) => setState(() => _withoutEmpty = v),
            ),
            FilterChip(label: const Text('Archived'), selected: _archived, onSelected: (v) => setState(() => _archived = v)),
          ],
        ),
        const SizedBox(height: 14),
        if (accounts.isEmpty)
          const EmptyStateView(icon: LucideIcons.listTree, title: 'None', description: 'No account to show here.'),
        for (final g in AccountGroup.values)
          if (accounts.any((a) => a.group == g))
            Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: SmrtSurface(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 6, 14, 6),
                      child: Text(g.label, style: Theme.of(context).textTheme.titleMedium),
                    ),
                    for (final a in accounts)
                      if (a.group == g)
                        InkWell(
                          onTap: ctrl.canViewProfit
                              ? () => openPage<void>(
                                    context,
                                    StatementPage(BookStatement.ledger, accountId: a.id),
                                    maxWidth: 1080,
                                  )
                              : null,
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(14, 4, 4, 4),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(a.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                                      Text('${a.code} · ${a.subGroup}', style: Theme.of(context).textTheme.bodySmall),
                                    ],
                                  ),
                                ),
                                Text(
                                  ctrl.formatBalance(a.currentBalance),
                                  style: SmrtTheme.numeric(
                                    size: 13.5,
                                    color: a.currentBalance.isZero ? c.inkMuted : c.inkPrimary,
                                  ),
                                ),
                                PopupMenuButton<String>(
                                  tooltip: 'Change ${a.name}',
                                  enabled: ctrl.canEdit,
                                  onSelected: (v) => v == 'edit'
                                      ? _change(a)
                                      : runWithFeedback(
                                          context,
                                          () => ctrl.archiveAccount(a.id, archived: !a.isArchived),
                                          success: a.isArchived ? '${a.name} is back.' : '${a.name} archived.',
                                        ),
                                  itemBuilder: (_) => [
                                    const PopupMenuItem(value: 'edit', child: Text('Change')),
                                    if (!a.isSystem && ctrl.canManageSettings)
                                      PopupMenuItem(value: 'archive', child: Text(a.isArchived ? 'Bring back' : 'Archive')),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                  ],
                ),
              ),
            ),
      ],
    );
  }
}

/// Adds or changes an account that is not a cash or bank account.
class AccountSheet extends StatefulWidget {
  final LedgerAccount? existing;
  const AccountSheet({super.key, this.existing});

  @override
  State<AccountSheet> createState() => _AccountSheetState();
}

class _AccountSheetState extends State<AccountSheet> {
  late final _name = TextEditingController(text: widget.existing?.name ?? '');
  late final _sub = TextEditingController(text: widget.existing?.subGroup ?? '');
  late final _opening = TextEditingController(
    text: widget.existing == null || widget.existing!.openingBalance.isZero ? '' : widget.existing!.openingBalance.toInputString(),
  );
  late AccountGroup _group = widget.existing?.group ?? AccountGroup.expenses;
  bool _saving = false;

  @override
  void dispose() {
    for (final t in [_name, _sub, _opening]) {
      t.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final old = widget.existing;
    final subs = {for (final a in ctrl.chartOfAccounts) if (a.group == _group) a.subGroup}.toList();
    final canOpen = _group != AccountGroup.income && _group != AccountGroup.expenses;
    return SheetBody(
      title: old == null ? 'New account' : 'Change ${old.name}',
      children: [
        TextField(
          controller: _name,
          autofocus: old == null,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(labelText: 'Name *'),
        ),
        const SizedBox(height: 10),
        DropdownButtonFormField<AccountGroup>(
          initialValue: _group,
          decoration: InputDecoration(
            labelText: 'Group',
            helperText: old?.isSystem ?? false ? 'The app posts to this account, so its group stays.' : null,
          ),
          items: [for (final g in AccountGroup.values) DropdownMenuItem(value: g, child: Text(g.label))],
          onChanged: old?.isSystem ?? false ? null : (g) => setState(() => _group = g ?? _group),
        ),
        const SizedBox(height: 10),
        TextField(controller: _sub, decoration: const InputDecoration(labelText: 'Sub-group')),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 4,
          children: [
            for (final s in subs) ActionChip(label: Text(s), onPressed: () => setState(() => _sub.text = s)),
          ],
        ),
        if (canOpen) ...[
          const SizedBox(height: 10),
          AmountField(_opening, 'Balance at the start'),
        ],
        const SizedBox(height: 16),
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            onPressed: _saving
                ? null
                : () async {
                    if (_name.text.trim().isEmpty) return showSmrtSnack(context, 'Enter a name.', isError: true);
                    setState(() => _saving = true);
                    final ok = await runWithFeedback(
                      context,
                      () => ctrl.saveLedgerAccount(
                        id: old?.id,
                        code: old?.code ?? ctrl.nextAccountCode(_group),
                        name: _name.text.trim(),
                        group: _group,
                        subGroup: _sub.text.trim(),
                        openingBalance: canOpen ? moneyIn(_opening) : null,
                      ),
                      success: '${_name.text.trim()} saved.',
                    );
                    if (!context.mounted) return;
                    ok ? Navigator.of(context).pop() : setState(() => _saving = false);
                  },
            child: Text(_saving ? 'Saving…' : 'Save'),
          ),
        ),
      ],
    );
  }
}

/// The person's own kinds of expense and income.
class CategoriesScreen extends StatelessWidget {
  const CategoriesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final c = context.colors;
    final all = ctrl.categories(includeArchived: true);
    final names = {for (final a in ctrl.chartOfAccounts) a.id: a.name};
    void edit(EntryCategory? e, {String? parentId, bool income = false}) => showSmrtSheet<void>(
          context: context,
          builder: (_) => _CategorySheet(existing: e, parentId: parentId, isIncome: income),
        );
    Widget part(String title, bool income) {
      final list = [for (final e in all) if (e.isIncome == income) e];
      return Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: SmrtSurface(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 2, 6, 2),
                child: Row(
                  children: [
                    Expanded(child: Text(title, style: Theme.of(context).textTheme.titleMedium)),
                    if (ctrl.canManageSettings)
                      TextButton.icon(
                        onPressed: () => edit(null, income: income),
                        icon: const Icon(LucideIcons.plus, size: 15),
                        label: const Text('Add'),
                      ),
                  ],
                ),
              ),
              if (list.isEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
                  child: Text('None of your own yet.', style: Theme.of(context).textTheme.bodySmall),
                ),
              for (final e in list)
                ListTile(
                  contentPadding: EdgeInsets.only(left: e.parentId == null ? 14 : 34, right: 4),
                  title: Text(e.name, style: TextStyle(color: e.isArchived ? c.inkMuted : null)),
                  subtitle: e.accountId == null && !e.isArchived
                      ? null
                      : Text([if (e.isArchived) 'Archived', ?names[e.accountId]].join(' · ')),
                  trailing: !ctrl.canManageSettings
                      ? null
                      : PopupMenuButton<String>(
                          tooltip: 'Change ${e.name}',
                          onSelected: (v) => switch (v) {
                            'edit' => edit(e),
                            'sub' => edit(null, parentId: e.id, income: income),
                            _ => runWithFeedback(
                                context,
                                () => ctrl.archiveCategory(e.id, archived: !e.isArchived),
                                success: e.isArchived ? '${e.name} is back.' : '${e.name} archived.',
                              ),
                          },
                          itemBuilder: (_) => [
                            const PopupMenuItem(value: 'edit', child: Text('Change')),
                            if (e.parentId == null && !e.isArchived)
                              const PopupMenuItem(value: 'sub', child: Text('Add a kind of it')),
                            PopupMenuItem(value: 'archive', child: Text(e.isArchived ? 'Bring back' : 'Archive')),
                          ],
                        ),
                ),
            ],
          ),
        ),
      );
    }

    return PageFrame(
      title: 'Categories',
      children: [
        part('Expenses', false),
        part('Income', true),
        const SectionHeader(title: 'Always there'),
        const SizedBox(height: 8),
        Wrap(spacing: 6, runSpacing: 6, children: [for (final k in kExpenseCategories) Chip(label: Text(k))]),
      ],
    );
  }
}

class _CategorySheet extends StatefulWidget {
  final EntryCategory? existing;
  final String? parentId;
  final bool isIncome;
  const _CategorySheet({this.existing, this.parentId, required this.isIncome});

  @override
  State<_CategorySheet> createState() => _CategorySheetState();
}

class _CategorySheetState extends State<_CategorySheet> {
  late final _name = TextEditingController(text: widget.existing?.name ?? '');
  late String? _parent = widget.existing?.parentId ?? widget.parentId;
  late String? _account = widget.existing?.accountId;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final group = widget.isIncome ? AccountGroup.income : AccountGroup.expenses;
    final accounts = [for (final a in ctrl.chartOfAccounts) if (a.group == group) a];
    final parents = [
      for (final e in ctrl.categories())
        if (e.isIncome == widget.isIncome && e.parentId == null && e.id != widget.existing?.id) e,
    ];
    return SheetBody(
      title: widget.existing == null ? 'New category' : 'Change ${widget.existing!.name}',
      children: [
        TextField(
          controller: _name,
          autofocus: true,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(labelText: 'Name *', hintText: 'For example: Fuel'),
        ),
        const SizedBox(height: 10),
        DropdownButtonFormField<String?>(
          initialValue: parents.any((p) => p.id == _parent) ? _parent : null,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'A kind of'),
          items: [
            const DropdownMenuItem(value: null, child: Text('Nothing: it stands on its own')),
            for (final p in parents) DropdownMenuItem(value: p.id, child: Text(p.name)),
          ],
          onChanged: (v) => setState(() => _parent = v),
        ),
        if (ctrl.accountingMode == AccountingMode.accountant || _account != null) ...[
          const SizedBox(height: 10),
          DropdownButtonFormField<String?>(
            initialValue: accounts.any((a) => a.id == _account) ? _account : null,
            isExpanded: true,
            menuMaxHeight: 360,
            decoration: const InputDecoration(labelText: 'Goes to the account', helperText: 'For new entries.'),
            items: [
              const DropdownMenuItem(value: null, child: Text('The usual one')),
              for (final a in accounts)
                DropdownMenuItem(value: a.id, child: Text(a.name, overflow: TextOverflow.ellipsis)),
            ],
            onChanged: (v) => setState(() => _account = v),
          ),
        ],
        const SizedBox(height: 16),
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            onPressed: () async {
              final ok = await runWithFeedback(
                context,
                () => ctrl.saveCategory(EntryCategory(
                  id: widget.existing?.id ?? '',
                  name: _name.text,
                  parentId: _parent,
                  isIncome: widget.isIncome,
                  accountId: _account,
                )),
                success: '${_name.text.trim()} saved.',
              );
              if (ok && context.mounted) Navigator.of(context).pop();
            },
            child: const Text('Save'),
          ),
        ),
      ],
    );
  }
}

/// Projects, shops or people that costs and income count for.
class CostCentresScreen extends StatelessWidget {
  const CostCentresScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final all = [...ctrl.costCentres, ...ctrl.archivedCostCentres];
    Future<void> edit(CostCentre? c) async {
      final name = await askForText(
        context,
        title: c == null ? 'New cost centre' : 'Change ${c.name}',
        label: 'Name',
        start: c?.name ?? '',
      );
      if (name == null || !context.mounted) return;
      await runWithFeedback(context, () => ctrl.saveCostCentre(id: c?.id, name: name), success: '$name saved.');
    }

    return PageFrame(
      title: 'Cost centres',
      actions: [
        if (ctrl.canManageSettings)
          IconButton(tooltip: 'Add a cost centre', onPressed: () => edit(null), icon: const Icon(LucideIcons.plus, size: 19)),
      ],
      children: [
        if (all.isEmpty)
          EmptyStateView(
            icon: LucideIcons.folderKanban,
            title: 'No cost centres yet',
            description: 'Add a project, a shop or a van. Then you can say on each entry and bill what it was for, and '
                'see under Reports what each one cost and earned.',
            actionLabel: ctrl.canManageSettings ? 'Add one' : null,
            onAction: () => edit(null),
          )
        else
          SmrtSurface(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              children: [
                for (final c in all)
                  ListTile(
                    contentPadding: const EdgeInsets.only(left: 14, right: 4),
                    title: Text(c.name),
                    subtitle: c.isArchived ? const Text('Archived') : null,
                    trailing: !ctrl.canManageSettings
                        ? null
                        : PopupMenuButton<String>(
                            tooltip: 'Change ${c.name}',
                            onSelected: (v) => v == 'edit'
                                ? edit(c)
                                : runWithFeedback(
                                    context,
                                    () => ctrl.archiveCostCentre(c.id, archived: !c.isArchived),
                                    success: c.isArchived ? '${c.name} is back.' : '${c.name} archived.',
                                  ),
                            itemBuilder: (_) => [
                              const PopupMenuItem(value: 'edit', child: Text('Change')),
                              PopupMenuItem(value: 'archive', child: Text(c.isArchived ? 'Bring back' : 'Archive')),
                            ],
                          ),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}
