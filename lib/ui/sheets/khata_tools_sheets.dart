import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/models/money.dart';
import '../../core/models/party.dart';
import '../../core/models/vault_entities.dart';
import '../../core/state/ledger_controller.dart';
import '../../core/utils/date_helpers.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';
import '../widgets/party_picker.dart';
import '../widgets/sheet_parts.dart';

const _logTypes = {
  'call': ('Call', LucideIcons.phone),
  'visit': ('Visit', LucideIcons.footprints),
  'whatsapp': ('Message', LucideIcons.messageCircle),
  'promise': ('Promise', LucideIcons.handshake),
};

/// Notes about collecting from a party: calls, visits and promises to pay.
class PartyFollowupSheet extends StatefulWidget {
  final PartySummary summary;
  final String initialType;
  const PartyFollowupSheet({super.key, required this.summary, this.initialType = 'call'});

  @override
  State<PartyFollowupSheet> createState() => _PartyFollowupSheetState();
}

class _PartyFollowupSheetState extends State<PartyFollowupSheet> {
  final _note = TextEditingController();
  final _amount = TextEditingController();
  late String _type = widget.initialType;
  DateTime? _date;
  bool _saving = false;

  bool get _isPromise => _type == 'promise';

  @override
  void dispose() {
    _note.dispose();
    _amount.dispose();
    super.dispose();
  }

  Future<void> _save(LedgerController ctrl) async {
    final amount = Money.tryParse(_amount.text.trim()) ?? Money.zero;
    if (_isPromise && _date == null) {
      showSmrtSnack(context, 'Choose the day they promised to pay.', isError: true);
      return;
    }
    if (!_isPromise && _note.text.trim().isEmpty && _date == null) {
      showSmrtSnack(context, 'Write a note or choose a day to follow up.', isError: true);
      return;
    }
    setState(() => _saving = true);
    final ok = await runWithFeedback(
      context,
      () => ctrl.addPartyFollowup(
        partyId: widget.summary.party.id,
        logType: _type,
        note: _note.text.trim(),
        promiseAmount: _isPromise ? amount : Money.zero,
        followUpDate: _date,
      ),
      success: _date == null
          ? 'Note saved.'
          : 'Saved. It comes up under Collect today on ${DateHelpers.shortDate.format(_date!)}.',
    );
    if (!mounted) return;
    setState(() => _saving = false);
    if (ok) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final party = widget.summary.party;
    final history = ctrl.getPartyFollowups(party.id);
    final now = DateTime.now();

    return SheetBody(
      title: 'Follow-ups',
      subtitle: party.name,
      children: [
        if (ctrl.canCreate) ...[
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final MapEntry(key: type, value: (label, icon)) in _logTypes.entries)
                ChoiceChip(
                  avatar: Icon(icon, size: 14),
                  label: Text(label),
                  selected: _type == type,
                  onSelected: (_) => setState(() => _type = type),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              if (_isPromise) ...[
                Expanded(
                  child: TextField(
                    controller: _amount,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(
                      labelText: 'Promised amount',
                      prefixText: '${ctrl.profile.currencySymbol} ',
                    ),
                  ),
                ),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: DateButton(
                  label: _isPromise ? 'Will pay on *' : 'Follow up again on',
                  date: _date,
                  first: DateTime(now.year, now.month, now.day),
                  onPicked: (d) => setState(() => _date = d),
                  onCleared: () => setState(() => _date = null),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _note,
            maxLines: 2,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(labelText: 'What was said'),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: _saving ? null : () => _save(ctrl),
              child: const Text('Save'),
            ),
          ),
          const SizedBox(height: 18),
        ],
        Text('HISTORY', style: Theme.of(context).textTheme.labelSmall),
        const SizedBox(height: 4),
        if (history.isEmpty)
          Text('Nothing noted yet.', style: Theme.of(context).textTheme.bodySmall)
        else
          for (final f in history) FollowupTile(followup: f),
      ],
    );
  }
}

class FollowupTile extends StatelessWidget {
  final PartyFollowup followup;
  const FollowupTile({super.key, required this.followup});

  /// One line about a promise or a planned follow-up.
  static String describe(PartyFollowup f, String Function(Money) format) {
    final on = f.followUpDate == null ? '' : DateHelpers.shortDate.format(f.followUpDate!);
    if (f.logType == 'promise') {
      return 'Promised ${f.promiseAmount.isPositive ? '${format(f.promiseAmount)} ' : 'to pay '}'
          '${on.isEmpty ? '' : 'on $on'}'.trim();
    }
    return on.isEmpty ? '' : 'Follow up on $on';
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final f = followup;
    final (label, icon) = _logTypes[f.logType] ?? _logTypes['call']!;
    final plan = describe(f, ctrl.formatBalance);
    return ListTile(
      contentPadding: EdgeInsets.zero,
      dense: true,
      leading: Icon(icon, size: 18, color: context.colors.brand),
      title: Text([label, if (plan.isNotEmpty) plan].join(' · ')),
      subtitle: Text(
        [
          if (f.note.isNotEmpty) f.note,
          '${DateHelpers.dateTime.format(f.createdAt)} · ${f.createdByProfile}',
        ].join('\n'),
      ),
    );
  }
}

