import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:uuid/uuid.dart';

import '../../core/constants/accounting_constants.dart';
import '../../core/device/bill_reader.dart';
import '../../core/models/ledger_entry.dart';
import '../../core/models/money.dart';
import '../../core/models/party.dart';
import '../../core/models/payment_account.dart';
import '../../core/models/vault_entities.dart';
import '../../core/services/bill_text.dart';
import '../../core/state/ledger_controller.dart';
import '../../core/utils/date_helpers.dart';
import '../theme/app_theme.dart';
import '../widgets/attachments.dart';
import '../widgets/common_widgets.dart';
import '../widgets/form_fields.dart';
import '../widgets/party_picker.dart';
import '../widgets/keys.dart';
import '../widgets/sheet_parts.dart';
import 'marks_sheet.dart';

/// Adds or edits one entry: You Gave, You Got, cash in and out, transfers and notes.
class QuickEntrySheet extends StatefulWidget {
  final VoucherType initialType;
  final String? preselectedPartyId;
  final Money? prefillAmount;
  final String? prefillNarration;
  final bool lockParty;
  final LedgerEntry? existing;

  /// Photos and documents that the entry starts with.
  final List<NewAttachment> files;

  const QuickEntrySheet({
    super.key,
    this.initialType = VoucherType.youGave,
    this.preselectedPartyId,
    this.prefillAmount,
    this.prefillNarration,
    this.lockParty = false,
    this.existing,
    this.files = const [],
  });

  @override
  State<QuickEntrySheet> createState() => _QuickEntrySheetState();
}

class _Part {
  PaymentMode mode;
  String? accountId;
  final TextEditingController amount;
  _Part(this.mode, this.accountId, String amount) : amount = TextEditingController(text: amount);
}

class _QuickEntrySheetState extends State<QuickEntrySheet> {
  final _formKey = GlobalKey<FormState>();

  // The same key for every tap on Save, so that a double tap cannot add the entry twice.
  final String _idempotencyKey = const Uuid().v4();
  final _amount = TextEditingController();
  final _qty = TextEditingController();
  final _unit = TextEditingController();
  final _rate = TextEditingController();
  final _ref = TextEditingController();
  final _note = TextEditingController();
  final _editReason = TextEditingController();
  final _tags = TextEditingController();

  late VoucherType _type;
  String? _partyId;
  String? _accountId;
  String? _toAccountId;
  String? _branchId;
  String? _centreId;
  PaymentMode _mode = PaymentMode.cash;

  /// Null until the user chooses; then the usual meaning for this kind of party is used.
  bool? _goodsChosen;
  bool _byQuantity = false;
  List<_Part> _parts = [];
  String _category = 'General';
  late DateTime _date;
  DateTime? _due;
  bool _gst = false;
  int _gstRateBps = 1800;
  bool _taxInclusive = false;
  late final List<NewAttachment> _files = [...widget.files];
  BillText? _found;
  bool _started = false;
  bool _saving = false;

  LedgerEntry? get _old => widget.existing;
  bool get _isEdit => _old != null;
  bool get _isKhata => _type == VoucherType.youGave || _type == VoucherType.youGot;
  bool get _isCash => _type == VoucherType.cashIn || _type == VoucherType.cashOut;
  bool get _isTransfer => _type == VoucherType.contra;
  bool get _isSplit => _parts.isNotEmpty;

  bool get _needsParty => !_isCash && !_isTransfer && !(_isEdit && _old!.partyId == null);

  bool get _isDebitTone => const [
        VoucherType.youGave,
        VoucherType.cashOut,
        VoucherType.debitNote,
        VoucherType.interest,
      ].contains(_type);

