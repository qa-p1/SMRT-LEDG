import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:uuid/uuid.dart';

import '../../core/constants/accounting_constants.dart';
import '../../core/database/ledger_database.dart';
import '../../core/models/ledger_entry.dart';
import '../../core/models/money.dart';
import '../../core/state/ledger_controller.dart';
import '../../core/utils/date_helpers.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';

/// Fast Khatabook ("You Gave" / "You Got") & General Accounting Voucher Entry Sheet.
/// Supports create AND versioned edit (`existing`), exact integer `Money`, idempotency key
/// (preventing duplicate double-tap saves), and locked-period Credit/Debit Note guidance.
class QuickEntrySheet extends StatefulWidget {
  final VoucherType initialType;
  final String? preselectedPartyId;
  final Money? prefillAmount;
  final String? prefillNarration;
  final bool lockParty;
  final LedgerEntry? existing;

  const QuickEntrySheet({
    super.key,
    this.initialType = VoucherType.youGave,
    this.preselectedPartyId,
    this.prefillAmount,
    this.prefillNarration,
    this.lockParty = false,
    this.existing,
  });

  @override
  State<QuickEntrySheet> createState() => _QuickEntrySheetState();
}

class _QuickEntrySheetState extends State<QuickEntrySheet> {
  final _formKey = GlobalKey<FormState>();
  final String _idempotencyKey = const Uuid().v4();
  late final TextEditingController _amountCtrl;
  late final TextEditingController _refCtrl;
  late final TextEditingController _narrationCtrl;
  final _editReasonCtrl = TextEditingController();

  late VoucherType _voucherType;
  String? _partyId;
  String? _accountId;
  String? _toAccountId;
  late PaymentMode _paymentMode;
  late String _category;
  late DateTime _entryDate;
  DateTime? _dueDate;
  bool _applyQuickGst = false;
  int _gstRateBps = 1800;
  bool _taxInclusive = false;
  bool _saving = false;

