import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:uuid/uuid.dart';

import '../../core/models/books.dart';
import '../../core/models/money.dart';
import '../../core/models/report_table.dart';
import '../../core/services/schedules.dart';
import '../../core/state/ledger_controller.dart';
import '../../core/utils/date_helpers.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';
import '../widgets/form_fields.dart';
import '../widgets/page_frame.dart';
import '../widgets/report_view.dart';
import '../widgets/sheet_parts.dart';
import 'assets_screen.dart';

/// Loans taken and given.
class LoansScreen extends StatelessWidget {
  const LoansScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final c = context.colors;
    final all = ctrl.loans;
    void add() => openPage<void>(context, const LoanFormScreen());
    final today = DateTime.now();
    Money left({required bool taken}) =>
        all.where((l) => l.isTaken == taken).fold(Money.zero, (t, l) => t + l.outstanding);
    return PageFrame(
      title: 'Loans',
      actions: [
        if (ctrl.canCreate)
          IconButton(tooltip: 'Add a loan', onPressed: add, icon: const Icon(LucideIcons.plus, size: 19)),
      ],
      children: [
        if (all.isEmpty)
          EmptyStateView(
            icon: LucideIcons.handCoins,
            title: 'No loans',
            description: 'Add a loan from the bank, or money you lent. The app splits each instalment into interest and '
                'loan, and shows what is left.',
            actionLabel: ctrl.canCreate ? 'Add a loan' : null,
            onAction: add,
          )
        else ...[
          Row(
            children: [
              Expanded(
                child: MetricCard(
                  label: 'We owe',
                  value: ctrl.formatBalance(left(taken: true)),
                  icon: LucideIcons.arrowUpRight,
                  accentColor: c.debit,
                  accentSoft: c.debitSoft,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: MetricCard(
                  label: 'Owed to us',
                  value: ctrl.formatBalance(left(taken: false)),
                  icon: LucideIcons.arrowDownLeft,
                  accentColor: c.credit,
                  accentSoft: c.creditSoft,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          SmrtSurface(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              children: [
                for (final l in all)
                  ListTile(
                    title: Text(l.name),
                    subtitle: Text(
                      l.isClosed
                          ? 'Closed'
                          : l.nextDue == null
                              ? 'Paid back'
                              : '${l.isTaken ? 'Taken' : 'Given'} · next ${ctrl.formatMoney(l.emi)} on ${DateHelpers.shortDate.format(l.nextDue!)}',
                      style: TextStyle(color: (l.nextDue?.isBefore(today) ?? false) ? c.debit : null),
                    ),
                    trailing: Text(ctrl.formatMoney(l.outstanding), style: SmrtTheme.numeric(size: 14)),
                    onTap: () => openPage<void>(context, LoanScreen(l.id)),
                  ),
              ],
            ),
          ),
        ],
        RemovedList(kind: 'loan', removed: ctrl.getRemoved('loan')),
      ],
    );
  }
}

/// One loan: what is left, the instalments to come, and paying.
class LoanScreen extends StatelessWidget {
  final String id;
  const LoanScreen(this.id, {super.key});

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final l = ctrl.loans.where((x) => x.id == id).firstOrNull;
    if (l == null) return const PageFrame(title: 'Loan', children: [SizedBox.shrink()]);
    final plan = Schedules.plan(l);
    final interest = plan.fold<Money>(Money.zero, (t, i) => t + i.interest);
    final table = ReportTable(
      title: 'Instalments of ${l.name}',
      about: 'From ${DateHelpers.shortDate.format(DateTime.now())}',
      columns: const [
        ReportColumn('No.', kind: ColumnKind.number), ReportColumn('Due', kind: ColumnKind.date),
        ReportColumn('Instalment', kind: ColumnKind.money), ReportColumn('Interest', kind: ColumnKind.money),
        ReportColumn('Loan', kind: ColumnKind.money), ReportColumn('Left after it', kind: ColumnKind.money), //
      ],
      rows: [
        for (final (i, p) in plan.indexed)
          [l.paidBefore + l.paidCount + i + 1, p.due, p.total, p.interest, p.principal, p.left],
      ],
      totals: [
        null, null, plan.fold<Money>(Money.zero, (t, i) => t + i.total), interest,
        plan.fold<Money>(Money.zero, (t, i) => t + i.principal), null, //
      ],
    );
    void pay({bool extra = false}) =>
        showSmrtSheet<void>(context: context, builder: (_) => _PaySheet(l, extra: extra));
    return PageFrame(
      title: l.name,
      subtitle: l.isTaken ? 'Loan taken' : 'Loan given',
      actions: [
        if (plan.isNotEmpty) ReportExportButton(table),
        if (ctrl.canDelete)
          IconButton(
            tooltip: 'Remove',
            onPressed: () async {
              if (await removeMadeFor(context, 'loan:$id', l.name) && context.mounted) Navigator.of(context).pop();
            },
            icon: const Icon(LucideIcons.trash2, size: 17),
          ),
      ],
      children: [
        SmrtSurface(
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              AmountRow(l.isTaken ? 'Still to pay back' : 'Still to get back', ctrl.formatMoney(l.outstanding), strong: true),
              AmountRow(l.paidBefore > 0 ? 'Left when this file started' : 'Loan', ctrl.formatMoney(l.principal)),
              AmountRow('Interest', '${l.rate.format()} a year'),
              AmountRow('Instalment', '${ctrl.formatMoney(l.emi)} for ${l.months} months'),
              AmountRow('Interest so far', ctrl.formatMoney(l.interestSoFar)),
              if (plan.isNotEmpty) AmountRow('Interest still to come', ctrl.formatMoney(interest)),
              if (plan.isNotEmpty) AmountRow('Ends', DateHelpers.shortDate.format(plan.last.due)),
            ],
          ),
        ),
        if (l.notes.isNotEmpty) ...[const SizedBox(height: 10), Text(l.notes)],
        const SizedBox(height: 14),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (l.outstanding.isPositive && ctrl.canCreate) ...[
              FilledButton(onPressed: pay, child: Text(l.isTaken ? 'Pay the instalment' : 'Instalment came in')),
              OutlinedButton(onPressed: () => pay(extra: true), child: const Text('Part payment')),
            ],
            if (l.outstanding.isZero && ctrl.canEdit)
              OutlinedButton(
                onPressed: () => runWithFeedback(
                  context,
                  () => ctrl.closeLoan(id, closed: !l.isClosed),
                  success: l.isClosed ? 'Open again.' : 'Closed.',
                ),
                child: Text(l.isClosed ? 'Open again' : 'Close the loan'),
              ),
          ],
        ),
        if (plan.isNotEmpty) ...[
          const SizedBox(height: 18),
          const SectionHeader(title: 'Still to come'),
          const SizedBox(height: 10),
          ReportTableView(table),
        ],
      ],
    );
  }
}

