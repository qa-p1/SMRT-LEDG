import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/constants/accounting_constants.dart';
import '../../core/constants/indian_states.dart';
import '../../core/models/vault_entities.dart';
import '../../core/state/ledger_controller.dart';
import '../../core/storage/vault_file_store.dart';
import '../../core/utils/date_helpers.dart';
import '../l10n/material.dart';
import '../screens/vault_gate_screen.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';
import '../widgets/party_picker.dart';
import '../widgets/save_status_banner.dart';
import '../widgets/sheet_parts.dart';

final _pinFormat = [
  FilteringTextInputFormatter.digitsOnly,
  LengthLimitingTextInputFormatter(8),
];

/// Who uses this file and what each of them may do.
class ProfilesManagerSheet extends StatelessWidget {
  const ProfilesManagerSheet({super.key});

  Future<void> _add(BuildContext context, LedgerController ctrl) async {
    // With staff around, anyone could pick an owner who has no PIN.
    if (!ctrl.activeProfile!.hasPin) {
      final set = await showSmrtSheet<bool>(
        context: context,
        maxDialogWidth: 420,
        builder: (_) => const ChangePinSheet(
          reason: 'Set your own PIN first, so that nobody else can use the owner profile.',
        ),
      );
      if (set != true || !context.mounted) return;
    }
    await showSmrtSheet<bool>(context: context, builder: (_) => const ProfileFormSheet());
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final c = context.colors;
    final me = ctrl.activeProfile;
    return SheetBody(
      title: 'People who use this file',
      children: [
        const SheetNote(
          'Profiles decide who does what on a shared device, and every change is stamped with a '
          'name. They do not protect the file itself: anyone who knows its password can open it.',
          icon: LucideIcons.shieldAlert,
          warning: true,
        ),
        const SizedBox(height: 10),
        for (final p in ctrl.profiles)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(
              p.isOwner ? LucideIcons.shieldCheck : LucideIcons.user,
              size: 20,
              color: c.brand,
            ),
            title: PlainText(p.name),
            subtitle: Text(
              [
                p.role.label,
                p.hasPin ? 'PIN set' : 'No PIN',
                if (p.id == me?.id) 'using now',
              ].join(' · '),
            ),
            trailing: ctrl.isOwner ? const Icon(LucideIcons.chevronRight, size: 16) : null,
            onTap: !ctrl.isOwner
                ? null
                : () => showSmrtSheet<bool>(
                      context: context,
                      builder: (_) => ProfileFormSheet(existing: p),
                    ),
          ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (ctrl.isOwner)
              FilledButton.icon(
                onPressed: () => _add(context, ctrl),
                icon: const Icon(LucideIcons.userPlus, size: 15),
                label: const Text('Add a person'),
              ),
            OutlinedButton.icon(
              onPressed: () => showSmrtSheet<bool>(
                context: context,
                maxDialogWidth: 420,
                builder: (_) => const ChangePinSheet(),
              ),
              icon: const Icon(LucideIcons.keyRound, size: 15),
              label: Text(me?.hasPin ?? false ? 'Change my PIN' : 'Set my PIN'),
            ),
            if (ctrl.profiles.length > 1)
              OutlinedButton.icon(
                onPressed: ctrl.leaveProfile,
                icon: const Icon(LucideIcons.arrowLeftRight, size: 15),
                label: const Text('Switch person'),
              ),
          ],
        ),
      ],
    );
  }
}

/// Changes the PIN of the profile in use. Returns true when it was changed.
class ChangePinSheet extends StatefulWidget {
  final String? reason;
  const ChangePinSheet({super.key, this.reason});

  @override
  State<ChangePinSheet> createState() => _ChangePinSheetState();
}

class _ChangePinSheetState extends State<ChangePinSheet> {
  final _current = TextEditingController();
  final _new = TextEditingController();
  final _again = TextEditingController();
  bool _saving = false;

  @override
  void dispose() {
    _current.dispose();
    _new.dispose();
    _again.dispose();
    super.dispose();
  }

