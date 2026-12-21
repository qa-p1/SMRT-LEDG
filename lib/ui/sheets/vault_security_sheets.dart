import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/constants/accounting_constants.dart';
import '../../core/constants/indian_states.dart';
import '../../core/models/party.dart';
import '../../core/models/payment_account.dart';
import '../../core/services/reminder_service.dart';
import '../../core/state/ledger_controller.dart';
import '../../core/utils/indian_currency.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';

/// Sheet for creating a brand new encrypted `.smrtledg` vault.
class CreateVaultSheet extends StatefulWidget {
  const CreateVaultSheet({super.key});

  @override
  State<CreateVaultSheet> createState() => _CreateVaultSheetState();
}

class _CreateVaultSheetState extends State<CreateVaultSheet> {
  final _formKey = GlobalKey<FormState>();
  final _businessCtrl = TextEditingController();
  final _ownerCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _gstinCtrl = TextEditingController();
  final _upiCtrl = TextEditingController();
  final _cashCtrl = TextEditingController(text: '0');
  final _bankCtrl = TextEditingController(text: '0');
  final _passCtrl = TextEditingController();
  final _confirmCtrl = TextEditingController();

  String _stateCode = '27';
  bool _gstEnabled = true;
  bool _obscurePass = true;
  bool _submitting = false;

