import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/constants/accounting_constants.dart';
import '../../core/constants/indian_states.dart';
import '../../core/models/money.dart';
import '../../core/models/party.dart';
import '../../core/models/payment_account.dart';
import '../../core/services/reminder_service.dart';
import '../../core/state/ledger_controller.dart';
import '../../core/utils/date_helpers.dart';
import '../../core/utils/indian_currency.dart';
import '../theme/app_theme.dart';
import '../widgets/attachments.dart';
import '../widgets/common_widgets.dart';
import '../widgets/sheet_parts.dart';
import '../widgets/upi_qr_widget.dart';

/// New Vault Wizard (§3.5, §4 Phase 2, §4 Phase 6):
/// - No hardcoded default state (`_stateCode` starts empty unless auto-filled from GSTIN or chosen!)
/// - Configurable FY Start Month (April default), Business Type, Bank/UPI/Udyam
/// - Mandatory password-loss acknowledgment checkbox
/// - Displays generated 24-word Recovery Key upon vault creation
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
  final _addressCtrl = TextEditingController();
  final _cityCtrl = TextEditingController();
  final _gstinCtrl = TextEditingController();
  final _panCtrl = TextEditingController();
  final _udyamCtrl = TextEditingController();
  final _upiCtrl = TextEditingController();
  final _bankNameCtrl = TextEditingController();
  final _bankAcctCtrl = TextEditingController();
  final _bankIfscCtrl = TextEditingController();
  final _cashCtrl = TextEditingController(text: '0');
  final _bankCtrl = TextEditingController(text: '0');
  final _passCtrl = TextEditingController();
  final _confirmCtrl = TextEditingController();
  String _logo = '';
  String _signature = '';

  String? _stateCode; // Intentionally unselected until user picks or enters GSTIN (§3.5)
  BusinessType _businessType = BusinessType.wholesale;
  int _fyStartMonth = 4;
  bool _gstEnabled = true;
  bool _obscurePass = true;
  bool _acknowledgeNoReset = false;
  bool _submitting = false;

  @override
  void dispose() {
    _businessCtrl.dispose();
    _ownerCtrl.dispose();
    _phoneCtrl.dispose();
    _addressCtrl.dispose();
    _cityCtrl.dispose();
    _gstinCtrl.dispose();
    _panCtrl.dispose();
    _udyamCtrl.dispose();
    _upiCtrl.dispose();
    _bankNameCtrl.dispose();
    _bankAcctCtrl.dispose();
    _bankIfscCtrl.dispose();
    _cashCtrl.dispose();
    _bankCtrl.dispose();
    _passCtrl.dispose();
    _confirmCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    if (_stateCode == null || _stateCode!.isEmpty) {
      showSmrtSnack(context, 'Please select your business state.', isError: true);
      return;
    }
    if (!_acknowledgeNoReset) {
      showSmrtSnack(
        context,
        'Please confirm that you understand there is no password reset.',
        isError: true,
      );
      return;
    }

    setState(() => _submitting = true);
    try {
      final ctrl = LedgerScope.of(context);
      final recoveryPhrase = await ctrl.createNewVault(
        businessName: _businessCtrl.text.trim(),
        password: _passCtrl.text,
        stateCode: _stateCode!,
        ownerName: _ownerCtrl.text.trim(),
        phone: _phoneCtrl.text.trim(),
        address: _addressCtrl.text.trim(),
        city: _cityCtrl.text.trim(),
        gstin: _gstEnabled ? _gstinCtrl.text.trim().toUpperCase() : '',
        pan: _panCtrl.text.trim().toUpperCase(),
        udyamNo: _udyamCtrl.text.trim().toUpperCase(),
        upiId: _upiCtrl.text.trim(),
        bankName: _bankNameCtrl.text.trim(),
        bankAccountNo: _bankAcctCtrl.text.trim(),
        bankIfsc: _bankIfscCtrl.text.trim().toUpperCase(),
        logoBase64: _logo,
        signatureBase64: _signature,
        businessType: _businessType,
        gstEnabled: _gstEnabled,
        fyStartMonth: _fyStartMonth,
        openingCash: Money.tryParse(_cashCtrl.text.trim()) ?? Money.zero,
        openingBank: Money.tryParse(_bankCtrl.text.trim()) ?? Money.zero,
      );
      if (mounted) {
        Navigator.of(context).pop(recoveryPhrase);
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
    final strengthColors = [c.border, c.debit, c.warning, c.brass, c.credit];
    final strengthLabels = ['Enter password', 'Weak', 'Fair', 'Strong', 'Vault-grade'];
    final computedFy = DateHelpers.currentFinancialYear(startMonth: _fyStartMonth);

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
                      Text('Create Encrypted Vault (v2)',
                          style: Theme.of(context).textTheme.headlineSmall),
                      Text(
                        'Portable .$kVaultFileExtension · Argon2id + AES-256-GCM · FY $computedFy',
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
            const SizedBox(height: 16),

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
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: DropdownButtonFormField<BusinessType>(
                    initialValue: _businessType,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Business Type'),
                    items: BusinessType.values
                        .map((b) => DropdownMenuItem(
                            value: b,
                            child: Text(b.label, overflow: TextOverflow.ellipsis)))
                        .toList(),
                    onChanged: (v) =>
                        setState(() => _businessType = v ?? BusinessType.wholesale),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: DropdownButtonFormField<int>(
                    initialValue: _fyStartMonth,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'FY Start Month'),
                    items: const [
                      DropdownMenuItem(value: 4, child: Text('April (Indian FY)')),
                      DropdownMenuItem(value: 1, child: Text('January (Calendar)')),
                      DropdownMenuItem(value: 7, child: Text('July')),
                      DropdownMenuItem(value: 10, child: Text('October')),
                    ],
                    onChanged: (v) => setState(() => _fyStartMonth = v ?? 4),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    controller: _ownerCtrl,
                    textCapitalization: TextCapitalization.words,
                    decoration: const InputDecoration(labelText: 'Owner Name'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextFormField(
                    controller: _phoneCtrl,
                    keyboardType: TextInputType.phone,
                    decoration: const InputDecoration(labelText: 'Phone Number'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              initialValue: _stateCode,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Business State *',
                hintText: 'Select your state / UT',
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
              onChanged: (v) => setState(() => _stateCode = v),
              validator: (v) => (v == null || v.isEmpty) ? 'Select state' : null,
            ),
            const SizedBox(height: 10),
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
                          'Turn ON for CGST/SGST/UTGST/IGST billing, GSTIN & GSTR exports. Toggle anytime.',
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
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    flex: 3,
                    child: TextFormField(
                      controller: _gstinCtrl,
                      textCapitalization: TextCapitalization.characters,
                      decoration: const InputDecoration(
                        labelText: 'Business GSTIN (Optional)',
                        hintText: '27AAAAA0000A1Z5',
                      ),
                      onChanged: (val) {
                        final sc = GstinValidator.extractStateCode(val);
                        final pan = GstinValidator.extractPan(val);
                        if (sc != null) setState(() => _stateCode = sc);
                        if (pan != null && _panCtrl.text.isEmpty) {
                          _panCtrl.text = pan;
                        }
                      },
                      validator: (v) {
                        if (v == null || v.trim().isEmpty) return null;
                        return GstinValidator.isValid(v) ? null : 'Invalid GSTIN';
                      },
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 2,
                    child: TextFormField(
                      controller: _panCtrl,
                      textCapitalization: TextCapitalization.characters,
                      decoration: const InputDecoration(labelText: 'PAN'),
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    controller: _upiCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Business UPI ID',
                      hintText: 'shop@okhdfcbank',
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextFormField(
                    controller: _udyamCtrl,
                    textCapitalization: TextCapitalization.characters,
                    decoration: const InputDecoration(
                      labelText: 'Udyam No (MSME)',
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    controller: _cashCtrl,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(labelText: 'Opening Cash (₹)'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextFormField(
                    controller: _bankCtrl,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(labelText: 'Opening Bank (₹)'),
                  ),
                ),
              ],
            ),
            MoreOptions(
              title: 'Address, bank details, logo and signature',
              children: [
                Text(
                  'These appear on your bills. You can fill them in later under Vault.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 10),
                TextFormField(
                  controller: _addressCtrl,
                  decoration: const InputDecoration(labelText: 'Address'),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextFormField(
                        controller: _cityCtrl,
                        textCapitalization: TextCapitalization.words,
                        decoration: const InputDecoration(labelText: 'City'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextFormField(
                        controller: _bankNameCtrl,
                        decoration: const InputDecoration(labelText: 'Bank'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextFormField(
                        controller: _bankAcctCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(labelText: 'Account number'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextFormField(
                        controller: _bankIfscCtrl,
                        textCapitalization: TextCapitalization.characters,
                        decoration: const InputDecoration(labelText: 'IFSC'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    PictureField(
                      label: 'Logo',
                      base64: _logo,
                      asPng: true,
                      onChanged: (v) => setState(() => _logo = v),
                    ),
                    const SizedBox(width: 16),
                    PictureField(
                      label: 'Signature',
                      base64: _signature,
                      asPng: true,
                      width: 150,
                      onChanged: (v) => setState(() => _signature = v),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 10),

            Text('MASTER VAULT PASSWORD',
                style: Theme.of(context).textTheme.labelSmall),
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
              validator: (v) => (v == null || v.length < 6)
                  ? 'Use at least 6 characters to encrypt your ledger'
                  : null,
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
                        color:
                            i < strength ? strengthColors[strength] : c.surfaceSubtle,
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
            const SizedBox(height: 10),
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
            const SizedBox(height: 12),

            // Mandatory Zero-Knowledge Warning Checkbox (§4 Phase 6)
            SmrtSurface(
              color: c.warningSoft.withValues(alpha: 0.7),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: CheckboxListTile(
                value: _acknowledgeNoReset,
                onChanged: (v) => setState(() => _acknowledgeNoReset = v ?? false),
                controlAffinity: ListTileControlAffinity.leading,
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: Text(
                  'I understand: if I lose both my password and 24-word recovery key, the data is gone permanently. There is no cloud reset.',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: c.warning,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: _submitting ? null : _submit,
                icon: _submitting
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white),
                      )
                    : const Icon(LucideIcons.lock, size: 17),
                label: Text(
                  _submitting ? 'Encrypting with Argon2id...' : 'Create & Unlock Vault',
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// One-time printable 24-word Recovery Key modal shown after vault creation or rotation (§3.3).
class RecoveryKeyRevealSheet extends StatelessWidget {
  final String recoveryPhrase;
  final String vaultName;

  const RecoveryKeyRevealSheet({
    super.key,
    required this.recoveryPhrase,
    required this.vaultName,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final words = recoveryPhrase.split(' ');

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(22, 18, 22, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(LucideIcons.keyRound, size: 22, color: c.brass),
              const SizedBox(width: 10),
              Expanded(
                child: Text('Save Your 24-Word Recovery Key',
                    style: Theme.of(context).textTheme.headlineSmall),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'Write this down or print it for "$vaultName". If you ever forget your master password, these 24 words unlock the same encrypted data key. Shown ONCE.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 14),
          SmrtSurface(
            color: c.surfaceElevated,
            padding: const EdgeInsets.all(14),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: List.generate(words.length, (i) {
                return Container(
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                  decoration: BoxDecoration(
                    color: c.surface,
                    borderRadius: BorderRadius.circular(7),
                    border: Border.all(color: c.border),
                  ),
                  child: Text(
                    '${i + 1}. ${words[i]}',
                    style: SmrtTheme.mono(size: 12, color: c.inkPrimary),
                  ),
                );
              }),
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: recoveryPhrase));
                    if (context.mounted) {
                      showSmrtSnack(context, 'Recovery key copied — store it offline safely.');
                    }
                  },
                  icon: const Icon(LucideIcons.copy, size: 16),
                  label: const Text('Copy Phrase'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('I Saved It Safely'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Password OR 24-word Recovery Key unlock sheet (§3.3).
class UnlockVaultSheet extends StatefulWidget {
  final String vaultTitle;
  final String fileName;
  final String? encryptionLabel;
  final bool hasRecoverySlot;
  final Future<void> Function(String passwordOrRecovery) onUnlock;

  const UnlockVaultSheet({
    super.key,
    required this.vaultTitle,
    required this.fileName,
    this.encryptionLabel,
    this.hasRecoverySlot = false,
    required this.onUnlock,
  });

  @override
  State<UnlockVaultSheet> createState() => _UnlockVaultSheetState();
}

class _UnlockVaultSheetState extends State<UnlockVaultSheet> {
  final _passCtrl = TextEditingController();
  bool _obscure = true;
  bool _useRecovery = false;
  bool _loading = false;
  String? _error;

  @override
  void dispose() {
    _passCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_passCtrl.text.trim().isEmpty) {
      setState(() => _error = _useRecovery
          ? 'Enter your 24-word recovery phrase.'
          : 'Please enter your vault password.');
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
          const SizedBox(height: 14),
          TextField(
            controller: _passCtrl,
            obscureText: !_useRecovery && _obscure,
            maxLines: _useRecovery ? 3 : 1,
            autofocus: true,
            onSubmitted: _useRecovery ? null : (_) => _submit(),
            decoration: InputDecoration(
              labelText: _useRecovery
                  ? '24-Word Recovery Key'
                  : 'Master Vault Password',
              hintText: _useRecovery
                  ? 'Enter all 24 words separated by spaces'
                  : 'Enter password to decrypt SQLite ledger',
              prefixIcon: Icon(
                _useRecovery ? LucideIcons.fileKey : LucideIcons.keyRound,
                size: 18,
              ),
              suffixIcon: _useRecovery
                  ? null
                  : IconButton(
                      onPressed: () => setState(() => _obscure = !_obscure),
                      icon: Icon(
                        _obscure ? LucideIcons.eye : LucideIcons.eyeOff,
                        size: 18,
                      ),
                    ),
              errorText: _error,
            ),
          ),
          if (widget.hasRecoverySlot) ...[
            const SizedBox(height: 6),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: () => setState(() {
                  _useRecovery = !_useRecovery;
                  _passCtrl.clear();
                  _error = null;
                }),
                child: Text(
                  _useRecovery
                      ? 'Use Master Password instead'
                      : 'Forgot password? Use 24-Word Recovery Key',
                ),
              ),
            ),
          ],
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: _loading ? null : _submit,
              icon: _loading
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white),
                    )
                  : const Icon(LucideIcons.lockOpen, size: 17),
              label: Text(_loading ? 'Deriving Argon2id Key...' : 'Unlock Vault'),
            ),
          ),
        ],
      ),
    );
  }
}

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
        showSmrtSnack(
          context,
          'Master password rotated (32-byte DEK re-wrapped in place).',
        );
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
              'The old password stops working. Your entries and recovery key stay the same.',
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
                child: Text(_saving ? 'Re-wrapping DEK...' : 'Update Password'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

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
  late final TextEditingController _odCtrl;
  late AccountType _type;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _nameCtrl = TextEditingController(text: e?.name ?? '');
    _openingCtrl = TextEditingController(
      text: (e?.openingBalance ?? Money.zero).toInputString(trimZeroDecimals: true),
    );
    _acctNoCtrl = TextEditingController(text: e?.accountNumber ?? '');
    _ifscCtrl = TextEditingController(text: e?.ifscCode ?? '');
    _upiCtrl = TextEditingController(text: e?.upiId ?? '');
    _odCtrl = TextEditingController(
      text: e == null || e.overdraftLimit.isZero
          ? ''
          : e.overdraftLimit.toInputString(trimZeroDecimals: true),
    );
    _type = e?.accountType ?? AccountType.bank;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _openingCtrl.dispose();
    _acctNoCtrl.dispose();
    _ifscCtrl.dispose();
    _upiCtrl.dispose();
    _odCtrl.dispose();
    super.dispose();
  }

  bool _hidesOpening(LedgerController ctrl) =>
      widget.existing != null && !ctrl.canViewBalances;

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    final ctrl = LedgerScope.of(context);
    final saved = await runWithFeedback(
      context,
      () => ctrl.savePaymentAccount(
        id: widget.existing?.id,
        name: _nameCtrl.text.trim(),
        accountType: _type,
        accountNumber: _acctNoCtrl.text.trim(),
        ifscCode: _ifscCtrl.text.trim(),
        upiId: _upiCtrl.text.trim(),
        overdraftLimit: Money.tryParse(_odCtrl.text.trim()) ?? Money.zero,
        // Null keeps the stored amount, which this profile may not be allowed to see.
        openingBalance: _hidesOpening(ctrl)
            ? null
            : Money.tryParse(_openingCtrl.text.trim()) ?? Money.zero,
        isDefault: widget.existing?.isDefault ?? false,
      ),
    );
    if (saved && mounted) Navigator.of(context).pop(true);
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
            DropdownButtonFormField<AccountType>(
              initialValue: _type,
              decoration: const InputDecoration(labelText: 'Account Type'),
              items: AccountType.values
                  .map((t) => DropdownMenuItem(value: t, child: Text(t.label)))
                  .toList(),
              onChanged: (v) => setState(() => _type = v ?? AccountType.bank),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _nameCtrl,
              decoration: const InputDecoration(
                labelText: 'Account Name *',
                hintText: 'e.g. SBI Current Account / Shop Petty Cash',
              ),
              validator: (v) =>
                  (v == null || v.trim().isEmpty) ? 'Name is required' : null,
            ),
            if (!_hidesOpening(LedgerScope.of(context))) ...[
              const SizedBox(height: 12),
              TextFormField(
                controller: _openingCtrl,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true, signed: true),
                decoration: const InputDecoration(labelText: 'Opening Balance (₹)'),
              ),
            ],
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
              const SizedBox(height: 12),
              TextFormField(
                controller: _odCtrl,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration:
                    const InputDecoration(labelText: 'Overdraft / CC Limit (₹)'),
              ),
            ],
            if (_type != AccountType.cash && _type != AccountType.pettyCash) ...[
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

/// A payment reminder that the user sends from their own WhatsApp, SMS or email app.
class PaymentReminderSheet extends StatefulWidget {
  final PartySummary partySummary;
  const PaymentReminderSheet({super.key, required this.partySummary});

  @override
  State<PaymentReminderSheet> createState() => _PaymentReminderSheetState();
}

class _PaymentReminderSheetState extends State<PaymentReminderSheet> {
  ReminderLanguage _language = ReminderLanguage.english;
  final _message = TextEditingController();
  bool _written = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_written) _write();
  }

  @override
  void dispose() {
    _message.dispose();
    super.dispose();
  }

  void _write() {
    _written = true;
    _message.text = ReminderService.buildReminderMessage(
      business: LedgerScope.of(context).profile,
      partySummary: widget.partySummary,
      language: _language,
    );
  }

  Future<void> _open(Uri uri, String app) => runWithFeedback(context, () async {
        if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) {
          throw FormatException('$app could not be opened on this device. Use Copy instead.');
        }
      });

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final c = context.colors;
    final party = widget.partySummary.party;
    final upi = ReminderService.buildUpiDeepLink(
      business: ctrl.profile,
      partySummary: widget.partySummary,
    );

    return SheetBody(
      title: 'Send a reminder',
      subtitle: party.name,
      children: [
        if (party.doNotRemind) ...[
          const SheetNote(
            'This party is marked "never remind".',
            icon: LucideIcons.bellOff,
            warning: true,
          ),
          const SizedBox(height: 12),
        ],
        SizedBox(
          width: double.infinity,
          child: SegmentedButton<ReminderLanguage>(
            showSelectedIcon: false,
            segments: [
              for (final l in ReminderLanguage.values) ButtonSegment(value: l, label: Text(l.label)),
            ],
            selected: {_language},
            onSelectionChanged: (s) => setState(() {
              _language = s.first;
              _write();
            }),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _message,
          minLines: 5,
          maxLines: 10,
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(height: 1.4),
          decoration: const InputDecoration(labelText: 'Message'),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              onPressed: () => _open(
                ReminderService.buildWhatsAppUri(phone: party.phone, message: _message.text),
                'WhatsApp',
              ),
              icon: const Icon(LucideIcons.messageCircle, size: 16),
              label: const Text('WhatsApp'),
            ),
            OutlinedButton.icon(
              onPressed: () => _open(
                ReminderService.buildSmsUri(phone: party.phone, message: _message.text),
                'SMS',
              ),
              icon: const Icon(LucideIcons.messageSquare, size: 16),
              label: const Text('SMS'),
            ),
            OutlinedButton.icon(
              onPressed: () => _open(
                ReminderService.buildMailtoUri(
                  email: party.email,
                  subject: 'Payment reminder from ${ctrl.profile.businessName}',
                  message: _message.text,
                ),
                'Email',
              ),
              icon: const Icon(LucideIcons.mail, size: 16),
              label: const Text('Email'),
            ),
            if (ctrl.canExport)
              OutlinedButton.icon(
                onPressed: () => runWithFeedback(
                  context,
                  () => ctrl.exportPartyStatementPdf(party.id, message: _message.text),
                ),
                icon: const Icon(LucideIcons.fileText, size: 16),
                label: const Text('With statement PDF'),
              ),
            OutlinedButton.icon(
              onPressed: () => runWithFeedback(
                context,
                () => Clipboard.setData(ClipboardData(text: _message.text)),
                success: 'Copied.',
              ),
              icon: const Icon(LucideIcons.copy, size: 16),
              label: const Text('Copy'),
            ),
          ],
        ),
        const SizedBox(height: 16),
        if (upi != null)
          Row(
            children: [
              OfflineQrCodeWidget(data: upi, size: 150),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  'If they are with you, they can scan this with any UPI app. It fills in '
                  '${ctrl.formatBalance(widget.partySummary.netBalance)} for ${ctrl.profile.upiId}.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            ],
          )
        else if (widget.partySummary.isReceivable)
          Text(
            'Add your UPI ID in the business profile to include a payment link and QR code.',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(color: c.inkMuted),
          ),
      ],
    );
  }
}