  Future<void> _save(LedgerController ctrl) async {
    if (_new.text != _again.text) {
      showSmrtSnack(context, 'The two new PINs are not the same.', isError: true);
      return;
    }
    setState(() => _saving = true);
    final ok = await runWithFeedback(
      context,
      () => ctrl.changeOwnPin(currentPin: _current.text, newPin: _new.text),
      success: _new.text.isEmpty ? 'PIN removed.' : 'PIN changed.',
    );
    if (!mounted) return;
    setState(() => _saving = false);
    if (ok) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final hasPin = ctrl.activeProfile?.hasPin ?? false;
    Widget field(TextEditingController t, String label, {String? help}) => Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: TextField(
            controller: t,
            obscureText: true,
            keyboardType: TextInputType.number,
            inputFormatters: _pinFormat,
            decoration: InputDecoration(labelText: label, helperText: help),
          ),
        );
    return SheetBody(
      title: hasPin ? 'Change PIN' : 'Set a PIN',
      subtitle: ctrl.activeProfile?.name,
      children: [
        if (widget.reason != null) ...[SheetNote(widget.reason!), const SizedBox(height: 12)],
        if (hasPin) field(_current, 'Current PIN'),
        field(_new, 'New PIN', help: '4 to 8 digits${hasPin ? '. Leave empty to remove it.' : ''}'),
        field(_again, 'New PIN again'),
        const SizedBox(height: 6),
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            onPressed: _saving || (!hasPin && _new.text.isEmpty && _again.text.isNotEmpty)
                ? null
                : () => _save(ctrl),
            child: const Text('Save PIN'),
          ),
        ),
      ],
    );
  }
}

class ProfileFormSheet extends StatefulWidget {
  final VaultProfile? existing;
  const ProfileFormSheet({super.key, this.existing});

  @override
  State<ProfileFormSheet> createState() => _ProfileFormSheetState();
}

class _ProfileFormSheetState extends State<ProfileFormSheet> {
  late final _old = widget.existing;
  late final _name = TextEditingController(text: _old?.name);
  final _pin = TextEditingController();
  late ProfileRole _role = _old?.role ?? ProfileRole.staff;
  late ProfilePermissions _may = _old?.permissions ?? ProfilePermissions.defaultsForRole(_role);
  bool _saving = false;

  @override
  void dispose() {
    _name.dispose();
    _pin.dispose();
    super.dispose();
  }

  Future<void> _save(LedgerController ctrl) async {
    setState(() => _saving = true);
    final ok = await runWithFeedback(
      context,
      () => ctrl.saveLocalProfile(
        id: _old?.id,
        name: _name.text.trim(),
        role: _role,
        pin: _pin.text,
        permissions: _may,
      ),
      success: '${_name.text.trim()} saved.',
    );
    if (!mounted) return;
    setState(() => _saving = false);
    if (ok) Navigator.of(context).pop(true);
  }

  Future<void> _remove(LedgerController ctrl) async {
    final ok = await confirmAction(
      context,
      title: 'Remove ${_old!.name}?',
      message: 'They can no longer choose this profile. Everything they recorded stays, with their name.',
      action: 'Remove',
      danger: true,
    );
    if (!ok || !mounted) return;
    final done = await runWithFeedback(
      context,
      () => ctrl.removeLocalProfile(_old.id),
      success: '${_old.name} removed.',
    );
    if (done && mounted) Navigator.of(context).pop(true);
  }

  Widget _switch(String label, bool value, ProfilePermissions Function(bool) change) =>
      SwitchListTile.adaptive(
        contentPadding: EdgeInsets.zero,
        dense: true,
        value: value,
        title: Text(label, style: const TextStyle(fontSize: 13.5)),
        onChanged: (v) => setState(() {
          _may = change(v);
          // Once changed by hand, the role's usual permissions no longer describe it.
          _role = ProfileRole.custom;
        }),
      );

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final text = Theme.of(context).textTheme;
    final m = _may;

