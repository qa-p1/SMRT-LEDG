import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/constants/accounting_constants.dart';
import '../../core/constants/indian_states.dart';
import '../../core/models/money.dart';
import '../../core/models/party.dart';
import '../../core/state/ledger_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';

class PartyFormSheet extends StatefulWidget {
  final Party? existing;
  const PartyFormSheet({super.key, this.existing});

  @override
  State<PartyFormSheet> createState() => _PartyFormSheetState();
}

class _PartyFormSheetState extends State<PartyFormSheet> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameCtrl;
  late final TextEditingController _phoneCtrl;
  late final TextEditingController _emailCtrl;
  late final TextEditingController _cityCtrl;
  late final TextEditingController _addressCtrl;
  late final TextEditingController _routeCtrl;
  late final TextEditingController _tagsCtrl;
  late final TextEditingController _gstinCtrl;
  late final TextEditingController _panCtrl;
  late final TextEditingController _udyamCtrl;
  late final TextEditingController _openingCtrl;
  late final TextEditingController _creditLimitCtrl;
  late final TextEditingController _creditDaysCtrl;
  late final TextEditingController _notesCtrl;

  late PartyType _partyType;
  String? _stateCode;
  late bool _openingIsReceivable;
  late bool _doNotRemind;
  bool _initialized = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final p = widget.existing;
    _nameCtrl = TextEditingController(text: p?.name ?? '');
    _phoneCtrl = TextEditingController(text: p?.phone ?? '');
    _emailCtrl = TextEditingController(text: p?.email ?? '');
    _cityCtrl = TextEditingController(text: p?.city ?? '');
    _addressCtrl = TextEditingController(text: p?.address ?? '');
    _routeCtrl = TextEditingController(text: p?.areaRoute ?? '');
    _tagsCtrl = TextEditingController(text: p?.tags ?? '');
    _gstinCtrl = TextEditingController(text: p?.gstin ?? '');
    _panCtrl = TextEditingController(text: p?.pan ?? '');
    _udyamCtrl = TextEditingController(text: p?.udyamNo ?? '');
    _openingIsReceivable = !(p?.openingBalance.isNegative ?? false);
    _openingCtrl = TextEditingController(
      text: p == null || p.openingBalance.isZero
          ? ''
          : p.openingBalance.abs().toInputString(),
    );
    _creditLimitCtrl = TextEditingController(
      text: p == null || p.creditLimit.isZero
          ? ''
          : p.creditLimit.toInputString(trimZeroDecimals: true),
    );
    _creditDaysCtrl = TextEditingController(text: '${p?.creditDays ?? 30}');
    _notesCtrl = TextEditingController(text: p?.notes ?? '');
    _partyType = p?.partyType ?? PartyType.customer;
    _doNotRemind = p?.doNotRemind ?? false;
    if (p != null && p.stateCode.isNotEmpty) {
      _stateCode = p.stateCode;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_initialized) {
      final bizState = LedgerScope.of(context).profile.stateCode;
      if ((_stateCode == null || _stateCode!.isEmpty) && bizState.isNotEmpty) {
        _stateCode = bizState;
      }
      _initialized = true;
    }
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _phoneCtrl.dispose();
    _emailCtrl.dispose();
    _cityCtrl.dispose();
    _addressCtrl.dispose();
    _routeCtrl.dispose();
    _tagsCtrl.dispose();
    _gstinCtrl.dispose();
    _panCtrl.dispose();
    _udyamCtrl.dispose();
    _openingCtrl.dispose();
    _creditLimitCtrl.dispose();
    _creditDaysCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  bool _hidesOpening(LedgerController ctrl) =>
      widget.existing != null && !ctrl.canViewBalances;

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    try {
      final ctrl = LedgerScope.of(context);
      final rawOpen = Money.tryParse(_openingCtrl.text.trim()) ?? Money.zero;
      final signedOpen = _openingIsReceivable ? rawOpen.abs() : -rawOpen.abs();

      final savedId = await ctrl.saveParty(
        id: widget.existing?.id,
        name: _nameCtrl.text.trim(),
        partyType: _partyType,
        phone: _phoneCtrl.text.trim(),
        email: _emailCtrl.text.trim(),
        address: _addressCtrl.text.trim(),
        city: _cityCtrl.text.trim(),
        stateCode: _stateCode ?? ctrl.profile.stateCode,
        gstin: _gstinCtrl.text.trim().toUpperCase(),
        pan: _panCtrl.text.trim().toUpperCase(),
        udyamNo: _udyamCtrl.text.trim().toUpperCase(),
        isMsme: _udyamCtrl.text.trim().isNotEmpty,
        // Null keeps the stored amount, which this profile may not be allowed to see.
        openingBalance: _hidesOpening(ctrl) ? null : signedOpen,
        creditLimit: Money.tryParse(_creditLimitCtrl.text.trim()) ?? Money.zero,
        creditDays: int.tryParse(_creditDaysCtrl.text.trim()) ?? 30,
        areaRoute: _routeCtrl.text.trim(),
        tags: _tagsCtrl.text.trim(),
        notes: _notesCtrl.text.trim(),
        doNotRemind: _doNotRemind,
      );
      if (mounted) {
        Navigator.of(context).pop(savedId);
        showSmrtSnack(
          context,
          widget.existing == null
              ? 'Party "${_nameCtrl.text.trim()}" added to Khata.'
              : 'Party updated.',
        );
      }
    } catch (e) {
      if (mounted) {
        showSmrtSnack(context, 'Failed to save party: $e', isError: true);
        setState(() => _saving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final c = context.colors;
    final gstOn = ctrl.gstEnabled;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(22, 18, 22, 24),
      child: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    widget.existing == null ? 'Add Party to Khata' : 'Edit Party',
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(LucideIcons.x, size: 18),
                ),
              ],
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: SegmentedButton<PartyType>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: PartyType.customer, label: Text('Customer')),
                  ButtonSegment(value: PartyType.supplier, label: Text('Supplier')),
                  ButtonSegment(value: PartyType.both, label: Text('Both')),
                ],
                selected: {_partyType},
                onSelectionChanged: (s) => setState(() => _partyType = s.first),
              ),
            ),
            const SizedBox(height: 14),
            TextFormField(
              controller: _nameCtrl,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(
                labelText: 'Party / Business Name *',
                hintText: 'e.g. Sharma Electronics',
                prefixIcon: Icon(LucideIcons.user, size: 18),
              ),
              validator: (v) => (v == null || v.trim().isEmpty)
                  ? 'Party name is required'
                  : null,
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    controller: _phoneCtrl,
                    keyboardType: TextInputType.phone,
                    decoration: const InputDecoration(
                      labelText: 'Mobile / Phone',
                      prefixIcon: Icon(LucideIcons.phone, size: 17),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextFormField(
                    controller: _cityCtrl,
                    textCapitalization: TextCapitalization.words,
                    decoration: const InputDecoration(
                      labelText: 'City',
                      hintText: 'e.g. Mumbai',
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
                labelText: 'State (Place of Supply)',
                prefixIcon: Icon(LucideIcons.mapPin, size: 17),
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
            ),
            if (gstOn) ...[
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    flex: 3,
                    child: TextFormField(
                      controller: _gstinCtrl,
                      textCapitalization: TextCapitalization.characters,
                      decoration: const InputDecoration(
                        labelText: 'GSTIN (Optional)',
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
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    controller: _routeCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Area / Route',
                      hintText: 'e.g. Market Road',
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextFormField(
                    controller: _udyamCtrl,
                    textCapitalization: TextCapitalization.characters,
                    decoration: const InputDecoration(
                      labelText: 'Udyam No (MSME 45d)',
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Text('OPENING BALANCE & CREDIT TERMS',
                style: Theme.of(context).textTheme.labelSmall),
            const SizedBox(height: 8),
            if (!_hidesOpening(ctrl)) ...[
              Row(
                children: [
                  Expanded(
                    flex: 3,
                    child: TextFormField(
                      controller: _openingCtrl,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      decoration: InputDecoration(
                        labelText: 'Opening Balance (${ctrl.profile.currencySymbol})',
                        hintText: '0.00',
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 3,
                    child: SegmentedButton<bool>(
                      showSelectedIcon: false,
                      segments: [
                        ButtonSegment(
                          value: true,
                          label: Text(
                            'To Collect',
                            style: TextStyle(fontSize: 12, color: c.credit),
                          ),
                        ),
                        ButtonSegment(
                          value: false,
                          label: Text(
                            'To Pay',
                            style: TextStyle(fontSize: 12, color: c.debit),
                          ),
                        ),
                      ],
                      selected: {_openingIsReceivable},
                      onSelectionChanged: (s) =>
                          setState(() => _openingIsReceivable = s.first),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
            ],
            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    controller: _creditLimitCtrl,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(
                      labelText: 'Credit Limit (${ctrl.profile.currencySymbol})',
                      hintText: 'Optional',
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextFormField(
                    controller: _creditDaysCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Credit Days',
                      hintText: '30',
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _addressCtrl,
              decoration: const InputDecoration(labelText: 'Billing Address'),
            ),
            const SizedBox(height: 10),
            TextFormField(
              controller: _notesCtrl,
              maxLines: 2,
              decoration: const InputDecoration(
                labelText: 'Notes / Payment Terms',
              ),
            ),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              value: _doNotRemind,
              onChanged: (v) => setState(() => _doNotRemind = v),
              title: const Text('Do not send payment reminders',
                  style: TextStyle(fontSize: 13)),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: _saving ? null : _save,
                child: Text(widget.existing == null ? 'Save Party' : 'Update Party'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