class _PaySheet extends StatefulWidget {
  final Loan loan;
  final bool extra;
  const _PaySheet(this.loan, {required this.extra});

  @override
  State<_PaySheet> createState() => _PaySheetState();
}

class _PaySheetState extends State<_PaySheet> {
  final String _key = const Uuid().v4();
  late final _principal = TextEditingController();
  late final _interest = TextEditingController();
  final _penalty = TextEditingController();
  final _ref = TextEditingController();
  late DateTime _date;
  String? _account;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final next = Schedules.plan(widget.loan).firstOrNull;
    final now = DateTime.now();
    _date = widget.extra || next == null || next.due.isAfter(now) ? now : next.due;
    if (!widget.extra && next != null) {
      _principal.text = next.principal.toInputString();
      _interest.text = next.interest.toInputString();
    }
    _account = widget.loan.moneyAccountId;
  }

  @override
  void dispose() {
    for (final t in [_principal, _interest, _penalty, _ref]) {
      t.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    if (!ctrl.accounts.any((a) => a.id == _account)) _account = ctrl.accounts.firstOrNull?.id;
    final total = moneyIn(_principal) + moneyIn(_interest) + moneyIn(_penalty);
    void changed(String _) => setState(() {});
    return SheetBody(
      title: widget.extra ? 'Part payment' : 'Instalment',
      subtitle: widget.extra
          ? 'Makes the loan smaller, so it ends sooner.'
          : 'The bank’s statement may split it a little differently. Type its figures if so.',
      children: [
        FieldRow(minWidth: 150, children: [
          AmountField(_principal, 'Off the loan', onChanged: changed),
          if (!widget.extra) AmountField(_interest, 'Interest', onChanged: changed),
          if (!widget.extra) AmountField(_penalty, 'Late fee', onChanged: changed),
          DateButton(label: 'On', date: _date, onPicked: (d) => setState(() => _date = d)),
        ]),
        const SizedBox(height: 10),
        FieldRow(minWidth: 180, children: [
          MoneyAccountField(
            value: _account,
            label: widget.loan.isTaken ? 'From' : 'Into',
            onChanged: (v) => setState(() => _account = v),
          ),
          TextField(controller: _ref, decoration: const InputDecoration(labelText: 'Reference')),
        ]),
        const SizedBox(height: 16),
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            onPressed: _saving || !total.isPositive || _account == null
                ? null
                : () async {
                    setState(() => _saving = true);
                    final ok = await runWithFeedback(
                      context,
                      () => ctrl.payLoan(
                        widget.loan.id,
                        date: _date,
                        principal: moneyIn(_principal),
                        interest: moneyIn(_interest),
                        penalty: moneyIn(_penalty),
                        moneyAccountId: _account!,
                        referenceNo: _ref.text,
                        isExtra: widget.extra,
                        idempotencyKey: _key,
                      ),
                      success: '${ctrl.formatMoney(total)} saved.',
                    );
                    if (!context.mounted) return;
                    ok ? Navigator.of(context).pop() : setState(() => _saving = false);
                  },
            child: Text(_saving ? 'Saving…' : 'Save ${ctrl.formatMoney(total)}'),
          ),
        ),
      ],
    );
  }
}