/// Works out interest on late bills and adds it to the khata only when the user says so.
class OverdueInterestSheet extends StatefulWidget {
  final PartySummary summary;
  const OverdueInterestSheet({super.key, required this.summary});

  @override
  State<OverdueInterestSheet> createState() => _OverdueInterestSheetState();
}

class _OverdueInterestSheetState extends State<OverdueInterestSheet> {
  final _rate = TextEditingController(text: '18');
  final _grace = TextEditingController(text: '0');
  bool _compound = false;
  DateTime _asOf = DateTime.now();
  bool _saving = false;

  @override
  void dispose() {
    _rate.dispose();
    _grace.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final c = context.colors;
    final text = Theme.of(context).textTheme;
    final rate = RateBps.tryParse(_rate.text);
    final interest = rate == null
        ? null
        : ctrl.calculatePartyInterest(
            widget.summary.party.id,
            annualRate: rate,
            graceDays: int.tryParse(_grace.text.trim()) ?? 0,
            compoundMonthly: _compound,
            asOf: _asOf,
          );
    final total = interest?.total ?? Money.zero;
    final fmt = ctrl.formatBalance;

    return SheetBody(
      title: 'Interest on late payment',
      subtitle: widget.summary.party.name,
      children: [
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _rate,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  labelText: 'Interest per year',
                  suffixText: '%',
                  errorText: rate == null ? 'Enter a rate' : null,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: TextField(
                controller: _grace,
                keyboardType: TextInputType.number,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  labelText: 'Free days after due date',
                  suffixText: 'days',
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        DateButton(
          label: 'Interest up to',
          date: _asOf,
          last: DateTime.now(),
          onPicked: (d) => setState(() => _asOf = d),
        ),
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          value: _compound,
          onChanged: (v) => setState(() => _compound = v),
          title: const Text('Add interest on interest every month', style: TextStyle(fontSize: 13)),
        ),
        const SizedBox(height: 4),
        if (interest == null || interest.lines.isEmpty)
          const SheetNote('Nothing is late, or interest has already been charged up to this day.')
        else ...[
          for (final l in interest.lines)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '${l.item.voucherNo} · ${fmt(l.item.unpaid)} · ${l.days} '
                      '${l.days == 1 ? 'day' : 'days'}',
                      style: text.bodySmall,
                    ),
                  ),
                  Text(fmt(l.interest), style: SmrtTheme.numeric(size: 13, color: c.inkPrimary)),
                ],
              ),
            ),
          const Divider(height: 18),
          Row(
            children: [
              Expanded(child: Text('Total interest', style: text.titleMedium)),
              Text(fmt(total), style: SmrtTheme.numeric(size: 20, color: c.debit)),
            ],
          ),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: _saving
                  ? null
                  : () async {
                      setState(() => _saving = true);
                      final ok = await runWithFeedback(
                        context,
                        () => ctrl.postPartyInterest(interest),
                        success: 'Interest added to the khata.',
                      );
                      if (!context.mounted) return;
                      setState(() => _saving = false);
                      if (ok) Navigator.of(context).pop(true);
                    },
              child: Text('Add ${fmt(total)} to what they owe'),
            ),
          ),
        ],
        const SizedBox(height: 10),
        Text(
          'Interest is never added on its own. Each late entry is charged from its due date, and days '
          'already charged are skipped.',
          style: text.bodySmall,
        ),
      ],
    );
  }
}

/// Gives up on money that will not come.
class WriteOffSheet extends StatefulWidget {
  final PartySummary summary;
  const WriteOffSheet({super.key, required this.summary});

  @override
  State<WriteOffSheet> createState() => _WriteOffSheetState();
}

class _WriteOffSheetState extends State<WriteOffSheet> {
  late final _amount = TextEditingController(text: widget.summary.netBalance.toInputString());
  final _reason = TextEditingController();
  bool _saving = false;

  @override
  void dispose() {
    _amount.dispose();
    _reason.dispose();
    super.dispose();
  }