    return SheetBody(
      title: _old == null ? 'Add a person' : 'Edit ${_old.name}',
      children: [
        TextField(
          controller: _name,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(labelText: 'Name *'),
        ),
        const SizedBox(height: 10),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: DropdownButtonFormField<ProfileRole>(
                key: ValueKey(_role),
                initialValue: _role,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Role'),
                items: [
                  for (final r in ProfileRole.values)
                    DropdownMenuItem(value: r, child: Text(r.label)),
                ],
                onChanged: (r) => setState(() {
                  _role = r ?? _role;
                  if (_role != ProfileRole.custom) {
                    _may = ProfilePermissions.defaultsForRole(_role);
                  }
                }),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: TextField(
                controller: _pin,
                obscureText: true,
                keyboardType: TextInputType.number,
                inputFormatters: _pinFormat,
                decoration: InputDecoration(
                  labelText: _old == null ? 'PIN' : 'New PIN',
                  helperText: _old?.hasPin ?? false ? 'Leave empty to keep it' : '4 to 8 digits',
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (_role == ProfileRole.owner)
          const SheetNote('An owner may do everything, including changing the file password.')
        else ...[
          Text('WHAT THEY MAY DO', style: text.labelSmall),
          _switch("See other people's entries", m.canView, (v) => m.copyWith(canView: v)),
          _switch('Add entries and bills', m.canCreate, (v) => m.copyWith(canCreate: v)),
          _switch('Edit', m.canEdit, (v) => m.copyWith(canEdit: v)),
          _switch('Delete and cancel', m.canDelete, (v) => m.copyWith(canDelete: v)),
          _switch('See balances', m.canViewBalances, (v) => m.copyWith(canViewBalances: v)),
          _switch('See profit', m.canViewProfit, (v) => m.copyWith(canViewProfit: v)),
          _switch('Export and share', m.canExport, (v) => m.copyWith(canExport: v)),
          _switch('Change settings', m.canManageSettings, (v) => m.copyWith(canManageSettings: v)),
          const SizedBox(height: 8),
          Text('LIMIT THEM TO', style: text.labelSmall),
          _Limit(
            label: 'Parties',
            all: 'All parties',
            chosen: [
              for (final id in m.restrictedPartyIds)
                (id, ctrl.getPartySummary(id)?.party.name ?? 'Removed party'),
            ],
            onAdd: () async {
              final id = await showSmrtSheet<String>(
                context: context,
                builder: (_) => PartyPickerSheet(
                  title: 'They may work with',
                  canAdd: false,
                  where: (s) => !m.restrictedPartyIds.contains(s.party.id),
                ),
              );
              if (id != null && mounted) {
                setState(() => _may = m.copyWith(restrictedPartyIds: [...m.restrictedPartyIds, id]));
              }
            },
            onRemove: (id) => setState(
              () => _may = m.copyWith(
                restrictedPartyIds: m.restrictedPartyIds.where((x) => x != id).toList(),
              ),
            ),
          ),
          if (ctrl.branches.isNotEmpty) ...[
            const SizedBox(height: 10),
            _Chips(
              label: 'Branches (none chosen means all)',
              options: {for (final b in ctrl.branches) b.id: b.name},
              chosen: m.restrictedBranchIds,
              onChanged: (v) => setState(() => _may = m.copyWith(restrictedBranchIds: v)),
            ),
          ],
          const SizedBox(height: 10),
          _Chips(
            label: 'Kinds of entry (none chosen means all)',
            options: {
              for (final t in const [
                VoucherType.youGave,
                VoucherType.youGot,
                VoucherType.saleInvoice,
                VoucherType.purchaseBill,
                VoucherType.cashIn,
                VoucherType.cashOut,
              ])
                t.value: t.label,
            },
            chosen: m.restrictedVoucherTypes,
            onChanged: (v) => setState(() => _may = m.copyWith(restrictedVoucherTypes: v)),
          ),
        ],
        const SizedBox(height: 18),
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            onPressed: _saving ? null : () => _save(ctrl),
            child: const Text('Save'),
          ),
        ),
        if (_old != null && _old.id != ctrl.activeProfile?.id) ...[
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: TextButton(
              style: TextButton.styleFrom(foregroundColor: context.colors.debit),
              onPressed: () => _remove(ctrl),
              child: Text('Remove ${_old.name}'),
            ),
          ),
        ],
      ],
    );
  }
}

class _Limit extends StatelessWidget {
  final String label;
  final String all;
  final List<(String, String)> chosen;
  final VoidCallback onAdd;
  final ValueChanged<String> onRemove;

  const _Limit({
    required this.label,
    required this.all,
    required this.chosen,
    required this.onAdd,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 6),
          Text(
            chosen.isEmpty ? '$label: $all' : label,
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final (id, name) in chosen)
                InputChip(label: Text(name), onDeleted: () => onRemove(id)),
              ActionChip(
                avatar: const Icon(LucideIcons.plus, size: 14),
                label: const Text('Choose'),
                onPressed: onAdd,
              ),
            ],
          ),
        ],
      );
}

class _Chips extends StatelessWidget {
  final String label;
  final Map<String, String> options;
  final List<String> chosen;
  final ValueChanged<List<String>> onChanged;

  const _Chips({
    required this.label,
    required this.options,
    required this.chosen,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final MapEntry(key: id, value: name) in options.entries)
                FilterChip(
                  label: Text(name),
                  selected: chosen.contains(id),
                  onSelected: (on) => onChanged(
                    on ? [...chosen, id] : chosen.where((x) => x != id).toList(),
                  ),
                ),
            ],
          ),
        ],
      );
}

/// Shops or offices kept in the same file.
class BranchesManagerSheet extends StatelessWidget {
  const BranchesManagerSheet({super.key});

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final c = context.colors;
    final all = ctrl.allBranches;
    return SheetBody(
      title: 'Branches',
      subtitle: 'Only needed if you keep more than one shop or office in this file.',
      children: [
        if (all.isEmpty) const SheetNote('No branches. All entries belong to the whole business.'),
        for (final b in all)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(LucideIcons.store, size: 20, color: b.isArchived ? c.inkMuted : c.brand),
            title: Text([b.name, if (b.code.isNotEmpty) '(${b.code})'].join(' ')),
            subtitle: Text(
              [
                if (b.isArchived) 'Archived',
                if (b.isDefault) 'Main branch',
                if (b.address.isNotEmpty) b.address,
              ].join(' · '),
            ),
            onTap: () => showSmrtSheet<bool>(
              context: context,
              builder: (_) => BranchFormSheet(existing: b),
            ),
            trailing: TextButton(
              onPressed: () => runWithFeedback(
                context,
                () => ctrl.archiveBranch(b.id, archived: !b.isArchived),
              ),
              child: Text(b.isArchived ? 'Bring back' : 'Archive'),
            ),
          ),
        const SizedBox(height: 10),
        FilledButton.icon(
          onPressed: () => showSmrtSheet<bool>(
            context: context,
            builder: (_) => const BranchFormSheet(),
          ),
          icon: const Icon(LucideIcons.plus, size: 15),
          label: const Text('Add a branch'),
        ),
      ],
    );
  }
}