/// Adds a loan. The instalment is worked out and can be typed over.
class LoanFormScreen extends StatefulWidget {
  const LoanFormScreen({super.key});

  @override
  State<LoanFormScreen> createState() => _LoanFormScreenState();
}

class _LoanFormScreenState extends State<LoanFormScreen> {
  final _name = TextEditingController();
  final _amount = TextEditingController();
  final _rate = TextEditingController();
  final _months = TextEditingController();
  final _emi = TextEditingController();
  final _charges = TextEditingController();
  final _paidBefore = TextEditingController();
  final _notes = TextEditingController();
  bool _taken = true, _old = false, _ownEmi = false, _saving = false;
  LoanMethod _method = LoanMethod.reducing;
  DateTime _start = DateTime.now();
  DateTime? _first;
  String? _account;

  @override
  void dispose() {
    for (final t in [_name, _amount, _rate, _months, _emi, _charges, _paidBefore, _notes]) {
      t.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    _account ??= ctrl.accounts.firstOrNull?.id;
    final principal = moneyIn(_amount);
    final rate = RateBps.tryParse(_rate.text.trim()) ?? RateBps.zero;
    final months = int.tryParse(_months.text.trim()) ?? 0;
    final first = _first ?? DateTime(_start.year, _start.month + 1, _start.day);
    final ready = principal.isPositive && months > 0 && months <= 600;
    if (ready && !_ownEmi) {
      final emi = Schedules.emi(principal, rate, months, _method).toInputString();
      if (_emi.text != emi) _emi.text = emi;
    }
    void changed(String _) => setState(() {});
    final draft = Loan(
      name: _name.text,
      isTaken: _taken,
      moneyAccountId: _account,
      principal: principal,
      rate: rate,
      method: _method,
      months: months,
      emi: moneyIn(_emi),
      startedOn: _start,
      firstDue: first,
      paidBefore: _old ? int.tryParse(_paidBefore.text.trim()) ?? 0 : 0,
      notes: _notes.text,
      outstanding: principal,
    );
    final plan = ready ? Schedules.plan(draft) : const <Instalment>[];
    const gap = SizedBox(height: 12);

    return PageFrame(
      title: 'New loan',
      hasUnsavedTyping: _name.text.isNotEmpty && !_saving,
      bottom: FilledButton(
        onPressed: _saving
            ? null
            : () async {
                setState(() => _saving = true);
                final ok = await runWithFeedback(
                  context,
                  () => ctrl.addLoan(draft, isOpening: _old, charges: _old ? Money.zero : moneyIn(_charges)),
                  success: '${_name.text.trim()} saved.',
                );
                if (!context.mounted) return;
                if (!ok) return setState(() => _saving = false);
                WidgetsBinding.instance.addPostFrameCallback((_) => context.mounted ? Navigator.of(context).pop() : null);
              },
        child: Text(_saving ? 'Saving…' : 'Save'),
      ),
      children: [
        SegmentedButton<bool>(
          showSelectedIcon: false,
          segments: const [
            ButtonSegment(value: true, label: Text('We borrowed')),
            ButtonSegment(value: false, label: Text('We lent')),
          ],
          selected: {_taken},
          onSelectionChanged: (s) => setState(() => _taken = s.first),
        ),
        gap,
        TextField(
          controller: _name,
          onChanged: changed,
          textCapitalization: TextCapitalization.words,
          decoration: InputDecoration(labelText: _taken ? 'From whom *' : 'To whom *', hintText: 'For example: HDFC van loan'),
        ),
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          value: _old,
          onChanged: (v) => setState(() => _old = v),
          title: const Text('It was running before I started this file'),
        ),
        FieldRow(minWidth: 160, children: [
          AmountField(_amount, _old ? 'Left of it now *' : 'Amount *', onChanged: changed),
          NumberField(_rate, 'Interest per year', suffix: '%', onChanged: changed),
          NumberField(_months, _old ? 'Months left *' : 'Months *', onChanged: changed),
        ]),
        gap,
        DropdownButtonFormField<LoanMethod>(
          initialValue: _method,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Interest is'),
          items: [
            for (final m in LoanMethod.values)
              DropdownMenuItem(value: m, child: Text(m.label, overflow: TextOverflow.ellipsis)),
          ],
          onChanged: (m) => setState(() => _method = m ?? _method),
        ),
        gap,
        FieldRow(minWidth: 160, children: [
          DateButton(label: _old ? 'As on' : 'Money moved on', date: _start, onPicked: (d) => setState(() => _start = d)),
          DateButton(label: _old ? 'Next instalment' : 'First instalment', date: first, onPicked: (d) => setState(() => _first = d)),
          AmountField(
            _emi,
            'Instalment',
            helper: _ownEmi ? 'Your figure.' : 'Worked out. Type the bank’s figure if it differs.',
            onChanged: (_) => setState(() => _ownEmi = true),
          ),
        ]),
        gap,
        FieldRow(minWidth: 180, children: [
          MoneyAccountField(
            value: _account,
            label: _old ? 'Instalments go through' : (_taken ? 'Money came into' : 'Money left from'),
            onChanged: (v) => setState(() => _account = v),
          ),
          if (!_old) AmountField(_charges, 'Fees taken off', helper: 'What the bank kept back at the start.'),
          if (_old) NumberField(_paidBefore, 'Instalments paid before'),
        ]),
        if (plan.isNotEmpty) ...[
          gap,
          SheetNote(
            '${plan.length} instalments until ${DateHelpers.shortDate.format(plan.last.due)}. '
            'Interest in all: ${ctrl.formatMoney(plan.fold(Money.zero, (t, i) => t + i.interest))}.',
          ),
        ],
        MoreOptions(children: [
          TextField(controller: _notes, maxLines: 3, minLines: 1, decoration: const InputDecoration(labelText: 'Notes')),
        ]),
      ],
    );
  }
}
