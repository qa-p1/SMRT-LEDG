import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/constants/accounting_constants.dart';
import '../../core/constants/indian_states.dart';
import '../../core/models/money.dart';
import '../../core/models/party.dart';
import '../../core/state/ledger_controller.dart';
import '../l10n/material.dart';
import '../theme/app_theme.dart';
import '../widgets/attachments.dart';
import '../../core/models/custom_field.dart';
import '../widgets/common_widgets.dart';
import '../widgets/custom_fields.dart';
import '../widgets/keys.dart';
import '../widgets/sheet_parts.dart';

class PartyFormSheet extends StatefulWidget {
  final Party? existing;
  final String initialName;
  const PartyFormSheet({super.key, this.existing, this.initialName = ''});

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
  late final TextEditingController _morePhonesCtrl;
  late final TextEditingController _shippingCtrl;
  late final TextEditingController _groupCtrl;
  late final TextEditingController _categoryCtrl;
  late final TextEditingController _discountCtrl;
  String? _priceListId;
  bool _priceListRead = false;
  late String _photo;
  late bool _blockOverLimit;
  DateTime? _openingDate;

  late PartyType _partyType;
  late String _msmeKind = widget.existing?.msmeKind ?? '';
  late bool _msmeAgreement = widget.existing?.msmeAgreement ?? false;
  String? _stateCode;
  late bool _openingIsReceivable;
  late bool _doNotRemind;
  bool _initialized = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final p = widget.existing;
    _nameCtrl = TextEditingController(text: p?.name ?? widget.initialName);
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
    _morePhonesCtrl = TextEditingController(text: p?.secondaryPhones ?? '');
    _shippingCtrl = TextEditingController(text: p?.shippingAddress ?? '');
    _groupCtrl = TextEditingController(text: p?.partyGroup ?? '');
    _categoryCtrl = TextEditingController(text: p?.category == 'General' ? '' : p?.category ?? '');
    _discountCtrl = TextEditingController(
      text: p == null || p.discountRate.bps == 0 ? '' : p.discountRate.format(showPercentSign: false),
    );
    _photo = p?.photoBase64 ?? '';
    _blockOverLimit = p?.creditLimitAction == 'block';
    _openingDate = p?.openingBalanceDate;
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

  bool get _gstinLooksMistyped =>
      _gstinCtrl.text.trim().length == 15 && GstinValidator.isValid(_gstinCtrl.text) && !GstinValidator.checkDigitFits(_gstinCtrl.text);

  @override
  void dispose() {
    _own.dispose();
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
    _morePhonesCtrl.dispose();
    _shippingCtrl.dispose();
    _groupCtrl.dispose();
    _categoryCtrl.dispose();
    _discountCtrl.dispose();
    super.dispose();
  }

  bool _hidesOpening(LedgerController ctrl) =>
      widget.existing != null && !ctrl.canViewBalances;