class BranchFormSheet extends StatefulWidget {
  final BranchRecord? existing;
  const BranchFormSheet({super.key, this.existing});

  @override
  State<BranchFormSheet> createState() => _BranchFormSheetState();
}

class _BranchFormSheetState extends State<BranchFormSheet> {
  late final _old = widget.existing;
  late final _name = TextEditingController(text: _old?.name);
  late final _code = TextEditingController(text: _old?.code);
  late final _address = TextEditingController(text: _old?.address);
  late String? _state = (_old?.stateCode ?? '').isEmpty ? null : _old!.stateCode;
  late bool _main = _old?.isDefault ?? false;

  @override
  void dispose() {
    _name.dispose();
    _code.dispose();
    _address.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    return SheetBody(
      title: _old == null ? 'Add a branch' : 'Edit branch',
      children: [
        Row(
          children: [
            Expanded(
              flex: 3,
              child: TextField(
                controller: _name,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(labelText: 'Name *'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              flex: 2,
              child: TextField(
                controller: _code,
                textCapitalization: TextCapitalization.characters,
                decoration: const InputDecoration(labelText: 'Short code'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _address,
          decoration: const InputDecoration(labelText: 'Address'),
        ),
        const SizedBox(height: 10),
        DropdownButtonFormField<String>(
          initialValue: _state,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'State'),
          items: [
            for (final s in kIndianStates)
              DropdownMenuItem(
                value: s.code,
                child: Text(s.displayLabel, overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged: (v) => setState(() => _state = v),
        ),
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          value: _main,
          onChanged: (v) => setState(() => _main = v),
          title: const Text('This is the main branch', style: TextStyle(fontSize: 13)),
        ),
        const SizedBox(height: 10),
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            onPressed: () async {
              if (_name.text.trim().isEmpty) {
                showSmrtSnack(context, 'Give the branch a name.', isError: true);
                return;
              }
              final ok = await runWithFeedback(
                context,
                () => ctrl.saveBranch(
                  id: _old?.id,
                  name: _name.text,
                  code: _code.text,
                  address: _address.text,
                  stateCode: _state ?? '',
                  isDefault: _main,
                ),
                success: 'Branch saved.',
              );
              if (ok && context.mounted) Navigator.of(context).pop(true);
            },
            child: const Text('Save'),
          ),
        ),
      ],
    );
  }
}

/// One file is one business. Lists the other files used on this device.
class QuickVaultSwitcherSheet extends StatelessWidget {
  const QuickVaultSwitcherSheet({super.key});

  /// Closes the open business, then asks for the password of the chosen one.
  static Future<void> show(BuildContext context) async {
    // The shell goes away when the file closes, so the rest runs above it.
    final root = Navigator.of(context, rootNavigator: true).context;
    final choice = await showSmrtSheet<Object>(
      context: context,
      builder: (_) => const QuickVaultSwitcherSheet(),
    );
    if (choice == null || !root.mounted) return;
    await lockWithCare(root);
    if (!root.mounted || LedgerScope.of(root).isUnlocked) return;
    if (choice is VaultFileRef) await openRecentFile(root, choice);
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final c = context.colors;
    final others =
        ctrl.availableVaults.where((v) => v.id != ctrl.activeVaultRef?.id).toList();
    return SheetBody(
      title: 'Switch business',
      subtitle: '${ctrl.profile.businessName} is saved and locked first.',
      children: [
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Icon(LucideIcons.circleCheck, size: 20, color: c.credit),
          title: PlainText(ctrl.profile.businessName, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: const Text('Open now'),
        ),
        for (final v in others)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(LucideIcons.lock, size: 20, color: c.brand),
            title: PlainText(v.displayName, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text(
              '${v.fileName} · ${DateHelpers.relativeLabel(v.lastModified)}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            onTap: () => Navigator.of(context).pop(v),
          ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: () => Navigator.of(context).pop(true),
          icon: const Icon(LucideIcons.folderOpen, size: 15),
          label: const Text('Open another file or start a new business'),
        ),
      ],
    );
  }
}