  Future<void> _save(LedgerController ctrl) async {
    final amount = Money.tryParse(_amount.text.trim());
    if (amount == null || !amount.isPositive) {
      showSmrtSnack(context, 'Enter an amount greater than zero.', isError: true);
      return;
    }
    setState(() => _saving = true);
    final ok = await runWithFeedback(
      context,
      () => ctrl.postBadDebtWriteOff(
        partyId: widget.summary.party.id,
        amount: amount,
        reason: _reason.text.trim(),
      ),
      success: '${ctrl.formatMoney(amount)} written off as a bad debt.',
    );
    if (!mounted) return;
    setState(() => _saving = false);
    if (ok) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    return SheetBody(
      title: 'Write off as bad debt',
      subtitle: '${widget.summary.party.name} owes ${ctrl.formatBalance(widget.summary.netBalance)}',
      children: [
        const SheetNote(
          'Use this when you do not expect to be paid. The amount leaves their balance and counts as '
          'a loss. If they pay later, record it as You Got.',
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _amount,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(
            labelText: 'Amount to write off',
            prefixText: '${ctrl.profile.currencySymbol} ',
          ),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _reason,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(
            labelText: 'Reason',
            hintText: 'For example: shop closed',
          ),
        ),
        const SizedBox(height: 16),
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            style: FilledButton.styleFrom(backgroundColor: context.colors.debit),
            onPressed: _saving ? null : () => _save(ctrl),
            child: const Text('Write off'),
          ),
        ),
      ],
    );
  }
}

/// Joins a party that was added twice. The party the sheet was opened from is the one that stays.
class MergePartiesSheet extends StatefulWidget {
  final PartySummary keep;
  const MergePartiesSheet({super.key, required this.keep});

  @override
  State<MergePartiesSheet> createState() => _MergePartiesSheetState();
}

class _MergePartiesSheetState extends State<MergePartiesSheet> {
  String? _duplicateId;
  bool _saving = false;

  Future<void> _merge(LedgerController ctrl, PartySummary duplicate) async {
    final keep = widget.keep.party.name;
    final ok = await confirmAction(
      context,
      title: 'Merge into $keep?',
      message: 'Everything recorded for ${duplicate.party.name} moves to $keep. '
          'This cannot be undone in one step.',
      action: 'Merge',
    );
    if (!ok || !mounted) return;
    setState(() => _saving = true);
    final done = await runWithFeedback(
      context,
      () => ctrl.mergeParties(
        sourcePartyId: duplicate.party.id,
        targetPartyId: widget.keep.party.id,
      ),
      success: '${duplicate.party.name} is now part of $keep.',
    );
    if (!mounted) return;
    setState(() => _saving = false);
    if (done) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final id = _duplicateId;
    final duplicate = id == null ? null : ctrl.getPartySummary(id);
    final keep = widget.keep;
    final fmt = ctrl.formatBalance;

    String side(PartySummary s) => s.isSettled
        ? 'settled'
        : '${s.isReceivable ? 'owes you' : 'you owe'} ${fmt(s.netBalance.abs())}';

    return SheetBody(
      title: 'Merge a duplicate',
      subtitle: '${keep.party.name} stays. The other one is archived.',
      children: [
        InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () async {
            final picked = await showSmrtSheet<String>(
              context: context,
              builder: (_) => PartyPickerSheet(
                title: 'Which one is the duplicate?',
                canAdd: false,
                where: (s) => s.party.id != keep.party.id,
              ),
            );
            if (picked != null && mounted) setState(() => _duplicateId = picked);
          },
          child: InputDecorator(
            isEmpty: duplicate == null,
            decoration: const InputDecoration(
              labelText: 'Duplicate party',
              prefixIcon: Icon(LucideIcons.users, size: 17),
              suffixIcon: Icon(LucideIcons.chevronDown, size: 16),
            ),
            child: duplicate == null ? null : Text(duplicate.party.name),
          ),
        ),
        if (duplicate != null) ...[
          const SizedBox(height: 12),
          SheetNote(
            'What moves: ${duplicate.entryCount} ${duplicate.entryCount == 1 ? 'entry' : 'entries'}, '
            'bills, follow-ups, recurring entries and phone numbers.'
            '${!ctrl.canViewBalances ? '' : '\nNow: ${keep.party.name} ${side(keep)}; '
                '${duplicate.party.name} ${side(duplicate)}.'
                '\nAfter: ${fmt((keep.netBalance + duplicate.netBalance).abs())} '
                '${(keep.netBalance + duplicate.netBalance).isNegative ? 'you owe' : 'they owe you'}.'}',
            icon: LucideIcons.merge,
          ),
        ],
        const SizedBox(height: 16),
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            onPressed: duplicate == null || _saving ? null : () => _merge(ctrl, duplicate),
            child: const Text('Merge'),
          ),
        ),
      ],
    );
  }
}