  @override
  void dispose() {
    _businessCtrl.dispose();
    _ownerCtrl.dispose();
    _phoneCtrl.dispose();
    _gstinCtrl.dispose();
    _upiCtrl.dispose();
    _cashCtrl.dispose();
    _bankCtrl.dispose();
    _passCtrl.dispose();
    _confirmCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _submitting = true);
    try {
      final ctrl = LedgerScope.of(context);
      await ctrl.createNewVault(
        businessName: _businessCtrl.text.trim(),
        password: _passCtrl.text,
        ownerName: _ownerCtrl.text.trim(),
        phone: _phoneCtrl.text.trim(),
        stateCode: _stateCode,
        gstin: _gstEnabled ? _gstinCtrl.text.trim().toUpperCase() : '',
        upiId: _upiCtrl.text.trim(),
        gstEnabled: _gstEnabled,
        openingCash: double.tryParse(_cashCtrl.text.trim()) ?? 0,
        openingBank: double.tryParse(_bankCtrl.text.trim()) ?? 0,
      );
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } catch (e) {
      if (mounted) {
        showSmrtSnack(context, 'Could not create vault: $e', isError: true);
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final strength = IndianCurrency.passwordStrength(_passCtrl.text);
    final strengthColors = [
      c.border,
      c.debit,
      c.warning,
      c.brass,
      c.credit,
    ];
    final strengthLabels = ['Enter password', 'Weak', 'Fair', 'Strong', 'Vault-grade'];

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(22, 18, 22, 24),
      child: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: c.brandSoft,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(LucideIcons.shieldPlus, size: 20, color: c.brand),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Create Encrypted Vault',
                          style: Theme.of(context).textTheme.headlineSmall),
                      Text(
                        'Single portable .$kVaultFileExtension file · AES-256-GCM locked',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(LucideIcons.x, size: 18),
                ),
              ],
            ),
            const SizedBox(height: 18),
            TextFormField(
              controller: _businessCtrl,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(
                labelText: 'Business / Shop Name *',
                hintText: 'e.g. Shree Ganesh Traders',
                prefixIcon: Icon(LucideIcons.store, size: 18),
              ),
              validator: (v) => (v == null || v.trim().isEmpty)
                  ? 'Business name is required'
                  : null,
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    controller: _ownerCtrl,
                    textCapitalization: TextCapitalization.words,
                    decoration: const InputDecoration(
                      labelText: 'Owner Name',
                      hintText: 'Optional',
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextFormField(
                    controller: _phoneCtrl,
                    keyboardType: TextInputType.phone,
                    decoration: const InputDecoration(
                      labelText: 'Phone Number',
                      hintText: '+91 98...',
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: _stateCode,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Business State (Place of Origin)',
                prefixIcon: Icon(LucideIcons.mapPin, size: 18),
              ),
              items: kIndianStates
                  .map(
                    (s) => DropdownMenuItem(
                      value: s.code,
                      child: Text(s.displayLabel, overflow: TextOverflow.ellipsis),
                    ),
                  )
                  .toList(),
              onChanged: (v) => setState(() => _stateCode = v ?? '27'),
            ),
            const SizedBox(height: 12),
            SmrtSurface(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              color: c.surfaceElevated,
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Enable Indian GST Mode',
                            style: Theme.of(context).textTheme.titleMedium),
                        Text(
                          'Turn ON for CGST/SGST/IGST billing, GSTIN & GSTR reports. Can be toggled anytime.',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  Switch.adaptive(
                    value: _gstEnabled,
                    activeTrackColor: c.brand,
                    onChanged: (v) => setState(() => _gstEnabled = v),
                  ),
                ],
              ),
            ),
            if (_gstEnabled) ...[
              const SizedBox(height: 12),
              TextFormField(
                controller: _gstinCtrl,
                textCapitalization: TextCapitalization.characters,
                decoration: const InputDecoration(
                  labelText: 'Business GSTIN (Optional)',
                  hintText: '27AAAAA0000A1Z5',
                  prefixIcon: Icon(LucideIcons.badgeCheck, size: 18),
                ),
                onChanged: (val) {
                  final sc = GstinValidator.extractStateCode(val);
                  if (sc != null && sc != _stateCode) {
                    setState(() => _stateCode = sc);
                  }
                },
                validator: (v) {
                  if (v == null || v.trim().isEmpty) return null;
                  if (!GstinValidator.isValid(v)) {
                    return 'Invalid 15-character GSTIN format';
                  }
                  return null;
                },
              ),
            ],
            const SizedBox(height: 12),
            TextFormField(
              controller: _upiCtrl,
              decoration: const InputDecoration(
                labelText: 'Business UPI ID (Optional — shown on bills & reminders)',
                hintText: 'yourshop@okhdfcbank',
                prefixIcon: Icon(LucideIcons.qrCode, size: 18),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    controller: _cashCtrl,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(
                      labelText: 'Opening Cash (₹)',
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextFormField(
                    controller: _bankCtrl,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(
                      labelText: 'Opening Bank (₹)',
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            Text(
              'MASTER VAULT PASSWORD',
              style: Theme.of(context).textTheme.labelSmall,
            ),
            const SizedBox(height: 6),
            TextFormField(
              controller: _passCtrl,
              obscureText: _obscurePass,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: 'Vault Password *',
                hintText: 'Minimum 6 characters',
                prefixIcon: const Icon(LucideIcons.lockKeyhole, size: 18),
                suffixIcon: IconButton(
                  onPressed: () => setState(() => _obscurePass = !_obscurePass),
                  icon: Icon(
                    _obscurePass ? LucideIcons.eye : LucideIcons.eyeOff,
                    size: 18,
                  ),
                ),
              ),
              validator: (v) {
                if (v == null || v.length < 6) {
                  return 'Use at least 6 characters to encrypt your ledger';
                }
                return null;
              },
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                ...List.generate(4, (i) {
                  return Expanded(
                    child: Container(
                      height: 4,
                      margin: EdgeInsets.only(right: i < 3 ? 4 : 0),
                      decoration: BoxDecoration(
                        color: i < strength ? strengthColors[strength] : c.surfaceSubtle,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  );
                }),
                const SizedBox(width: 10),
                Text(
                  strengthLabels[strength],
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: strength > 0 ? strengthColors[strength] : c.inkMuted,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _confirmCtrl,
              obscureText: _obscurePass,
              decoration: const InputDecoration(
                labelText: 'Confirm Password *',
                prefixIcon: Icon(LucideIcons.shieldCheck, size: 18),
              ),
              validator: (v) =>
                  v != _passCtrl.text ? 'Passwords do not match' : null,
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Icon(LucideIcons.info, size: 14, color: c.inkMuted),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'Zero-knowledge encryption: your password is never stored anywhere. Keep it safe.',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(fontSize: 11.5),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: _submitting ? null : _submit,
                icon: _submitting
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                      )
                    : const Icon(LucideIcons.lock, size: 17),
                label: Text(_submitting ? 'Encrypting Vault...' : 'Create & Unlock Vault'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Password unlock dialog/sheet for opening an existing `.smrtledg` file.
class UnlockVaultSheet extends StatefulWidget {
  final String vaultTitle;
  final String fileName;
  final String? encryptionLabel;
  final Future<void> Function(String password) onUnlock;

  const UnlockVaultSheet({
    super.key,
    required this.vaultTitle,
    required this.fileName,
    this.encryptionLabel,
    required this.onUnlock,
  });

  @override
  State<UnlockVaultSheet> createState() => _UnlockVaultSheetState();
}

class _UnlockVaultSheetState extends State<UnlockVaultSheet> {
  final _passCtrl = TextEditingController();
  bool _obscure = true;
  bool _loading = false;
  String? _error;

  @override
  void dispose() {
    _passCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_passCtrl.text.isEmpty) {
      setState(() => _error = 'Please enter your vault password.');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await widget.onUnlock(_passCtrl.text);
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString();
          _loading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 18, 22, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: c.brandSoft,
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Icon(LucideIcons.lockKeyholeOpen, size: 20, color: c.brand),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(widget.vaultTitle,
                        style: Theme.of(context).textTheme.headlineSmall,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis),
                    Text(
                      widget.fileName,
                      style: SmrtTheme.mono(size: 11.5, color: c.inkMuted),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              IconButton(
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(LucideIcons.x, size: 18),
              ),
            ],
          ),
          if (widget.encryptionLabel != null) ...[
            const SizedBox(height: 10),
            StatusTag(
              label: widget.encryptionLabel!,
              fg: c.brand,
              bg: c.brandSoft,
              icon: LucideIcons.shield,
            ),
          ],
          const SizedBox(height: 16),
          TextField(
            controller: _passCtrl,
            obscureText: _obscure,
            autofocus: true,
            onSubmitted: (_) => _submit(),
            decoration: InputDecoration(
              labelText: 'Master Vault Password',
              hintText: 'Enter password to decrypt SQLite ledger',
              prefixIcon: const Icon(LucideIcons.keyRound, size: 18),
              suffixIcon: IconButton(
                onPressed: () => setState(() => _obscure = !_obscure),
                icon: Icon(
                  _obscure ? LucideIcons.eye : LucideIcons.eyeOff,
                  size: 18,
                ),
              ),
              errorText: _error,
            ),
          ),
          const SizedBox(height: 18),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: _loading ? null : _submit,
              icon: _loading
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                    )
                  : const Icon(LucideIcons.lockOpen, size: 17),
              label: Text(_loading ? 'Decrypting Vault...' : 'Unlock Vault'),
            ),
          ),
        ],
      ),
    );
  }
}

/// Sheet for rotating the master encryption password of the active vault.
class ChangePasswordSheet extends StatefulWidget {
  const ChangePasswordSheet({super.key});

  @override
  State<ChangePasswordSheet> createState() => _ChangePasswordSheetState();
}

class _ChangePasswordSheetState extends State<ChangePasswordSheet> {
  final _formKey = GlobalKey<FormState>();
  final _currentCtrl = TextEditingController();
  final _newCtrl = TextEditingController();
  final _confirmCtrl = TextEditingController();
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _currentCtrl.dispose();
    _newCtrl.dispose();
    _confirmCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await LedgerScope.of(context).changeVaultPassword(
        currentPassword: _currentCtrl.text,
        newPassword: _newCtrl.text,
      );
      if (mounted) {
        Navigator.of(context).pop(true);
        showSmrtSnack(context, 'Master password updated & vault re-encrypted.');
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString();
          _saving = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 18, 22, 24),
      child: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Change Vault Password',
                style: Theme.of(context).textTheme.headlineSmall),
            const SizedBox(height: 4),
            Text(
              'Generates a fresh 256-bit salt & re-encrypts your .smrtledg file.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _currentCtrl,
              obscureText: true,
              decoration: InputDecoration(
                labelText: 'Current Password',
                errorText: _error,
              ),
              validator: (v) =>
                  (v == null || v.isEmpty) ? 'Enter current password' : null,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _newCtrl,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: 'New Password (min 6 chars)',
              ),
              validator: (v) => (v == null || v.length < 6)
                  ? 'Minimum 6 characters required'
                  : null,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _confirmCtrl,
              obscureText: true,
              decoration: const InputDecoration(labelText: 'Confirm New Password'),
              validator: (v) =>
                  v != _newCtrl.text ? 'Passwords do not match' : null,
            ),
            const SizedBox(height: 18),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: _saving ? null : _submit,
                child: Text(_saving ? 'Re-encrypting...' : 'Update Password'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Sheet for adding or editing a Cash / Bank / UPI Payment Account.
class PaymentAccountSheet extends StatefulWidget {
  final PaymentAccount? existing;
  const PaymentAccountSheet({super.key, this.existing});

  @override
  State<PaymentAccountSheet> createState() => _PaymentAccountSheetState();
}

class _PaymentAccountSheetState extends State<PaymentAccountSheet> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameCtrl;
  late final TextEditingController _openingCtrl;
  late final TextEditingController _acctNoCtrl;
  late final TextEditingController _ifscCtrl;
  late final TextEditingController _upiCtrl;
  late AccountType _type;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _nameCtrl = TextEditingController(text: e?.name ?? '');
    _openingCtrl =
        TextEditingController(text: (e?.openingBalance ?? 0).toStringAsFixed(0));
    _acctNoCtrl = TextEditingController(text: e?.accountNumber ?? '');
    _ifscCtrl = TextEditingController(text: e?.ifscCode ?? '');
    _upiCtrl = TextEditingController(text: e?.upiId ?? '');
    _type = e?.accountType ?? AccountType.bank;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _openingCtrl.dispose();
    _acctNoCtrl.dispose();
    _ifscCtrl.dispose();
    _upiCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    await LedgerScope.of(context).savePaymentAccount(
      id: widget.existing?.id,
      name: _nameCtrl.text.trim(),
      accountType: _type,
      accountNumber: _acctNoCtrl.text.trim(),
      ifscCode: _ifscCtrl.text.trim(),
      upiId: _upiCtrl.text.trim(),
      openingBalance: double.tryParse(_openingCtrl.text.trim()) ?? 0,
      isDefault: widget.existing?.isDefault ?? false,
    );
    if (mounted) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(22, 18, 22, 24),
      child: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.existing == null ? 'Add Cash / Bank Account' : 'Edit Account',
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: 14),
            SegmentedButton<AccountType>(
              segments: AccountType.values
                  .map((t) => ButtonSegment(value: t, label: Text(t.label)))
                  .toList(),
              selected: {_type},
              onSelectionChanged: (s) => setState(() => _type = s.first),
            ),
            const SizedBox(height: 14),
            TextFormField(
              controller: _nameCtrl,
              decoration: const InputDecoration(
                labelText: 'Account Name *',
                hintText: 'e.g. SBI Current Account / Shop Petty Cash',
              ),
              validator: (v) =>
                  (v == null || v.trim().isEmpty) ? 'Name is required' : null,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _openingCtrl,
              keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
              decoration: const InputDecoration(labelText: 'Opening Balance (₹)'),
            ),
            if (_type == AccountType.bank) ...[
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextFormField(
                      controller: _acctNoCtrl,
                      decoration: const InputDecoration(labelText: 'Account No'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextFormField(
                      controller: _ifscCtrl,
                      textCapitalization: TextCapitalization.characters,
                      decoration: const InputDecoration(labelText: 'IFSC Code'),
                    ),
                  ),
                ],
              ),
            ],
            if (_type != AccountType.cash) ...[
              const SizedBox(height: 12),
              TextFormField(
                controller: _upiCtrl,
                decoration: const InputDecoration(
                  labelText: 'Linked UPI ID (Optional)',
                  hintText: 'shopname@okaxis',
                ),
              ),
            ],
            const SizedBox(height: 18),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: _save,
                child: const Text('Save Account'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Interactive WhatsApp / SMS Payment Reminder Sheet (English & Hinglish).
class PaymentReminderSheet extends StatefulWidget {
  final PartySummary partySummary;
  const PaymentReminderSheet({super.key, required this.partySummary});

  @override
  State<PaymentReminderSheet> createState() => _PaymentReminderSheetState();
}

class _PaymentReminderSheetState extends State<PaymentReminderSheet> {
  bool _hinglish = false;

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final c = context.colors;
    final message = ReminderService.buildReminderMessage(
      business: ctrl.profile,
      partySummary: widget.partySummary,
      hinglish: _hinglish,
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 18, 22, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text('Payment Reminder',
                    style: Theme.of(context).textTheme.headlineSmall),
              ),
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(value: false, label: Text('English')),
                  ButtonSegment(value: true, label: Text('Hinglish')),
                ],
                selected: {_hinglish},
                onSelectionChanged: (s) => setState(() => _hinglish = s.first),
              ),
            ],
          ),
          const SizedBox(height: 14),
          SmrtSurface(
            color: c.surfaceElevated,
            padding: const EdgeInsets.all(14),
            child: SelectableText(
              message,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(height: 1.45),
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: message));
                    if (context.mounted) {
                      Navigator.of(context).pop();
                      showSmrtSnack(context, 'Reminder copied to clipboard.');
                    }
                  },
                  icon: const Icon(LucideIcons.copy, size: 16),
                  label: const Text('Copy Text'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton.icon(
                  onPressed: () async {
                    await SharePlus.instance.share(
                      ShareParams(
                        text: message,
                        subject:
                            'Payment Reminder — ${ctrl.profile.businessName}',
                      ),
                    );
                    if (context.mounted) Navigator.of(context).pop();
                  },
                  icon: const Icon(LucideIcons.send, size: 16),
                  label: const Text('Share / WhatsApp'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