  late final _own = CustomFieldDraft(widget.existing?.id);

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
        isMsme: _msmeKind.isNotEmpty || _udyamCtrl.text.trim().isNotEmpty,
        msmeKind: _msmeKind,
        msmeAgreement: _msmeAgreement,
        // Null keeps the stored amount, which this profile may not be allowed to see.
        openingBalance: _hidesOpening(ctrl) ? null : signedOpen,
        openingBalanceDate: _hidesOpening(ctrl) ? null : _openingDate,
        creditLimitAction: _blockOverLimit ? 'block' : 'warn',
        discountRate: RateBps.tryParse(_discountCtrl.text) ?? RateBps.zero,
        secondaryPhones: _morePhonesCtrl.text.trim(),
        shippingAddress: _shippingCtrl.text.trim(),
        partyGroup: _groupCtrl.text.trim(),
        category: _categoryCtrl.text.trim(),
        photoBase64: _photo,
        creditLimit: Money.tryParse(_creditLimitCtrl.text.trim()) ?? Money.zero,
        creditDays: int.tryParse(_creditDaysCtrl.text.trim()) ?? 30,
        areaRoute: _routeCtrl.text.trim(),
        tags: _tagsCtrl.text.trim(),
        notes: _notesCtrl.text.trim(),
        doNotRemind: _doNotRemind,
        ownFields: _own.changed,
      );
      if (ctrl.priceListOf(savedId)?.id != _priceListId) await ctrl.setPriceListOf(savedId, _priceListId);
      if (mounted) {
        Navigator.of(context).pop(savedId);
        showSmrtSnack(
          context,
          widget.existing == null
              ? '${_nameCtrl.text.trim()} added.'
              : 'Changes saved.',
        );
      }
    } catch (e) {
      if (mounted) {
        showSmrtSnack(context, 'Failed to save party: $e', isError: true);
        setState(() => _saving = false);
      }
    }
  }

  Widget _pair(Widget a, Widget b, {int flexA = 1, int flexB = 1}) => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(flex: flexA, child: a),
          const SizedBox(width: 10),
          Expanded(flex: flexB, child: b),
        ],
      );

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final symbol = ctrl.profile.currencySymbol;
    if (!_priceListRead) {
      _priceListRead = true;
      _priceListId = ctrl.priceListOf(widget.existing?.id)?.id;
    }
    final samePhone = ctrl.findPartiesByPhone(
      '${_phoneCtrl.text},${_morePhonesCtrl.text}',
      exceptPartyId: widget.existing?.id,
    );
    const gap = SizedBox(height: 12);
    const money = TextInputType.numberWithOptions(decimal: true);

    return SaveKeys(
      onSave: _saving ? null : _save,
      child: Form(
      key: _formKey,
      child: SheetBody(
        title: widget.existing == null ? 'Add a party' : 'Edit ${widget.existing!.name}',
        children: [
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
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              PictureField(
                label: 'Photo',
                base64: _photo,
                onChanged: (v) => setState(() => _photo = v),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  children: [
                    TextFormField(
                      controller: _nameCtrl,
                      textCapitalization: TextCapitalization.words,
                      decoration: const InputDecoration(
                        labelText: 'Name *',
                        hintText: 'Person or business',
                      ),
                      validator: (v) =>
                          (v == null || v.trim().isEmpty) ? 'Enter a name' : null,
                    ),
                    gap,
                    TextFormField(
                      controller: _phoneCtrl,
                      keyboardType: TextInputType.phone,
                      onChanged: (_) => setState(() {}),
                      decoration: const InputDecoration(labelText: 'Phone'),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (samePhone.isNotEmpty) ...[
            const SizedBox(height: 8),
            SheetNote(
              'This number is already used by ${samePhone.map((p) => p.name).join(', ')}. '
              'You can still save; two parties may share a phone.',
              icon: LucideIcons.triangleAlert,
              warning: true,
            ),
          ],
          if (!_hidesOpening(ctrl)) ...[
            gap,
            _pair(
              TextFormField(
                controller: _openingCtrl,
                keyboardType: money,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  labelText: 'Old balance',
                  prefixText: '$symbol ',
                  hintText: '0.00',
                ),
              ),
              DropdownButtonFormField<bool>(
                initialValue: _openingIsReceivable,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Who owes it'),
                items: const [
                  DropdownMenuItem(value: true, child: Text('They owe you')),
                  DropdownMenuItem(value: false, child: Text('You owe them')),
                ],
                onChanged: (v) => setState(() => _openingIsReceivable = v ?? true),
              ),
            ),
            if (_openingCtrl.text.trim().isNotEmpty) ...[
              gap,
              DateButton(
                label: 'Balance as on',
                date: _openingDate ?? DateTime.now(),
                last: DateTime.now(),
                onPicked: (d) => setState(() => _openingDate = d),
              ),
            ],
          ],
          const SizedBox(height: 4),
          MoreOptions(
            title: 'Credit and reminders',
            children: [
              _pair(
                TextFormField(
                  controller: _creditDaysCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Pays within',
                    suffixText: 'days',
                  ),
                ),
                TextFormField(
                  controller: _creditLimitCtrl,
                  keyboardType: money,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    labelText: 'Credit limit',
                    prefixText: '$symbol ',
                    hintText: 'No limit',
                  ),
                ),
              ),
              if (_creditLimitCtrl.text.trim().isNotEmpty)
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  value: _blockOverLimit,
                  onChanged: (v) => setState(() => _blockOverLimit = v),
                  title: const Text('Stop entries above the limit', style: TextStyle(fontSize: 13)),
                  subtitle: Text(
                    _blockOverLimit ? 'New credit is refused.' : 'You only see a warning.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              gap,
              TextFormField(
                controller: _discountCtrl,
                keyboardType: money,
                decoration: const InputDecoration(
                  labelText: 'Usual discount on bills',
                  suffixText: '%',
                ),
              ),
              if (ctrl.priceLists.isNotEmpty && _partyType != PartyType.supplier) ...[
                gap,
                DropdownButtonFormField<String>(
                  initialValue: _priceListId ?? '',
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Price list'),
                  items: [
                    const DropdownMenuItem(value: '', child: Text('The usual prices')),
                    for (final l in ctrl.priceLists)
                      DropdownMenuItem(value: l.id, child: Text(l.name, overflow: TextOverflow.ellipsis)),
                  ],
                  onChanged: (v) => setState(() => _priceListId = (v ?? '').isEmpty ? null : v),
                ),
              ],
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                value: _doNotRemind,
                onChanged: (v) => setState(() => _doNotRemind = v),
                title: const Text('Never remind this party', style: TextStyle(fontSize: 13)),
              ),
            ],
          ),
          MoreOptions(
            title: 'Address and tax',
            initiallyOpen: _gstinCtrl.text.isNotEmpty,
            children: [
              if (ctrl.gstEnabled) ...[
                TextFormField(
                  controller: _gstinCtrl,
                  textCapitalization: TextCapitalization.characters,
                  decoration: InputDecoration(
                    labelText: 'GSTIN',
                    // Only a warning: a number that is on the bill must be possible to save.
                    helperText: _gstinLooksMistyped ? 'The last character does not fit. Look for a typing mistake.' : 'Fills in the state and PAN',
                    helperStyle: _gstinLooksMistyped ? TextStyle(color: context.colors.warning) : null,
                    helperMaxLines: 2,
                  ),
                  onChanged: (val) {
                    setState(() {});
                    final sc = GstinValidator.extractStateCode(val);
                    final pan = GstinValidator.extractPan(val);
                    if (sc != null) setState(() => _stateCode = sc);
                    if (pan != null && _panCtrl.text.isEmpty) _panCtrl.text = pan;
                  },
                  validator: (v) {
                    if (v == null || v.trim().isEmpty) return null;
                    return GstinValidator.isValid(v) ? null : 'This GSTIN is not valid';
                  },
                ),
                gap,
              ],
              TextFormField(
                controller: _addressCtrl,
                decoration: const InputDecoration(labelText: 'Billing address'),
              ),
              gap,
              TextFormField(
                controller: _shippingCtrl,
                decoration: const InputDecoration(
                  labelText: 'Delivery address, if different',
                ),
              ),
              gap,
              _pair(
                TextFormField(
                  controller: _cityCtrl,
                  textCapitalization: TextCapitalization.words,
                  decoration: const InputDecoration(labelText: 'City'),
                ),
                DropdownButtonFormField<String>(
                  key: ValueKey(_stateCode),
                  initialValue: _stateCode,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'State'),
                  items: [
                    for (final s in kIndianStates)
                      DropdownMenuItem(
                        value: s.code,
                        child: Text(s.displayLabel, overflow: TextOverflow.ellipsis),
                      ),
                  ],
                  onChanged: (v) => setState(() => _stateCode = v),
                ),
              ),
              gap,
              _pair(
                TextFormField(
                  controller: _panCtrl,
                  textCapitalization: TextCapitalization.characters,
                  decoration: const InputDecoration(labelText: 'PAN'),
                ),
                TextFormField(
                  controller: _udyamCtrl,
                  textCapitalization: TextCapitalization.characters,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(labelText: 'Udyam (MSME) no.'),
                ),
              ),
              if (_partyType != PartyType.customer) ...[
                DropdownButtonFormField<String>(
                  initialValue: _msmeKind,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Registered as (MSME)'),
                  items: const [
                    DropdownMenuItem(value: '', child: Text('Not registered, or not known')),
                    DropdownMenuItem(value: 'micro', child: Text('Micro enterprise')),
                    DropdownMenuItem(value: 'small', child: Text('Small enterprise')),
                    DropdownMenuItem(value: 'medium', child: Text('Medium enterprise')),
                    DropdownMenuItem(value: 'trader', child: Text('Trader')),
                  ],
                  onChanged: (v) => setState(() => _msmeKind = v ?? ''),
                ),
                if (_msmeKind == 'micro' || _msmeKind == 'small' || (_msmeKind.isEmpty && _udyamCtrl.text.trim().isNotEmpty))
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    value: _msmeAgreement,
                    onChanged: (v) => setState(() => _msmeAgreement = v ?? false),
                    title: const Text('Payment days are agreed in writing'),
                    subtitle: Text(_msmeAgreement
                        ? 'Bills are to be paid by the agreed day, at most 45 days.'
                        : 'Without that, bills are to be paid within 15 days.'),
                  ),
              ],
            ],
          ),
          MoreOptions(
            title: 'More details',
            children: [
              _pair(
                TextFormField(
                  controller: _routeCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Area or route',
                    hintText: 'Market Road',
                  ),
                ),
                TextFormField(
                  controller: _groupCtrl,
                  decoration: const InputDecoration(labelText: 'Group'),
                ),
              ),
              gap,
              _pair(
                TextFormField(
                  controller: _categoryCtrl,
                  decoration: const InputDecoration(labelText: 'Category'),
                ),
                TextFormField(
                  controller: _tagsCtrl,
                  decoration: const InputDecoration(labelText: 'Tags', hintText: 'vip, monthly'),
                ),
              ),
              gap,
              TextFormField(
                controller: _morePhonesCtrl,
                keyboardType: TextInputType.phone,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  labelText: 'Other phone numbers',
                  helperText: 'Separate them with commas',
                ),
              ),
              gap,
              TextFormField(
                controller: _emailCtrl,
                keyboardType: TextInputType.emailAddress,
                decoration: const InputDecoration(labelText: 'Email'),
              ),
              gap,
              TextFormField(
                controller: _notesCtrl,
                maxLines: 2,
                decoration: const InputDecoration(labelText: 'Notes'),
              ),
              CustomFieldInputs(record: RecordKind.party, draft: _own),
            ],
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: _saving ? null : _save,
              child: Text(widget.existing == null ? 'Add party' : 'Save changes'),
            ),
          ),
        ],
      ),
    ),
    );
  }
}