  @override
  void initState() {
    super.initState();
    final e = _old;
    _type = e?.voucherType ?? widget.initialType;
    _partyId = e?.partyId ?? widget.preselectedPartyId;
    _date = e?.entryDate ?? DateTime.now();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final photo = _files.where((f) => f.type == 'photo').firstOrNull;
      if (photo != null && mounted) unawaited(_readBill(LedgerScope.of(context), photo));
    });
    final amount = e?.amount ?? widget.prefillAmount;
    if (amount != null && amount.isPositive) _amount.text = amount.toInputString();
    _note.text = e?.narration ?? widget.prefillNarration ?? '';
    if (widget.prefillAmount != null) _goodsChosen = false;
    if (e != null) {
      _accountId = e.accountId;
      _toAccountId = e.toAccountId;
      _goodsChosen = e.paymentMode == PaymentMode.credit;
      if (e.paymentMode != PaymentMode.credit) _mode = e.paymentMode;
      _category = e.category;
      _centreId = e.costCentreId;
      _tags.text = e.tags;
      _due = e.dueDate;
      _ref.text = e.referenceNo;
      final (qty, rate) = (e.quantity, e.unitRate);
      if (qty != null && rate != null) {
        _byQuantity = true;
        _qty.text = qty.format();
        _rate.text = rate.toInputString();
        _unit.text = e.unit;
      }
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    final ctrl = LedgerScope.of(context);
    final accounts = ctrl.accounts;
    _accountId ??= accounts.firstOrNull?.id;
    _toAccountId ??= accounts.where((a) => a.id != _accountId).firstOrNull?.id;
    _branchId = ctrl.activeBranchId;
    if (_isEdit) {
      _parts = [
        for (final p in ctrl.getSplitPaymentParts(_old!.id))
          _Part(p.mode, p.accountId, p.amount.toInputString()),
      ];
    }
  }

  @override
  void dispose() {
    for (final t in [_amount, _qty, _unit, _rate, _ref, _note, _editReason, _tags]) {
      t.dispose();
    }
    for (final p in _parts) {
      p.amount.dispose();
    }
    super.dispose();
  }

  Party? _party(LedgerController ctrl) =>
      _partyId == null ? null : ctrl.getPartySummary(_partyId!)?.party;

  /// Goods change hands on credit; money moves through an account. Customers usually take goods and
  /// give money, suppliers the other way round.
  bool _isGoods(LedgerController ctrl) {
    if (!_isKhata) return false;
    final supplier = _party(ctrl)?.partyType == PartyType.supplier;
    return _goodsChosen ?? (supplier == (_type == VoucherType.youGot));
  }

  Money? get _total {
    if (!_byQuantity) return Money.tryParse(_amount.text.trim());
    final qty = QtyMilli.tryParse(_qty.text);
    final rate = Money.tryParse(_rate.text.trim());
    return qty == null || rate == null ? null : rate.multiplyMilliUnits(qty.milli);
  }

  Money get _partsTotal => _parts.fold(
        Money.zero,
        (t, p) => t + (Money.tryParse(p.amount.text.trim()) ?? Money.zero),
      );

  static PaymentAccount? _accountFor(LedgerController ctrl, PaymentMode mode) {
    bool fits(PaymentAccount a) =>
        (a.accountType == AccountType.cash) == (mode == PaymentMode.cash);
    return ctrl.accounts.where(fits).firstOrNull ?? ctrl.accounts.firstOrNull;
  }

  void _startSplit(LedgerController ctrl) => setState(() {
        final other = _mode == PaymentMode.cash ? PaymentMode.upi : PaymentMode.cash;
        _parts = [
          _Part(_mode, _accountId, ''),
          _Part(other, _accountFor(ctrl, other)?.id, ''),
        ];
      });

  void _endSplit() => setState(() {
        for (final p in _parts) {
          p.amount.dispose();
        }
        _parts = [];
      });

  void _useTemplate(EntryTemplate t) => setState(() {
        _type = t.voucherType;
        _goodsChosen = t.paymentMode == PaymentMode.credit;
        if (t.paymentMode != PaymentMode.credit) {
          _mode = t.paymentMode;
          _accountId = _accountFor(LedgerScope.of(context), _mode)?.id;
        }
        _category = t.category;
        _note.text = t.narration;
        _byQuantity = t.quantity != null && t.unitRate != null;
        _amount.text = t.amount.isPositive ? t.amount.toInputString() : '';
        _qty.text = t.quantity?.format() ?? '';
        _rate.text = t.unitRate?.toInputString() ?? '';
        _unit.text = _byQuantity ? t.unit : '';
      });

  Future<void> _saveTemplate(LedgerController ctrl) async {
    final name = TextEditingController(text: _note.text.trim());
    final ok = await showDialog<bool>(
      context: context,
      builder: (dCtx) => AlertDialog(
        title: const Text('Save as template'),
        content: TextField(
          controller: name,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Name', hintText: 'For example: Tea'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dCtx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dCtx, true),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    final title = name.text;
    // The dialog still shows the field while it closes.
    Future<void>.delayed(const Duration(seconds: 1), name.dispose);
    if (ok != true || !mounted) return;
    await runWithFeedback(
      context,
      () => ctrl.saveEntryTemplate(
        name: title,
        voucherType: _type,
        amount: _total ?? Money.zero,
        paymentMode: _isGoods(ctrl) ? PaymentMode.credit : _mode,
        category: _category,
        narration: _note.text.trim(),
        quantity: _byQuantity ? QtyMilli.tryParse(_qty.text) : null,
        unitRate: _byQuantity ? Money.tryParse(_rate.text.trim()) : null,
        unit: _unit.text.trim(),
      ),
      success: 'Template saved. It appears at the top of this screen.',
    );
  }

  String? _problem(LedgerController ctrl, Money? total) {
    if (_needsParty && _party(ctrl) == null) return 'Choose a party first.';
    if (total == null || !total.isPositive) return 'Enter an amount greater than zero.';
    if (_isTransfer && _accountId == _toAccountId) return 'Choose two different accounts.';
    if (_isSplit && _partsTotal != total) {
      final left = total - _partsTotal;
      return left.isNegative
          ? 'The parts are ${ctrl.formatMoney(left.abs())} more than the total.'
          : 'The parts are ${ctrl.formatMoney(left)} less than the total.';
    }
    return null;
  }

  Future<void> _submit(LedgerController ctrl) async {
    if (_saving) return;
    final total = _total;
    final problem = _problem(ctrl, total);
    if (problem != null) {
      showSmrtSnack(context, problem, isError: true);
      return;
    }
    setState(() => _saving = true);

    final goods = _isGoods(ctrl);
    final split = _isSplit && !goods && _isKhata;
    final parts = [
      for (final p in split ? _parts : const <_Part>[])
        if (Money.tryParse(p.amount.text.trim())?.isPositive ?? false)
          SplitPaymentPart(
            mode: p.mode,
            accountId: p.accountId!,
            amount: Money.parse(p.amount.text.trim()),
          ),
    ];
    final mode = goods ? PaymentMode.credit : _mode;
    final account = _isKhata && goods || !(_isKhata || _isCash || _isTransfer) ? null : _accountId;
    final quantity = _byQuantity ? QtyMilli.tryParse(_qty.text) : null;
    final unitRate = _byQuantity ? Money.tryParse(_rate.text.trim()) : null;

    final saved = await runWithFeedback(context, () async {
      if (_isEdit) {
        await ctrl.updateLedgerEntry(
          id: _old!.id,
          amount: total!,
          entryDate: _date,
          dueDate: _due,
          accountId: account,
          toAccountId: _isTransfer ? _toAccountId : null,
          paymentMode: mode,
          referenceNo: _ref.text.trim(),
          category: _category,
          narration: _note.text.trim(),
          quantity: quantity,
          unit: _byQuantity ? _unit.text.trim() : null,
          unitRate: unitRate,
          // Empty, not null: null would keep the old parts of an entry that is no longer split.
          splitParts: _isKhata ? parts : null,
          reason: _editReason.text.trim().isEmpty ? 'Edited entry' : _editReason.text.trim(),
          marks: (costCentreId: _centreId, tags: _tags.text),
        );
        return 'Changes saved. The old version is kept in the history.';
      }
      if (ctrl.mustAsk(_type, total!)) {
        await ctrl.askForExpense(
          amount: total,
          day: _date,
          category: _category,
          narration: _note.text.trim(),
          mode: mode,
          accountId: account,
          referenceNo: _ref.text.trim(),
          attachments: _files,
        );
        return 'Asked. It is booked once somebody says yes.';
      }
      final String id;
      if (split) {
        id = await ctrl.addSplitPaymentEntry(
          voucherType: _type,
          partyId: _partyId!,
          parts: parts,
          entryDate: _date,
          dueDate: _due,
          branchId: _branchId,
          category: _category,
          narration: _note.text.trim(),
          idempotencyKey: _idempotencyKey,
          marks: (costCentreId: _centreId, tags: _tags.text),
        );
      } else {
        final state = _party(ctrl)?.stateCode ?? '';
        id = await ctrl.addLedgerEntry(
          voucherType: _type,
          amount: total,
          entryDate: _date,
          dueDate: _due,
          partyId: _needsParty ? _partyId : null,
          accountId: account,
          toAccountId: _isTransfer ? _toAccountId : null,
          branchId: _branchId,
          quantity: quantity,
          unit: _byQuantity ? _unit.text.trim() : '',
          unitRate: unitRate,
          gstApplied: _hasGst(ctrl),
          gstRate: RateBps(_gstRateBps),
          isInterstate: state.isNotEmpty &&
              ctrl.profile.stateCode.isNotEmpty &&
              state != ctrl.profile.stateCode,
          isTaxInclusive: _taxInclusive,
          paymentMode: mode,
          referenceNo: _ref.text.trim(),
          category: _category,
          narration: _note.text.trim(),
          idempotencyKey: _idempotencyKey,
          marks: (costCentreId: _centreId, tags: _tags.text),
        );
      }
      if (_files.isNotEmpty) await ctrl.addEntryAttachments(id, _files);
      return '${_label(_type)}: ${ctrl.formatMoney(total)} saved.';
    });
    if (!mounted) return;
    setState(() => _saving = false);
    if (saved) Navigator.of(context).pop(true);
  }

  bool _canHaveGst(LedgerController ctrl) =>
      ctrl.gstEnabled && !_isEdit && (_isCash || (_isKhata && _isGoods(ctrl)));

  bool _hasGst(LedgerController ctrl) => _gst && _canHaveGst(ctrl);

  static String _label(VoucherType t) => switch (t) {
        VoucherType.youGave => 'You gave',
        VoucherType.youGot => 'You got',
        VoucherType.cashIn => 'Cash in',
        VoucherType.cashOut => 'Cash out',
        VoucherType.contra => 'Transfer',
        _ => t.label,
      };

  static const _gap = SizedBox(height: 12);
  static const _number = TextInputType.numberWithOptions(decimal: true);

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final c = context.colors;
    final accent = _isTransfer ? c.brand : (_isDebitTone ? c.debit : c.credit);
    final soft = _isTransfer ? c.brandSoft : (_isDebitTone ? c.debitSoft : c.creditSoft);
    final goods = _isGoods(ctrl);
    final total = _total ?? Money.zero;
    final usesAccount = _isTransfer || _isCash || (_isKhata && !goods);

    return SaveKeys(
      onSave: _saving ? null : () => _submit(ctrl),
      child: Form(
      key: _formKey,
      child: SheetBody(
        title: _isEdit ? 'Edit ${_old!.voucherNo}' : _label(_type),
        children: [
          if (!_isEdit) ..._typeAndTemplates(ctrl, c),
          _amountBox(ctrl, accent, soft),
          _gap,
          if (_needsParty) ...[
            PartyPickerField(
              partyId: _partyId,
              onChanged: widget.lockParty || _isEdit
                  ? null
                  : (v) => setState(() {
                        _partyId = v;
                        _goodsChosen = null;
                      }),
            ),
            _gap,
          ],
          if (_isKhata) ...[
            SizedBox(
              width: double.infinity,
              child: SegmentedButton<bool>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: true, label: Text('Goods or service')),
                  ButtonSegment(value: false, label: Text('Money')),
                ],
                selected: {goods},
                onSelectionChanged: (s) => setState(() => _goodsChosen = s.first),
              ),
            ),
            _gap,
          ],
          ..._limitWarning(ctrl, total, goods),
          if (_isTransfer)
            _transferAccounts(ctrl)
          else if (usesAccount)
            _isSplit ? _splitRows(ctrl, total) : _payment(ctrl),
          if (usesAccount) _gap,
          if (_isCash) ...[_categoryField(), _gap],
          Row(
            children: [
              Expanded(
                child: DateButton(
                  label: 'Date',
                  date: _date,
                  onPicked: (d) => setState(() => _date = d),
                ),
              ),
              if (_isKhata && goods) ...[
                const SizedBox(width: 10),
                Expanded(
                  child: DateButton(
                    label: 'Due date',
                    date: _due,
                    onPicked: (d) => setState(() => _due = d),
                    onCleared: () => setState(() => _due = null),
                  ),
                ),
              ],
            ],
          ),
          _gap,
          TextFormField(
            controller: _note,
            maxLines: 2,
            minLines: 1,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(labelText: 'Note'),
          ),
          if (_canHaveGst(ctrl)) ...[_gap, _gstBox(c, total)],
          _gap,
          if (!_isEdit) ...[
            if (_found case final b?) _foundBox(ctrl, b),
            for (final f in _files)
              AttachmentTile(
                key: ObjectKey(f),
                fileName: f.fileName,
                type: f.type,
                bytes: f.bytes,
                onRemove: () => setState(() => _files.remove(f)),
              ),
            AddAttachmentButtons(
              onAdded: (f) async {
                if (!mounted) return;
                setState(() => _files.add(f));
                if (f.type == 'photo') await _readBill(ctrl, f);
              },
            ),
          ],
          MoreOptions(
            children: [
              if (!_isEdit && ctrl.branches.isNotEmpty) ...[
                DropdownButtonFormField<String?>(
                  initialValue: _branchId,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Branch'),
                  items: [
                    const DropdownMenuItem(value: null, child: Text('Whole business')),
                    for (final b in ctrl.branches)
                      DropdownMenuItem(
                        value: b.id,
                        child: Text(b.name, overflow: TextOverflow.ellipsis),
                      ),
                  ],
                  onChanged: (v) => setState(() => _branchId = v),
                ),
                _gap,
              ],
              TextFormField(
                controller: _ref,
                decoration: const InputDecoration(labelText: 'Bill, UTR or cheque number'),
              ),
              if (!_isCash) ...[_gap, _categoryField()],
              if (ctrl.costCentres.isNotEmpty) ...[
                _gap,
                CostCentreField(value: _centreId, onChanged: (v) => setState(() => _centreId = v)),
              ],
              _gap,
              TagsField(_tags, onChanged: () => setState(() {})),
              if (_isEdit) ...[
                _gap,
                TextFormField(
                  controller: _editReason,
                  decoration: const InputDecoration(
                    labelText: 'Why it is changed',
                    helperText: 'Kept in the history of this entry',
                  ),
                ),
              ] else ...[
                const SizedBox(height: 6),
                TextButton.icon(
                  onPressed: () => _saveTemplate(ctrl),
                  icon: const Icon(LucideIcons.bookmarkPlus, size: 15),
                  label: const Text('Save as template'),
                ),
              ],
            ],
          ),
          const SizedBox(height: 6),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              style: FilledButton.styleFrom(backgroundColor: accent),
              onPressed: _saving ? null : () => _submit(ctrl),
              child: Text(_saving ? 'Saving…' : (!_isEdit && ctrl.mustAsk(_type, total) ? 'Ask for a yes' : 'Save')),
            ),
          ),
        ],
      ),
    ),
    );
  }

  List<Widget> _typeAndTemplates(LedgerController ctrl, SmrtColors c) {
    final types = [
      VoucherType.youGave,
      VoucherType.youGot,
      VoucherType.cashIn,
      VoucherType.cashOut,
      VoucherType.contra,
    ];
    return [
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (final t in types)
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: ChoiceChip(
                  label: Text(_label(t)),
                  selected: t == _type,
                  onSelected: (_) => setState(() {
                    _type = t;
                    _goodsChosen = null;
                  }),
                ),
              ),
          ],
        ),
      ),
      if (ctrl.entryTemplates.isNotEmpty) ...[
        const SizedBox(height: 8),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              Icon(LucideIcons.bookmark, size: 14, color: c.inkMuted),
              const SizedBox(width: 6),
              for (final t in ctrl.entryTemplates)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ActionChip(
                    label: Text(
                      t.amount.isPositive ? '${t.name} · ${ctrl.formatMoney(t.amount)}' : t.name,
                    ),
                    onPressed: () => _useTemplate(t),
                  ),
                ),
            ],
          ),
        ),
      ],
      _gap,
    ];
  }

  Widget _amountBox(LedgerController ctrl, Color accent, Color soft) {
    final symbol = ctrl.profile.currencySymbol;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
      decoration: BoxDecoration(
        color: soft,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: accent.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_byQuantity) ...[
            Row(
              children: [
                Expanded(child: _small(_qty, 'Quantity')),
                const SizedBox(width: 8),
                Expanded(child: _small(_unit, 'Unit', number: false)),
                const SizedBox(width: 8),
                Expanded(child: _small(_rate, 'Rate')),
              ],
            ),
            const SizedBox(height: 8),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                '= ${ctrl.formatMoney(_total ?? Money.zero)}',
                style: SmrtTheme.numeric(size: 26, color: accent),
              ),
            ),
          ] else
            TextFormField(
              controller: _amount,
              autofocus: !_isEdit && widget.prefillAmount == null,
              keyboardType: _number,
              onChanged: (_) => setState(() {}),
              style: SmrtTheme.numeric(size: 30, color: accent),
              decoration: InputDecoration(
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                filled: false,
                contentPadding: EdgeInsets.zero,
                prefixText: '$symbol ',
                prefixStyle: SmrtTheme.numeric(size: 28, color: accent),
                hintText: '0.00',
                hintStyle: SmrtTheme.numeric(size: 30, color: accent.withValues(alpha: 0.35)),
              ),
            ),
          if (!_isTransfer)
            InkWell(
              onTap: () => setState(() => _byQuantity = !_byQuantity),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Text(
                  _byQuantity ? 'Enter the amount instead' : 'Use quantity × rate',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: accent),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _small(TextEditingController t, String label, {bool number = true}) => TextFormField(
        controller: t,
        keyboardType: number ? _number : TextInputType.text,
        onChanged: (_) => setState(() {}),
        decoration: InputDecoration(labelText: label, isDense: true),
      );

  List<Widget> _limitWarning(LedgerController ctrl, Money total, bool goods) {
    final id = _partyId;
    if (_type != VoucherType.youGave || id == null || !ctrl.canViewBalances) return const [];
    final s = ctrl.getPartySummary(id);
    if (s == null || !s.party.creditLimit.isPositive) return const [];
    final before = _isEdit ? s.netBalance - _old!.amount : s.netBalance;
    if (before + total <= s.party.creditLimit) return const [];
    return [
      SheetNote(
        s.party.creditLimitAction == 'block'
            ? 'This goes above the credit limit of ${ctrl.formatMoney(s.party.creditLimit)}, so it '
                'will not be saved.'
            : 'This goes above the credit limit of ${ctrl.formatMoney(s.party.creditLimit)}.',
        icon: LucideIcons.triangleAlert,
        warning: true,
      ),
      _gap,
    ];
  }

  Widget _accountField(
    LedgerController ctrl,
    String label,
    String? value,
    ValueChanged<String?> onChanged,
  ) =>
      DropdownButtonFormField<String>(
        key: ValueKey('$label $value'),
        initialValue: ctrl.accounts.any((a) => a.id == value) ? value : null,
        isExpanded: true,
        decoration: InputDecoration(labelText: label),
        items: [
          for (final a in ctrl.accounts)
            DropdownMenuItem(value: a.id, child: Text(a.name, overflow: TextOverflow.ellipsis)),
        ],
        onChanged: onChanged,
      );

  Widget _modeField(PaymentMode value, ValueChanged<PaymentMode> onChanged) =>
      DropdownButtonFormField<PaymentMode>(
        key: ValueKey(value),
        initialValue: value,
        isExpanded: true,
        decoration: InputDecoration(labelText: _isDebitTone ? 'Paid by' : 'Received by'),
        items: [
          for (final m in PaymentMode.values)
            if (m != PaymentMode.credit)
              DropdownMenuItem(value: m, child: Text(m.label, overflow: TextOverflow.ellipsis)),
        ],
        onChanged: (m) {
          if (m != null) onChanged(m);
        },
      );

  Widget _transferAccounts(LedgerController ctrl) => Row(
        children: [
          Expanded(
            child: _accountField(ctrl, 'From', _accountId, (v) => setState(() => _accountId = v)),
          ),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 8),
            child: Icon(LucideIcons.arrowRight, size: 18),
          ),
          Expanded(
            child: _accountField(ctrl, 'To', _toAccountId, (v) => setState(() => _toAccountId = v)),
          ),
        ],
      );

  Widget _payment(LedgerController ctrl) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: _modeField(
                  _mode,
                  (m) => setState(() {
                    // Cash goes to the cash account and the rest to a bank; the user can change it.
                    if ((m == PaymentMode.cash) != (_mode == PaymentMode.cash)) {
                      _accountId = _accountFor(ctrl, m)?.id;
                    }
                    _mode = m;
                  }),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _accountField(
                  ctrl,
                  'Account',
                  _accountId,
                  (v) => setState(() => _accountId = v),
                ),
              ),
            ],
          ),
          if (_isKhata && ctrl.accounts.length > 1)
            TextButton.icon(
              onPressed: () => _startSplit(ctrl),
              icon: const Icon(LucideIcons.split, size: 14),
              label: const Text('Split, for example part cash, part UPI'),
            ),
        ],
      );

  Widget _splitRows(LedgerController ctrl, Money total) {
    final left = total - _partsTotal;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final p in _parts) ...[
          Row(
            children: [
              Expanded(
                flex: 5,
                child: _modeField(
                  p.mode,
                  (m) => setState(() {
                    p.mode = m;
                    p.accountId = _accountFor(ctrl, m)?.id;
                  }),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 5,
                child: _accountField(
                  ctrl,
                  'Account',
                  p.accountId,
                  (v) => setState(() => p.accountId = v),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(flex: 5, child: _small(p.amount, 'Amount')),
            ],
          ),
          const SizedBox(height: 8),
        ],
        Row(
          children: [
            Expanded(
              child: left.isZero
                  ? Text(
                      'Adds up',
                      style: TextStyle(fontSize: 12.5, color: context.colors.credit),
                    )
                  : TextButton(
                      // Fills the first empty part with what is missing.
                      onPressed: left.isNegative
                          ? null
                          : () {
                              final empty =
                                  _parts.where((p) => p.amount.text.trim().isEmpty).firstOrNull;
                              if (empty == null) return;
                              setState(() => empty.amount.text = left.toInputString());
                            },
                      child: Text(
                        left.isNegative
                            ? '${ctrl.formatMoney(left.abs())} too much'
                            : '${ctrl.formatMoney(left)} left',
                      ),
                    ),
            ),
            if (_parts.length < 4)
              TextButton(
                onPressed: () => setState(
                  () => _parts.add(
                    _Part(PaymentMode.upi, _accountFor(ctrl, PaymentMode.upi)?.id, ''),
                  ),
                ),
                child: const Text('Add part'),
              ),
            TextButton(onPressed: _endSplit, child: const Text('No split')),
          ],
        ),
      ],
    );
  }

  Future<void> _readBill(LedgerController ctrl, NewAttachment photo) async {
    final b = await BillReader.read(photo.bytes, ownGstin: ctrl.profile.gstin);
    if (b != null && !b.isEmpty && mounted) setState(() => _found = b);
  }

  /// What was read from the photo. It is only filled in with a tap, because a camera can misread.
  Widget _foundBox(LedgerController ctrl, BillText b) {
    final party = b.gstin.isEmpty ? null : ctrl.parties.where((p) => p.party.gstin == b.gstin).firstOrNull?.party;
    final facts = [
      if (b.total case final t?) ctrl.formatMoney(t),
      if (b.date case final d?) DateHelpers.shortDate.format(d),
      if (b.billNo.isNotEmpty) 'No. ${b.billNo}',
      if (party != null) party.name else if (b.seller.isNotEmpty) b.seller,
      if (b.gstin.isNotEmpty && party == null && ctrl.gstEnabled) b.gstin,
    ];
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: SmrtSurface(
        color: context.colors.brassSoft,
        padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('On the photo', style: Theme.of(context).textTheme.bodySmall),
                  const SizedBox(height: 2),
                  Text(facts.join(' · '), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                ],
              ),
            ),
            const SizedBox(width: 10),
            FilledButton(
              onPressed: () => setState(() {
                if (b.total case final t?) _amount.text = t.toInputString();
                if (b.date case final d?) _date = d;
                if (b.billNo.isNotEmpty) _ref.text = b.billNo;
                if (_needsParty) {
                  _partyId ??= party?.id;
                } else if (_note.text.trim().isEmpty) {
                  _note.text = party?.name ?? b.seller;
                }
                _found = null;
              }),
              child: const Text('Use'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _categoryField() => CategoryField(
        value: _category,
        isIncome: _type == VoucherType.cashIn,
        onChanged: (v) => setState(() => _category = v),
      );

  Widget _gstBox(SmrtColors c, Money total) {
    final (Money tax, Money gross) = _taxInclusive
        ? (total - total.extractTaxableFromInclusive(_gstRateBps), total)
        : (total.multiplyBps(_gstRateBps), total + total.multiplyBps(_gstRateBps));
    return SmrtSurface(
      color: c.surfaceElevated,
      padding: const EdgeInsets.fromLTRB(12, 2, 12, 6),
      child: Column(
        children: [
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            value: _gst,
            activeTrackColor: c.brand,
            onChanged: (v) => setState(() => _gst = v),
            title: const Text('With GST', style: TextStyle(fontSize: 13)),
          ),
          if (_gst) ...[
            Align(
              alignment: Alignment.centerLeft,
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final bps in LedgerScope.of(context).gstRatesFor(_date).map((r) => r.bps))
                    ChoiceChip(
                      label: Text(RateBps(bps).format()),
                      selected: _gstRateBps == bps,
                      onSelected: (_) => setState(() => _gstRateBps = bps),
                    ),
                ],
              ),
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              controlAffinity: ListTileControlAffinity.leading,
              value: _taxInclusive,
              onChanged: (v) => setState(() => _taxInclusive = v ?? false),
              title: const Text('The amount already includes GST'),
              subtitle: Text('GST ${tax.format()} · total ${gross.format()}'),
            ),
          ],
        ],
      ),
    );
  }
}
