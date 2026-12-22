import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/models/vault_entities.dart';
import '../../core/state/ledger_controller.dart';
import '../l10n/material.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';
import '../widgets/save_status_banner.dart';

/// Shown after a file is opened that more than one person uses, or that has an owner PIN. Nothing
/// in the file is shown until someone picks their profile.
class ProfileGateScreen extends StatefulWidget {
  const ProfileGateScreen({super.key});

  @override
  State<ProfileGateScreen> createState() => _ProfileGateScreenState();
}

class _ProfileGateScreenState extends State<ProfileGateScreen> {
  final _pinCtrl = TextEditingController();
  String? _chosenId;
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _pinCtrl.dispose();
    super.dispose();
  }

  VaultProfile? _chosen(LedgerController ctrl) {
    final all = ctrl.profiles;
    if (all.length == 1) return all.single;
    return all.where((p) => p.id == _chosenId).firstOrNull;
  }

  Future<void> _enter(LedgerController ctrl, VaultProfile profile) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ctrl.switchProfile(profile, pin: _pinCtrl.text);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
    if (!mounted) return;
    _pinCtrl.clear();
    setState(() => _busy = false);
  }

  void _choose(LedgerController ctrl, VaultProfile profile) {
    setState(() {
      _chosenId = profile.id;
      _error = null;
      _pinCtrl.clear();
    });
    if (!profile.hasPin) _enter(ctrl, profile);
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final c = context.colors;
    final text = Theme.of(context).textTheme;
    final chosen = _chosen(ctrl);

    return Scaffold(
      backgroundColor: c.canvas,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: SmrtSurface(
                padding: const EdgeInsets.all(22),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SmrtBrandMark(size: 44),
                    const SizedBox(height: 14),
                    Text('Who is using this file?', style: text.headlineSmall),
                    const SizedBox(height: 4),
                    PlainText(ctrl.profile.businessName, style: text.bodySmall),
                    const SizedBox(height: 16),
                    for (final p in ctrl.profiles)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Material(
                          color: p.id == chosen?.id ? c.brandSoft : c.surfaceSubtle,
                          borderRadius: BorderRadius.circular(12),
                          child: ListTile(
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                            selected: p.id == chosen?.id,
                            enabled: !_busy,
                            leading: Icon(
                              p.isOwner ? LucideIcons.shieldCheck : LucideIcons.user,
                              size: 20,
                              color: c.brand,
                            ),
                            title: PlainText(p.name, style: text.titleMedium),
                            subtitle: Text(p.role.label, style: text.bodySmall),
                            onTap: () => _choose(ctrl, p),
                          ),
                        ),
                      ),
                    if (chosen != null && chosen.hasPin) ...[
                      const SizedBox(height: 8),
                      TextField(
                        key: ValueKey(chosen.id),
                        controller: _pinCtrl,
                        autofocus: true,
                        obscureText: true,
                        keyboardType: TextInputType.number,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                          LengthLimitingTextInputFormatter(8),
                        ],
                        decoration: InputDecoration(
                          labelText: 'PIN for ${chosen.name}',
                          errorText: _error,
                          errorMaxLines: 3,
                        ),
                        onSubmitted: _busy ? null : (_) => _enter(ctrl, chosen),
                      ),
                      const SizedBox(height: 12),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton(
                          onPressed: _busy ? null : () => _enter(ctrl, chosen),
                          child: const Text('Continue'),
                        ),
                      ),
                    ] else if (_error != null)
                      Text(_error!, style: text.bodySmall?.copyWith(color: c.debit)),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      children: [
                        TextButton.icon(
                          onPressed: _busy ? null : () => lockWithCare(context),
                          icon: const Icon(LucideIcons.lock, size: 15),
                          label: const Text('Lock file'),
                        ),
                        if (chosen != null && chosen.isOwner && chosen.hasPin)
                          TextButton(
                            onPressed: _busy
                                ? null
                                : () => showSmrtSheet(
                                      context: context,
                                      maxDialogWidth: 460,
                                      builder: (_) => const ResetOwnerPinSheet(),
                                    ),
                            child: const Text('Forgot owner PIN?'),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Sets a new owner PIN after checking the 24-word recovery key.
class ResetOwnerPinSheet extends StatefulWidget {
  const ResetOwnerPinSheet({super.key});

  @override
  State<ResetOwnerPinSheet> createState() => _ResetOwnerPinSheetState();
}

class _ResetOwnerPinSheetState extends State<ResetOwnerPinSheet> {
  final _keyCtrl = TextEditingController();
  final _pinCtrl = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _keyCtrl.dispose();
    _pinCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await LedgerScope.of(context)
          .resetOwnerPin(recoveryKey: _keyCtrl.text.trim(), newPin: _pinCtrl.text);
      if (!mounted) return;
      Navigator.of(context).pop();
      showSmrtSnack(context, 'New owner PIN set.');
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = '$e';
          _busy = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(22, 18, 22, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Set a new owner PIN', style: text.headlineSmall),
          const SizedBox(height: 6),
          Text(
            'Everyone who uses this file knows its password, so only the recovery key can prove you are the owner.',
            style: text.bodySmall,
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _keyCtrl,
            maxLines: 3,
            autocorrect: false,
            enableSuggestions: false,
            decoration: const InputDecoration(labelText: '24-word recovery key'),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _pinCtrl,
            obscureText: true,
            keyboardType: TextInputType.number,
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(8),
            ],
            decoration: InputDecoration(
              labelText: 'New owner PIN',
              helperText: '4 to 8 digits',
              errorText: _error,
              errorMaxLines: 3,
            ),
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: _busy ? null : _submit,
              child: Text(_busy ? 'Checking...' : 'Set new PIN'),
            ),
          ),
        ],
      ),
    );
  }
}