  static const _selectableTypes = [
    VoucherType.youGave,
    VoucherType.youGot,
    VoucherType.cashIn,
    VoucherType.cashOut,
    VoucherType.contra,
    VoucherType.debitNote,
    VoucherType.creditNote,
    VoucherType.journal,
    VoucherType.interest,
    VoucherType.badDebt,
  ];

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _voucherType = e?.voucherType ?? widget.initialType;
    _partyId = e?.partyId ?? widget.preselectedPartyId;
    _accountId = e?.accountId;
    _toAccountId = e?.toAccountId;
    _paymentMode = e?.paymentMode ?? PaymentMode.cash;
    _category = e?.category ?? 'General';
    _entryDate = e?.entryDate ?? DateTime.now();
    _dueDate = e?.dueDate;
    final initialMoney = e?.amount ?? widget.prefillAmount;
    _amountCtrl = TextEditingController(
      text: initialMoney != null && initialMoney.isPositive
          ? initialMoney.toInputString()
          : '',
    );
    _refCtrl = TextEditingController(text: e?.referenceNo ?? '');
    _narrationCtrl =
        TextEditingController(text: e?.narration ?? widget.prefillNarration ?? '');
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final ctrl = LedgerScope.of(context);
    if (_accountId == null && ctrl.accounts.isNotEmpty) {
      _accountId = ctrl.accounts.first.id;
      if (ctrl.accounts.length > 1) {
        _toAccountId = ctrl.accounts[1].id;
      }
    }
    if (_partyId == null && _needsParty && ctrl.parties.isNotEmpty) {
      _partyId = ctrl.parties.first.party.id;
    }
  }

  @override
  void dispose() {
    _amountCtrl.dispose();
    _refCtrl.dispose();
    _narrationCtrl.dispose();
    _editReasonCtrl.dispose();
    super.dispose();
  }

  bool get _isEdit => widget.existing != null;

  bool get _needsParty =>
      _voucherType == VoucherType.youGave ||
      _voucherType == VoucherType.youGot ||
      _voucherType == VoucherType.debitNote ||
      _voucherType == VoucherType.creditNote ||
      _voucherType == VoucherType.interest ||
      _voucherType == VoucherType.badDebt;

  bool get _isContra => _voucherType == VoucherType.contra;

  bool get _isDebitTone =>
      _voucherType == VoucherType.youGave ||
      _voucherType == VoucherType.cashOut ||
      _voucherType == VoucherType.debitNote ||
      _voucherType == VoucherType.interest;

  Future<void> _pickDate({required bool isDue}) async {
    final initial = isDue
        ? (_dueDate ?? DateTime.now().add(const Duration(days: 15)))
        : _entryDate;
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2015),
      lastDate: DateTime(2035),
    );
    if (picked != null) {
      setState(() {
        if (isDue) {
          _dueDate = picked;
        } else {
          _entryDate = picked;
        }
      });
    }
  }

  Future<void> _submit() async {
    if (_saving) return;
    if (!_formKey.currentState!.validate()) return;
    final ctrl = LedgerScope.of(context);

    if (_needsParty && (_partyId == null || _partyId!.isEmpty)) {
      showSmrtSnack(context, 'Please add or select a party first.', isError: true);
      return;
    }
    if (_isContra &&
        (_accountId == null || _toAccountId == null || _accountId == _toAccountId)) {
      showSmrtSnack(
        context,
        'Choose two different accounts for Contra transfer.',
        isError: true,
      );
      return;
    }

    final parsedAmt = Money.tryParse(_amountCtrl.text.trim());
    if (parsedAmt == null || !parsedAmt.isPositive) {
      showSmrtSnack(context, 'Enter a valid amount greater than zero.',
          isError: true);
      return;
    }

    setState(() => _saving = true);
    try {
      if (_isEdit) {
        await ctrl.updateLedgerEntry(
          id: widget.existing!.id,
          amount: parsedAmt,
          entryDate: _entryDate,
          dueDate: _dueDate,
          accountId: _paymentMode == PaymentMode.credit ? null : _accountId,
          toAccountId: _isContra ? _toAccountId : null,
          paymentMode: _paymentMode,
          referenceNo: _refCtrl.text.trim(),
          category: _category,
          narration: _narrationCtrl.text.trim(),
          reason: _editReasonCtrl.text.trim().isEmpty
              ? 'Edited voucher'
              : _editReasonCtrl.text.trim(),
        );
        if (mounted) {
          Navigator.of(context).pop(true);
          showSmrtSnack(context, 'Entry updated (new version saved to history).');
        }
      } else {
        final partySummary =
            _partyId != null ? ctrl.getPartySummary(_partyId!) : null;
        final isInterstate = partySummary != null &&
            partySummary.party.stateCode.isNotEmpty &&
            ctrl.profile.stateCode.isNotEmpty &&
            partySummary.party.stateCode != ctrl.profile.stateCode;

        await ctrl.addLedgerEntry(
          voucherType: _voucherType,
          amount: parsedAmt,
          entryDate: _entryDate,
          dueDate: _dueDate,
          partyId: _needsParty ? _partyId : null,
          accountId: _paymentMode == PaymentMode.credit ? null : _accountId,
          toAccountId: _isContra ? _toAccountId : null,
          gstApplied: ctrl.gstEnabled && _applyQuickGst,
          gstRate: RateBps(_gstRateBps),
          isInterstate: isInterstate,
          isTaxInclusive: _taxInclusive,
          paymentMode: _paymentMode,
          referenceNo: _refCtrl.text.trim(),
          category: _category,
          narration: _narrationCtrl.text.trim(),
          idempotencyKey: _idempotencyKey,
        );

        if (mounted) {
          Navigator.of(context).pop(true);
          showSmrtSnack(
            context,
            '${_voucherType.label} of ${parsedAmt.format(symbol: ctrl.profile.currencySymbol)} recorded.',
          );
        }
      }
    } on PeriodLockedException catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        showSmrtSnack(context, e.message, isError: true);
      }
    } catch (e) {
      if (mounted) {
        showSmrtSnack(context, 'Failed to save entry: $e', isError: true);
        setState(() => _saving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final c = context.colors;
    final accent =
        _isContra ? c.brand : (_isDebitTone ? c.debit : c.credit);
    final softBg =
        _isContra ? c.brandSoft : (_isDebitTone ? c.debitSoft : c.creditSoft);

    final parsedAmt = Money.tryParse(_amountCtrl.text.trim()) ?? Money.zero;
    Money previewGst = Money.zero;
    Money previewTotal = parsedAmt;
    if (ctrl.gstEnabled && _applyQuickGst && parsedAmt.isPositive && _gstRateBps > 0) {
      if (_taxInclusive) {
        final taxable = parsedAmt.extractTaxableFromInclusive(_gstRateBps);
        previewGst = parsedAmt - taxable;
        previewTotal = parsedAmt;
      } else {
        previewGst = parsedAmt.multiplyBps(_gstRateBps);
        previewTotal = parsedAmt + previewGst;
      }
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(22, 16, 22, 24),
      child: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    _isEdit
                        ? 'Edit ${widget.existing!.voucherNo}'
                        : 'Record ${_voucherType.label}',
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(LucideIcons.x, size: 18),
                ),
              ],
            ),
            const SizedBox(height: 10),

            if (!_isEdit) ...[
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: _selectableTypes.map((t) {
                    final selected = t == _voucherType;
                    return Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ChoiceChip(
                        label: Text(t.label),
                        selected: selected,
                        selectedColor: c.brandSoft,
                        labelStyle: TextStyle(
                          fontSize: 12.5,
                          fontWeight:
                              selected ? FontWeight.w700 : FontWeight.w500,
                          color: selected ? c.brand : c.inkSecondary,
                        ),
                        onSelected: (_) {
                          setState(() {
                            _voucherType = t;
                            if (t == VoucherType.youGave) {
                              _category = 'Supplier Payment';
                            } else if (t == VoucherType.youGot) {
                              _category = 'Customer Settlement';
                            }
                          });
                        },
                      ),
                    );
                  }).toList(),
                ),
              ),
              const SizedBox(height: 14),
            ],

            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              decoration: BoxDecoration(
                color: softBg,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: accent.withValues(alpha: 0.3)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _voucherType == VoucherType.youGave
                        ? 'AMOUNT YOU GAVE (PARTY DEBIT / DR)'
                        : _voucherType == VoucherType.youGot
                            ? 'AMOUNT YOU GOT (PARTY CREDIT / CR)'
                            : '${_voucherType.label.toUpperCase()} AMOUNT',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: accent,
                      letterSpacing: 0.5,
                    ),
                  ),
                  const SizedBox(height: 4),
                  TextFormField(
                    controller: _amountCtrl,
                    autofocus: !_isEdit && widget.prefillAmount == null,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    onChanged: (_) => setState(() {}),
                    style: SmrtTheme.numeric(size: 30, color: accent),
                    decoration: InputDecoration(
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      filled: false,
                      contentPadding: EdgeInsets.zero,
                      prefixText: '${ctrl.profile.currencySymbol} ',
                      prefixStyle: SmrtTheme.numeric(size: 28, color: accent),
                      hintText: '0.00',
                      hintStyle: SmrtTheme.numeric(
                        size: 30,
                        color: accent.withValues(alpha: 0.35),
                      ),
                    ),
                    validator: (v) {
                      final parsed = Money.tryParse((v ?? '').trim());
                      if (parsed == null || !parsed.isPositive) {
                        return 'Enter a valid amount > 0';
                      }
                      return null;
                    },
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),

            if (_needsParty) ...[
              DropdownButtonFormField<String>(
                initialValue: ctrl.parties.any((p) => p.party.id == _partyId)
                    ? _partyId
                    : null,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Party Account *',
                  prefixIcon: Icon(LucideIcons.users, size: 17),
                ),
                items: ctrl.parties
                    .map(
                      (s) => DropdownMenuItem(
                        value: s.party.id,
                        child: Text(
                          '${s.party.name} (${s.party.partyType.label})',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    )
                    .toList(),
                onChanged: (widget.lockParty || _isEdit)
                    ? null
                    : (v) => setState(() => _partyId = v),
              ),
              const SizedBox(height: 12),
            ],

            if (_isContra) ...[
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      initialValue: _accountId,
                      isExpanded: true,
                      decoration:
                          const InputDecoration(labelText: 'From Account'),
                      items: ctrl.accounts
                          .map((a) => DropdownMenuItem(
                              value: a.id,
                              child: Text(a.name,
                                  overflow: TextOverflow.ellipsis)))
                          .toList(),
                      onChanged: (v) => setState(() => _accountId = v),
                    ),
                  ),
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 8),
                    child: Icon(LucideIcons.arrowRight, size: 18),
                  ),
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      initialValue: _toAccountId,
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: 'To Account'),
                      items: ctrl.accounts
                          .map((a) => DropdownMenuItem(
                              value: a.id,
                              child: Text(a.name,
                                  overflow: TextOverflow.ellipsis)))
                          .toList(),
                      onChanged: (v) => setState(() => _toAccountId = v),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
            ] else ...[
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<PaymentMode>(
                      initialValue: _paymentMode,
                      isExpanded: true,
                      decoration:
                          const InputDecoration(labelText: 'Payment Mode'),
                      items: PaymentMode.values
                          .map((m) => DropdownMenuItem(
                              value: m,
                              child: Text(m.label,
                                  overflow: TextOverflow.ellipsis)))
                          .toList(),
                      onChanged: (v) =>
                          setState(() => _paymentMode = v ?? PaymentMode.cash),
                    ),
                  ),
                  if (_paymentMode != PaymentMode.credit &&
                      ctrl.accounts.isNotEmpty) ...[
                    const SizedBox(width: 10),
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        initialValue:
                            ctrl.accounts.any((a) => a.id == _accountId)
                                ? _accountId
                                : ctrl.accounts.first.id,
                        isExpanded: true,
                        decoration: const InputDecoration(
                            labelText: 'Cash / Bank Account'),
                        items: ctrl.accounts
                            .map((a) => DropdownMenuItem(
                                value: a.id,
                                child: Text(a.name,
                                    overflow: TextOverflow.ellipsis)))
                            .toList(),
                        onChanged: (v) => setState(() => _accountId = v),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 12),
            ],

            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _pickDate(isDue: false),
                    icon: const Icon(LucideIcons.calendar, size: 16),
                    label: Text(DateHelpers.shortDate.format(_entryDate)),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _pickDate(isDue: true),
                    icon: const Icon(LucideIcons.clock, size: 16),
                    label: Text(
                      _dueDate == null
                          ? 'Set Due Date'
                          : 'Due ${DateHelpers.compactDate.format(_dueDate!)}',
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),

            if (ctrl.gstEnabled && !_isContra && !_isEdit) ...[
              SmrtSurface(
                color: c.surfaceElevated,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                child: Column(
                  children: [
                    Row(
                      children: [
                        Icon(LucideIcons.percent, size: 16, color: c.brand),
                        const SizedBox(width: 8),
                        const Expanded(
                          child: Text(
                            'Include GST Tax on this entry',
                            style: TextStyle(
                                fontSize: 13, fontWeight: FontWeight.w600),
                          ),
                        ),
                        Switch.adaptive(
                          value: _applyQuickGst,
                          activeTrackColor: c.brand,
                          onChanged: (v) => setState(() => _applyQuickGst = v),
                        ),
                      ],
                    ),
                    if (_applyQuickGst) ...[
                      const SizedBox(height: 8),
                      Row(
                        children: kStandardGstRatesBps.map((bps) {
                          final sel = _gstRateBps == bps;
                          return Expanded(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 2),
                              child: InkWell(
                                onTap: () => setState(() => _gstRateBps = bps),
                                borderRadius: BorderRadius.circular(8),
                                child: Container(
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 7),
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: sel ? c.brand : c.surface,
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(
                                      color: sel ? c.brand : c.border,
                                    ),
                                  ),
                                  child: Text(
                                    RateBps(bps).format(),
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color: sel ? c.brandOn : c.inkPrimary,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Row(
                            children: [
                              Checkbox(
                                value: _taxInclusive,
                                onChanged: (v) =>
                                    setState(() => _taxInclusive = v ?? false),
                                visualDensity: VisualDensity.compact,
                              ),
                              const Text('Tax Inclusive',
                                  style: TextStyle(fontSize: 12.5)),
                            ],
                          ),
                          Text(
                            'GST: ${previewGst.format()} · Total: ${previewTotal.format()}',
                            style: SmrtTheme.numeric(size: 12, color: c.brand),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 12),
            ],

            Row(
              children: [
                Expanded(
                  child: DropdownButtonFormField<String>(
                    initialValue: kExpenseCategories.contains(_category)
                        ? _category
                        : kExpenseCategories.first,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Category'),
                    items: kExpenseCategories
                        .map((cat) => DropdownMenuItem(
                            value: cat,
                            child: Text(cat, overflow: TextOverflow.ellipsis)))
                        .toList(),
                    onChanged: (v) => setState(() => _category = v ?? 'General'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextFormField(
                    controller: _refCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Bill / UTR / Ref No',
                      hintText: 'Optional',
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _narrationCtrl,
              maxLines: 2,
              decoration: const InputDecoration(
                labelText: 'Notes / Particulars',
                hintText: 'Item details, payment remarks, cheque no...',
              ),
            ),
            if (_isEdit) ...[
              const SizedBox(height: 12),
              TextFormField(
                controller: _editReasonCtrl,
                decoration: const InputDecoration(
                  labelText: 'Reason for Edit (saved in version history)',
                  hintText: 'e.g. Corrected bank UTR amount',
                ),
              ),
            ],
            const SizedBox(height: 18),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                style: FilledButton.styleFrom(backgroundColor: accent),
                onPressed: _saving ? null : _submit,
                child: Text(
                  _saving
                      ? 'Saving & Encrypting...'
                      : (_isEdit
                          ? 'Save New Version'
                          : 'Save ${_voucherType.label}'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
