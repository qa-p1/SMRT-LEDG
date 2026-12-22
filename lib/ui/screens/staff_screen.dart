import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:uuid/uuid.dart';

import '../../core/constants/accounting_constants.dart';
import '../../core/models/money.dart';
import '../../core/models/payroll.dart';
import '../../core/models/report_table.dart';
import '../../core/services/payroll.dart';
import '../../core/state/ledger_controller.dart';
import '../../core/utils/date_helpers.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';
import '../widgets/form_fields.dart';
import '../widgets/keys.dart';
import '../widgets/page_frame.dart';
import '../widgets/report_view.dart';
import '../widgets/sheet_parts.dart';
import 'attendance_screen.dart';

/// Everyone who works here, what they are owed, and the way to attendance and payslips.
class StaffScreen extends StatelessWidget {
  const StaffScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final c = context.colors;
    final all = ctrl.staff, gone = ctrl.archivedStaff;
    void page(Widget w) => openPage<void>(context, w);
    final owed = all.where((s) => s.owed.isPositive).fold(Money.zero, (t, s) => t + s.owed);
    final advances = all.where((s) => s.owed.isNegative).fold(Money.zero, (t, s) => t - s.owed);
    final dues = ctrl.staffDues;

    return PageFrame(
      title: 'Staff and pay',
      actions: [
        if (ctrl.canManageSettings)
          IconButton(tooltip: 'PF and ESI rates', onPressed: () => page(const PayRatesScreen()), icon: const Icon(LucideIcons.percent, size: 18)),
        if (ctrl.canCreate)
          IconButton(tooltip: 'Add a person', onPressed: () => page(const StaffFormScreen()), icon: const Icon(LucideIcons.userPlus, size: 18)),
      ],
      children: [
        if (all.isEmpty)
          EmptyStateView(
            icon: LucideIcons.idCard,
            title: 'No staff yet',
            description: 'Add the people who work for you. Mark who came, give advances, and make the payslips of the month with PF and ESI.',
            actionLabel: ctrl.canCreate ? 'Add a person' : null,
            onAction: () => page(const StaffFormScreen()),
          )
        else ...[
          Row(
            children: [
              Expanded(
                child: MetricCard(label: 'Salary to pay', value: ctrl.formatBalance(owed), icon: LucideIcons.arrowUpRight, accentColor: c.debit, accentSoft: c.debitSoft),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: MetricCard(label: 'Advances given', value: ctrl.formatBalance(advances), icon: LucideIcons.arrowDownLeft, accentColor: c.credit, accentSoft: c.creditSoft),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                onPressed: () => page(const AttendanceScreen()),
                icon: const Icon(LucideIcons.calendarCheck, size: 16),
                label: const Text('Attendance'),
              ),
              OutlinedButton.icon(
                onPressed: () => page(const PayMonthScreen()),
                icon: const Icon(LucideIcons.receiptIndianRupee, size: 16),
                label: const Text('Payslips'),
              ),
              if (dues.isPositive && ctrl.canCreate)
                OutlinedButton.icon(
                  onPressed: () => showSmrtSheet<void>(context: context, builder: (_) => const _PaySheet()),
                  icon: const Icon(LucideIcons.landmark, size: 16),
                  label: Text('PF and ESI to pay: ${ctrl.formatBalance(dues)}'),
                ),
            ],
          ),
          const SizedBox(height: 14),
          SmrtSurface(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              children: [
                for (final s in all)
                  ListTile(
                    title: Text(s.name),
                    subtitle: Text([
                      if (s.job.isNotEmpty) s.job,
                      '${ctrl.formatMoney(s.plan.total)} a ${s.plan.isDaily ? 'day' : 'month'}',
                    ].join(' · ')),
                    trailing: OwedText(s.owed),
                    onTap: () => page(StaffDetailScreen(s.id)),
                  ),
              ],
            ),
          ),
        ],
        if (gone.isNotEmpty)
          MoreOptions(
            title: 'Archived',
            children: [
              for (final s in gone)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(s.name),
                  trailing: ctrl.canEdit
                      ? TextButton(
                          onPressed: () => runWithFeedback(context, () => ctrl.archiveStaff(s.id, archived: false), success: '${s.name} is back.'),
                          child: const Text('Bring back'),
                        )
                      : null,
                  onTap: () => page(StaffDetailScreen(s.id)),
                ),
            ],
          ),
      ],
    );
  }
}

/// "₹500 to pay" or "₹500 advance".
class OwedText extends StatelessWidget {
  final Money owed;
  const OwedText(this.owed, {super.key});

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final c = context.colors;
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Text(
          ctrl.formatBalance(owed.abs()),
          style: SmrtTheme.numeric(size: 14, color: owed.isPositive ? c.debit : owed.isNegative ? c.credit : c.inkMuted),
        ),
        Text(
          owed.isPositive ? 'to pay' : owed.isNegative ? 'advance' : 'settled',
          style: TextStyle(fontSize: 11, color: c.inkSecondary),
        ),
      ],
    );
  }
}

/// One person: what is owed, everything earned and paid, and their payslips.
class StaffDetailScreen extends StatelessWidget {
  final String id;
  const StaffDetailScreen(this.id, {super.key});

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final c = context.colors;
    final s = [...ctrl.staff, ...ctrl.archivedStaff].where((x) => x.id == id).firstOrNull;
    if (s == null) return const PageFrame(title: 'Staff', children: [SizedBox.shrink()]);
    final rows = ctrl.staffRows(id);
    final plan = s.plan;
    final table = ReportTable(
      title: 'Pay of ${s.name}',
      about: 'As on ${DateHelpers.shortDate.format(DateTime.now())}',
      columns: const [
        ReportColumn('Day', kind: ColumnKind.date), ReportColumn('What', flex: 2), ReportColumn('Earned', kind: ColumnKind.money),
        ReportColumn('Paid', kind: ColumnKind.money), ReportColumn('To pay', kind: ColumnKind.money), //
      ],
      rows: [for (final r in rows) [r.day, r.title, r.earned.isZero ? null : r.earned, r.paid.isZero ? null : r.paid, r.owed]],
    );
    return PageFrame(
      title: s.name,
      subtitle: s.job.isEmpty ? null : s.job,
      actions: [
        if (rows.isNotEmpty) ReportExportButton(table),
        if (ctrl.canEdit)
          IconButton(tooltip: 'Change', onPressed: () => openPage<void>(context, StaffFormScreen(existing: s)), icon: const Icon(LucideIcons.pencil, size: 18)),
        if (ctrl.canEdit && !s.isArchived)
          IconButton(
            tooltip: 'Archive',
            onPressed: () async {
              final yes = await confirmAction(context,
                  title: 'Archive ${s.name}?', message: 'They leave the list. Their payslips and payments stay in the books.', action: 'Archive');
              if (yes && context.mounted && await runWithFeedback(context, () => ctrl.archiveStaff(id), success: '${s.name} archived.') && context.mounted) {
                Navigator.of(context).pop();
              }
            },
            icon: const Icon(LucideIcons.archive, size: 18),
          ),
      ],
      children: [
        SmrtSurface(
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              AmountRow(s.owed.isNegative ? 'Advance to settle' : 'To pay now', ctrl.formatBalance(s.owed.abs()), strong: true, color: s.owed.isPositive ? c.debit : null),
              AmountRow('Basic pay', '${ctrl.formatMoney(plan.basic)} a ${plan.isDaily ? 'day' : 'month'}'),
              for (final p in plan.parts) AmountRow(p.name, ctrl.formatMoney(p.amount)),
              AmountRow('Since', DateHelpers.shortDate.format(s.joinedOn)),
              if (s.leftOn != null) AmountRow('Until', DateHelpers.shortDate.format(s.leftOn!)),
              if (s.phone.isNotEmpty) AmountRow('Phone', s.phone),
              if (s.payTo.isNotEmpty) AmountRow('Pay to', s.payTo),
            ],
          ),
        ),
        if (s.note.isNotEmpty) ...[const SizedBox(height: 10), Text(s.note)],
        const SizedBox(height: 14),
        if (ctrl.canCreate && !s.isArchived)
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton(
                onPressed: () => showSmrtSheet<void>(context: context, builder: (_) => _PaySheet(staff: s)),
                child: Text(s.owed.isPositive ? 'Pay salary' : 'Give an advance'),
              ),
              OutlinedButton(onPressed: () => openPage<void>(context, const PayMonthScreen()), child: const Text('Payslips')),
            ],
          ),
        const SizedBox(height: 16),
        for (final r in rows.reversed)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(r.title),
            subtitle: Text(DateHelpers.shortDate.format(r.day)),
            trailing: Text(
              r.earned.isPositive ? '+ ${ctrl.formatBalance(r.earned)}' : '− ${ctrl.formatBalance(r.paid)}',
              style: SmrtTheme.numeric(size: 14, color: r.earned.isPositive ? c.inkPrimary : c.credit),
            ),
            onTap: () async {
              final slip = r.slipId == null ? null : ctrl.payslips(staffId: id).where((p) => p.id == r.slipId).firstOrNull;
              if (slip != null) return openPage<void>(context, PayslipScreen(slip));
              if (!ctrl.canDelete) return;
              final yes = await confirmAction(context,
                  title: 'Take this payment out?', message: '${r.title}, ${r.paid.format()}. It goes to the Recycle Bin.', action: 'Take out', danger: true);
              if (yes && context.mounted) await runWithFeedback(context, () => ctrl.deleteLedgerEntry(r.voucherId), success: 'Moved to the Recycle Bin.');
            },
          ),
      ],
    );
  }
}

/// Pays someone, or, without a person, the PF and ESI that were kept back.
class _PaySheet extends StatefulWidget {
  final Staff? staff;
  const _PaySheet({this.staff});

  @override
  State<_PaySheet> createState() => _PaySheetState();
}

class _PaySheetState extends State<_PaySheet> {
  final String _key = const Uuid().v4();
  final _amount = TextEditingController(), _note = TextEditingController();
  DateTime _date = DateTime.now();
  PaymentMode _mode = PaymentMode.cash;
  String? _account;
  bool _started = false, _saving = false;

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _save(LedgerController ctrl) async {
    final s = widget.staff, amount = moneyIn(_amount);
    setState(() => _saving = true);
    final ok = await runWithFeedback(
      context,
      () => s == null
          ? ctrl.payStaffDues(date: _date, amount: amount, moneyAccountId: _account!, referenceNo: _note.text, idempotencyKey: _key)
          : ctrl.payStaff(s.id, date: _date, amount: amount, moneyAccountId: _account!, mode: _mode, note: _note.text, idempotencyKey: _key),
      success: '${ctrl.formatMoney(amount)} saved.',
    );
    if (!mounted) return;
    ok ? Navigator.of(context).pop() : setState(() => _saving = false);
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final s = widget.staff;
    if (!_started) {
      _started = true;
      final due = s == null ? ctrl.staffDues : s.owed;
      if (due.isPositive) _amount.text = due.toInputString();
      _account = ctrl.accounts.where((a) => a.isDefault).firstOrNull?.id ?? ctrl.accounts.firstOrNull?.id;
    }
    final amount = moneyIn(_amount);
    final canSave = !_saving && amount.isPositive && _account != null;
    return SaveKeys(
      onSave: canSave ? () => _save(ctrl) : null,
      child: SheetBody(
        title: s == null ? 'Pay PF, ESI and tax' : s.owed.isPositive ? 'Pay ${s.name}' : 'Advance to ${s.name}',
        subtitle: s != null && s.owed.isPositive && amount > s.owed ? '${(amount - s.owed).format()} of it is an advance.' : null,
        children: [
          FieldRow(minWidth: 170, children: [
            AmountField(_amount, 'Amount', autofocus: true, onChanged: (_) => setState(() {})),
            DateButton(label: 'On', date: _date, onPicked: (d) => setState(() => _date = d)),
          ]),
          const SizedBox(height: 10),
          FieldRow(minWidth: 170, children: [
            MoneyAccountField(value: _account, label: 'From', onChanged: (v) => setState(() => _account = v)),
            if (s != null)
              DropdownButtonFormField<PaymentMode>(
                initialValue: _mode,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'How'),
                items: [
                  for (final m in const [PaymentMode.cash, PaymentMode.upi, PaymentMode.bankTransfer, PaymentMode.cheque])
                    DropdownMenuItem(value: m, child: Text(m.label)),
                ],
                onChanged: (m) => setState(() => _mode = m!),
              ),
            TextField(controller: _note, decoration: InputDecoration(labelText: s == null ? 'Challan number' : 'Note')),
          ]),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: FilledButton(onPressed: canSave ? () => _save(ctrl) : null, child: Text(_saving ? 'Saving…' : 'Save ${ctrl.formatMoney(amount)}')),
          ),
        ],
      ),
    );
  }
}

/// Adds or changes a person and what they earn.
class StaffFormScreen extends StatefulWidget {
  final Staff? existing;
  const StaffFormScreen({super.key, this.existing});

  @override
  State<StaffFormScreen> createState() => _StaffFormScreenState();
}

class _StaffFormScreenState extends State<StaffFormScreen> {
  final Map<String, TextEditingController> _t = {};
  final List<({TextEditingController name, TextEditingController amount, ValueNotifier<bool> isWage})> _parts = [];
  late DateTime _joined;
  DateTime? _left;
  late int _off, _days;
  late bool _daily, _pf, _pfAll, _pension, _esi;
  late DateTime _from;
  bool _changed = false, _saving = false;

  TextEditingController _c(String k, [String v = '']) => _t.putIfAbsent(k, () => TextEditingController(text: v));

  @override
  void initState() {
    super.initState();
    final s = widget.existing, p = s?.plan ?? const PayPlan(), now = DateTime.now();
    _c('name', s?.name ?? '');
    _c('phone', s?.phone ?? '');
    _c('job', s?.job ?? '');
    _c('payTo', s?.payTo ?? '');
    _c('pfNo', s?.pfNo ?? '');
    _c('esiNo', s?.esiNo ?? '');
    _c('note', s?.note ?? '');
    _c('basic', p.basic.isZero ? '' : p.basic.toInputString());
    _c('overtime', p.overtimePerHour.isZero ? '' : p.overtimePerHour.toInputString());
    _c('pt', p.professionalTax.isZero ? '' : p.professionalTax.toInputString());
    for (final x in p.parts) {
      _addPart(x.name, x.amount.toInputString(), x.isWage);
    }
    _joined = s?.joinedOn ?? DateTime(now.year, now.month, now.day);
    _left = s?.leftOn;
    _off = s?.weeklyOff ?? 7;
    _days = p.daysInMonth;
    _daily = p.isDaily;
    _pf = p.hasPf;
    _pfAll = p.pfOnAll;
    _pension = p.hasPension;
    _esi = p.hasEsi;
    _from = DateTime(now.year, now.month);
  }

  void _addPart([String name = '', String amount = '', bool isWage = false]) =>
      _parts.add((name: TextEditingController(text: name), amount: TextEditingController(text: amount), isWage: ValueNotifier(isWage)));

  @override
  void dispose() {
    for (final c in _t.values) {
      c.dispose();
    }
    for (final p in _parts) {
      p.name.dispose();
      p.amount.dispose();
      p.isWage.dispose();
    }
    super.dispose();
  }

  PayPlan get _plan => PayPlan(
        isDaily: _daily,
        basic: moneyIn(_c('basic')),
        parts: [
          for (final p in _parts)
            if (moneyIn(p.amount).isPositive) PayPart(p.name.text.trim().isEmpty ? 'Allowance' : p.name.text.trim(), moneyIn(p.amount), isWage: p.isWage.value),
        ],
        overtimePerHour: moneyIn(_c('overtime')),
        daysInMonth: _daily ? 0 : _days,
        hasPf: _pf,
        pfOnAll: _pf && _pfAll,
        hasPension: _pension,
        hasEsi: _esi,
        professionalTax: moneyIn(_c('pt')),
      );

  Future<void> _save(LedgerController ctrl) async {
    final old = widget.existing;
    setState(() => _saving = true);
    final ok = await runWithFeedback(
      context,
      () => ctrl.saveStaff(
        Staff(
          id: old?.id ?? '', name: _c('name').text, phone: _c('phone').text, job: _c('job').text, joinedOn: _joined, leftOn: _left, weeklyOff: _off,
          payTo: _c('payTo').text, pfNo: _c('pfNo').text, esiNo: _c('esiNo').text, note: _c('note').text, plan: _plan, //
        ),
        payFrom: _from,
      ),
      success: '${_c('name').text.trim()} saved.',
    );
    if (!mounted) return;
    ok ? Navigator.of(context).pop() : setState(() => _saving = false);
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final old = widget.existing;
    final plan = _plan;
    void set(VoidCallback f) => setState(() {
          f();
          _changed = true;
        });
    void typed(String _) => set(() {});
    Widget field(String key, String label, {TextInputType? type, TextCapitalization caps = TextCapitalization.none}) =>
        TextField(controller: _c(key), keyboardType: type, textCapitalization: caps, onChanged: typed, decoration: InputDecoration(labelText: label));
    Widget toggle(String title, String about, bool value, ValueChanged<bool> on) => SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          title: Text(title),
          subtitle: Text(about),
          value: value,
          onChanged: (v) => set(() => on(v)),
        );
    final esiCeiling = Payroll.ratesOn(ctrl.payRates, DateTime.now()).esiCeiling;
    final payChanged = old != null && old.plan.encode() != plan.encode();
    final months = [for (var i = 1; i >= -11; i--) DateTime(DateTime.now().year, DateTime.now().month + i)];
    final canSave = !_saving && _c('name').text.trim().isNotEmpty && plan.basic.isPositive;

    return PageFrame(
      title: old == null ? 'Add a person' : 'Change ${old.name}',
      hasUnsavedTyping: _changed && !_saving,
      onSave: canSave ? () => _save(ctrl) : null,
      bottom: FilledButton(onPressed: canSave ? () => _save(ctrl) : null, child: Text(_saving ? 'Saving…' : 'Save')),
      children: [
        FieldRow(minWidth: 220, children: [
          field('name', 'Name *', caps: TextCapitalization.words),
          field('job', 'Work', caps: TextCapitalization.sentences),
          field('phone', 'Phone', type: TextInputType.phone),
          DateButton(label: 'First day', date: _joined, onPicked: (d) => set(() => _joined = d)),
          DateButton(label: 'Last day', date: _left, onPicked: (d) => set(() => _left = d), onCleared: () => set(() => _left = null)),
          DropdownButtonFormField<int>(
            initialValue: _off,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Day off each week'),
            items: [
              const DropdownMenuItem(value: 0, child: Text('None')),
              // 1 January 2024 was a Monday.
              for (var d = 1; d <= 7; d++) DropdownMenuItem(value: d, child: Text(DateHelpers.weekday.format(DateTime(2024, 1, d)))),
            ],
            onChanged: (v) => set(() => _off = v!),
          ),
        ]),
        const SizedBox(height: 18),
        const SectionHeader(title: 'Pay'),
        const SizedBox(height: 10),
        SegmentedButton<bool>(
          segments: const [ButtonSegment(value: false, label: Text('By the month')), ButtonSegment(value: true, label: Text('By the day'))],
          selected: {_daily},
          onSelectionChanged: (v) => set(() => _daily = v.first),
        ),
        const SizedBox(height: 12),
        FieldRow(minWidth: 200, children: [
          AmountField(_c('basic'), _daily ? 'Basic pay for a day *' : 'Basic pay for a month *', onChanged: typed),
          AmountField(_c('overtime'), 'Overtime, for an hour', onChanged: typed),
          if (!_daily)
            DropdownButtonFormField<int>(
              initialValue: _days,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'A day away costs'),
              items: const [
                DropdownMenuItem(value: 0, child: Text('Pay ÷ days of the month')),
                DropdownMenuItem(value: 30, child: Text('Pay ÷ 30')),
                DropdownMenuItem(value: 26, child: Text('Pay ÷ 26')),
              ],
              onChanged: (v) => set(() => _days = v!),
            ),
        ]),
        for (final p in _parts) ...[
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(flex: 3, child: TextField(controller: p.name, onChanged: typed, decoration: const InputDecoration(labelText: 'Allowance'))),
              const SizedBox(width: 8),
              Expanded(flex: 2, child: AmountField(p.amount, 'Amount', onChanged: typed)),
              const SizedBox(width: 4),
              Tooltip(
                message: 'Counts as wages for PF and ESI, like dearness allowance',
                child: Checkbox(value: p.isWage.value, onChanged: (v) => set(() => p.isWage.value = v!)),
              ),
              IconButton(tooltip: 'Remove', onPressed: () => set(() => _parts.remove(p)), icon: const Icon(LucideIcons.x, size: 16)),
            ],
          ),
        ],
        if (_parts.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text('Tick what counts as wages for PF and ESI. Dearness allowance does; rent and travel do not.', style: Theme.of(context).textTheme.bodySmall),
          ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(onPressed: () => set(_addPart), icon: const Icon(LucideIcons.plus, size: 15), label: const Text('Add an allowance')),
        ),
        toggle('PF', 'Provident fund from both sides', _pf, (v) => _pf = v),
        if (_pf) ...[
          toggle('Also above the ceiling', 'PF on the whole wages, not only up to the ceiling of the law', _pfAll, (v) => _pfAll = v),
          toggle('Pension scheme', 'Off for people over 58 or not in the scheme', _pension, (v) => _pension = v),
        ],
        toggle('ESI', 'For wages up to ${esiCeiling.format()} a month', _esi, (v) => _esi = v),
        if (_esi && !_daily && plan.basic > esiCeiling)
          SheetNote('The basic pay is above ${esiCeiling.format()}. ESI then ends with the running half year, on 31 March or 30 September.', warning: true, icon: LucideIcons.triangleAlert),
        const SizedBox(height: 8),
        FieldRow(minWidth: 200, children: [
          AmountField(_c('pt'), 'Professional tax a month', helper: 'Each state has its own', onChanged: typed),
          if (_pf) field('pfNo', 'UAN or PF number'),
          if (_esi) field('esiNo', 'ESI number'),
          field('payTo', 'UPI ID or bank account'),
        ]),
        const SizedBox(height: 10),
        field('note', 'Note', caps: TextCapitalization.sentences),
        if (payChanged) ...[
          const SizedBox(height: 14),
          DropdownButtonFormField<DateTime>(
            initialValue: _from,
            decoration: const InputDecoration(labelText: 'The new pay counts from', helperText: 'Payslips that are made already stay as they are.'),
            items: [for (final m in months) DropdownMenuItem(value: m, child: Text(DateHelpers.monthYear.format(m)))],
            onChanged: (v) => set(() => _from = v!),
          ),
        ],
      ],
    );
  }
}

/// Chooses a month with the arrows.
class MonthBar extends StatelessWidget {
  final DateTime month;
  final ValueChanged<DateTime> onChanged;
  const MonthBar({super.key, required this.month, required this.onChanged});

  @override
  Widget build(BuildContext context) => Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          IconButton(tooltip: 'Month before', onPressed: () => onChanged(DateTime(month.year, month.month - 1)), icon: const Icon(LucideIcons.chevronLeft, size: 18)),
          SizedBox(
            width: 130,
            child: Text(DateHelpers.monthYear.format(month), textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleMedium),
          ),
          IconButton(tooltip: 'Month after', onPressed: () => onChanged(DateTime(month.year, month.month + 1)), icon: const Icon(LucideIcons.chevronRight, size: 18)),
        ],
      );
}

/// All payslips of a month: look at them, add a bonus or a deduction, and make them in one go.
class PayMonthScreen extends StatefulWidget {
  const PayMonthScreen({super.key});

  @override
  State<PayMonthScreen> createState() => _PayMonthScreenState();
}

class _PayMonthScreenState extends State<PayMonthScreen> {
  // Before the 20th people make the payslips of the month before.
  DateTime _month = DateTime.now().day < 20 ? DateTime(DateTime.now().year, DateTime.now().month - 1) : DateTime(DateTime.now().year, DateTime.now().month);
  final Map<String, SlipExtras> _extras = {};
  final Set<String> _notNow = {};
  bool _saving = false;

  static ReportTable register(DateTime month, List<Payslip> slips) {
    Money sum(Money Function(Payslip) f) => slips.fold(Money.zero, (t, s) => t + f(s));
    final of = <(String, Money Function(Payslip))>[
      ('Earned', (s) => s.gross), ('PF', (s) => s.of('pf')), ('ESI', (s) => s.of('esi')), ('Professional tax', (s) => s.of('pt')),
      ('TDS', (s) => s.of('tds')), ('Other', (s) => s.of('')), ('To pay', (s) => s.net), ('PF and ESI you pay', (s) => s.employerShare), ('Costs you', (s) => s.cost), //
    ];
    return ReportTable(
      title: 'Payslips of ${DateHelpers.monthYear.format(month)}',
      columns: [
        const ReportColumn('Name', flex: 1.6), const ReportColumn('Days paid'), //
        for (final (name, _) in of) ReportColumn(name, kind: ColumnKind.money),
      ],
      rows: [for (final s in slips) [s.staffName, Payslip.days(s.paidHalves), for (final (_, f) in of) f(s)]],
      totals: [null, null, for (final (_, f) in of) sum(f)],
    );
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final c = context.colors;
    final made = ctrl.payslips(month: _month);
    final future = _month.isAfter(DateTime.now());
    final people = future
        ? const <Staff>[]
        : [for (final s in ctrl.staff) if (s.worksIn(_month) && !made.any((p) => p.staffId == s.id)) s];
    final drafts = [for (final s in people) ctrl.draftPayslip(s.id, _month, extras: _extras[s.id] ?? const SlipExtras())!];
    final chosen = [for (final d in drafts) if (!_notNow.contains(d.staffId) && d.gross.isPositive) d];
    final total = chosen.fold(Money.zero, (t, d) => t + d.net);
    String about(Payslip p) => [
          '${Payslip.days(p.paidHalves)} days',
          'earned ${ctrl.formatMoney(p.gross)}',
          if (!p.deductions.isZero) 'kept back ${ctrl.formatMoney(p.deductions)}',
          if (p.notMarked > 0) '${p.notMarked} days not marked',
        ].join(' · ');

    Future<void> make() async {
      setState(() => _saving = true);
      await runWithFeedback(
        context,
        () => ctrl.makePayslips({for (final d in chosen) d.staffId: _extras[d.staffId] ?? const SlipExtras()}, _month),
        success: chosen.length == 1 ? '1 payslip made.' : '${chosen.length} payslips made.',
      );
      if (mounted) setState(() => _saving = false);
    }

    return PageFrame(
      title: 'Payslips',
      actions: [if (made.isNotEmpty) ReportExportButton(register(_month, made))],
      bottom: chosen.isEmpty || !ctrl.canCreate
          ? null
          : FilledButton(
              onPressed: _saving ? null : make,
              child: Text(_saving ? 'Saving…' : 'Make ${chosen.length} ${chosen.length == 1 ? 'payslip' : 'payslips'}, ${ctrl.formatMoney(total)} to pay'),
            ),
      children: [
        MonthBar(month: _month, onChanged: (m) => setState(() => _month = m)),
        const SizedBox(height: 10),
        if (people.isEmpty && made.isEmpty)
          EmptyStateView(
            icon: LucideIcons.receiptIndianRupee,
            title: future ? 'This month has not begun yet' : 'Nobody worked in this month',
            description: 'Choose another month, or add people under "Staff and pay".',
          ),
        if (drafts.isNotEmpty)
          SmrtSurface(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              children: [
                for (final d in drafts)
                  ListTile(
                    leading: Checkbox(
                      value: !_notNow.contains(d.staffId) && d.gross.isPositive,
                      onChanged: d.gross.isPositive ? (v) => setState(() => v! ? _notNow.remove(d.staffId) : _notNow.add(d.staffId)) : null,
                    ),
                    title: Text(d.staffName),
                    subtitle: Text(about(d)),
                    trailing: Text(ctrl.formatMoney(d.net), style: SmrtTheme.numeric(size: 14)),
                    onTap: () async {
                      final x = await showSmrtSheet<SlipExtras>(context: context, builder: (_) => _ExtrasSheet(d, _month, _extras[d.staffId]));
                      if (x != null && mounted) setState(() => _extras[d.staffId] = x);
                    },
                  ),
              ],
            ),
          ),
        if (drafts.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text('Tap a name to add a bonus, a deduction or income tax.', style: Theme.of(context).textTheme.bodySmall),
          ),
        if (made.isNotEmpty) ...[
          const SizedBox(height: 16),
          const SectionHeader(title: 'Made'),
          const SizedBox(height: 8),
          SmrtSurface(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              children: [
                for (final p in made)
                  ListTile(
                    leading: Icon(LucideIcons.check, size: 18, color: c.credit),
                    title: Text(p.staffName),
                    subtitle: Text(about(p)),
                    trailing: Text(ctrl.formatMoney(p.net), style: SmrtTheme.numeric(size: 14)),
                    onTap: () => openPage<void>(context, PayslipScreen(p)),
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _ExtrasSheet extends StatefulWidget {
  final Payslip draft;
  final DateTime month;
  final SlipExtras? extras;
  const _ExtrasSheet(this.draft, this.month, this.extras);

  @override
  State<_ExtrasSheet> createState() => _ExtrasSheetState();
}

class _ExtrasSheetState extends State<_ExtrasSheet> {
  static String _text(Money? m) => m == null || m.isZero ? '' : m.toInputString();
  late final _bonus = TextEditingController(text: _text(widget.extras?.bonus));
  late final _other = TextEditingController(text: _text(widget.extras?.otherDeduction));
  late final _why = TextEditingController(text: widget.extras?.deductionNote ?? '');
  late final _tds = TextEditingController(text: _text(widget.extras?.tds));

  @override
  void dispose() {
    for (final c in [_bonus, _other, _why, _tds]) {
      c.dispose();
    }
    super.dispose();
  }

  SlipExtras get _extras =>
      SlipExtras(bonus: moneyIn(_bonus), otherDeduction: moneyIn(_other), deductionNote: _why.text, tds: moneyIn(_tds));

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final slip = ctrl.draftPayslip(widget.draft.staffId, widget.month, extras: _extras) ?? widget.draft;
    void typed(String _) => setState(() {});
    return SheetBody(
      title: slip.staffName,
      subtitle: DateHelpers.monthYear.format(widget.month),
      children: [
        FieldRow(minWidth: 170, children: [
          AmountField(_bonus, 'Bonus', onChanged: typed),
          AmountField(_tds, 'Income tax (TDS)', onChanged: typed),
          AmountField(_other, 'Other deduction', onChanged: typed),
          TextField(controller: _why, onChanged: typed, decoration: const InputDecoration(labelText: 'What for')),
        ]),
        const SizedBox(height: 14),
        SlipLines(slip),
        const SizedBox(height: 14),
        SizedBox(
          width: double.infinity,
          child: FilledButton(onPressed: slip.net.isNegative ? null : () => Navigator.of(context).pop(_extras), child: const Text('Done')),
        ),
      ],
    );
  }
}

class SlipLines extends StatelessWidget {
  final Payslip slip;
  const SlipLines(this.slip, {super.key});

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    return Column(
      children: [
        for (final l in slip.earned) AmountRow(l.name, ctrl.formatMoney(l.amount)),
        for (final l in slip.kept) AmountRow(l.name, '− ${ctrl.formatMoney(l.amount)}'),
        const Divider(),
        AmountRow('To pay', ctrl.formatMoney(slip.net), strong: true),
        if (slip.employer.isNotEmpty) ...[
          const SizedBox(height: 8),
          for (final l in slip.employer) AmountRow('${l.name}, paid by you', ctrl.formatMoney(l.amount)),
          AmountRow('Costs you in all', ctrl.formatMoney(slip.cost)),
        ],
      ],
    );
  }
}

/// A payslip that is made: print it, send it, or take it back.
class PayslipScreen extends StatelessWidget {
  final Payslip slip;
  const PayslipScreen(this.slip, {super.key});

  static ReportTable paper(Payslip p, Staff? s) => ReportTable(
        title: 'Payslip ${DateHelpers.monthYear.format(monthOf(p.month))}',
        about: [
          p.staffName,
          if (s != null && s.job.isNotEmpty) s.job,
          'Days paid: ${Payslip.days(p.paidHalves)}',
          if (p.absentHalves > 0) 'Days away: ${Payslip.days(p.absentHalves)}',
          if (s != null && s.pfNo.isNotEmpty) 'UAN or PF: ${s.pfNo}',
          if (s != null && s.esiNo.isNotEmpty) 'ESI: ${s.esiNo}',
          if (s != null && s.payTo.isNotEmpty) 'Paid to: ${s.payTo}',
        ].join(' · '),
        columns: const [ReportColumn('', flex: 2), ReportColumn('Amount', kind: ColumnKind.money)],
        rows: [
          for (final l in p.earned) [l.name, l.amount],
          ['Earned', p.gross],
          for (final l in p.kept) [l.name, l.amount],
          if (p.kept.isNotEmpty) ['Kept back', p.deductions],
          ['To pay', p.net],
          for (final l in p.employer) ['${l.name}, paid by the employer', l.amount],
        ],
        bold: {p.earned.length, if (p.kept.isNotEmpty) p.earned.length + 1 + p.kept.length, p.earned.length + 1 + p.kept.length + (p.kept.isEmpty ? 0 : 1)},
      );

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final s = [...ctrl.staff, ...ctrl.archivedStaff].where((x) => x.id == slip.staffId).firstOrNull;
    return PageFrame(
      title: slip.staffName,
      subtitle: 'Payslip of ${DateHelpers.monthYear.format(monthOf(slip.month))}',
      actions: [
        ReportExportButton(paper(slip, s)),
        if (ctrl.canDelete)
          IconButton(
            tooltip: 'Take back',
            onPressed: () async {
              final yes = await confirmAction(context,
                  title: 'Take this payslip back?', message: 'Its entry goes to the Recycle Bin, and you can make the payslip again. Payments stay.', action: 'Take back', danger: true);
              if (yes && context.mounted && await runWithFeedback(context, () => ctrl.takeBackPayslip(slip.id), success: 'Payslip taken back.') && context.mounted) {
                Navigator.of(context).pop();
              }
            },
            icon: const Icon(LucideIcons.undo2, size: 18),
          ),
      ],
      children: [
        SmrtSurface(
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              AmountRow('Days paid', Payslip.days(slip.paidHalves)),
              if (slip.absentHalves > 0) AmountRow('Days away', Payslip.days(slip.absentHalves)),
              if (slip.overtimeMinutes > 0) AmountRow('Overtime', AttendanceScreen.hours(slip.overtimeMinutes)),
              const Divider(),
              SlipLines(slip),
            ],
          ),
        ),
      ],
    );
  }
}

/// The rates of the law and from when they hold. New ones can be typed in when the law changes.
class PayRatesScreen extends StatefulWidget {
  const PayRatesScreen({super.key});

  @override
  State<PayRatesScreen> createState() => _PayRatesScreenState();
}

class _PayRatesScreenState extends State<PayRatesScreen> {
  final Map<String, TextEditingController> _t = {};
  DateTime _from = DateTime(DateTime.now().year, DateTime.now().month + 1);
  bool _started = false;

  @override
  void dispose() {
    for (final c in _t.values) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final now = Payroll.ratesOn(ctrl.payRates, DateTime.now());
    if (!_started) {
      _started = true;
      for (final (k, v) in [
        ('pf', now.pf.format(showPercentSign: false)), ('pension', now.pension.format(showPercentSign: false)), ('pfCeiling', now.pfCeiling.toInputString()),
        ('pfCharges', now.pfCharges.format(showPercentSign: false)), ('esiStaff', now.esiStaff.format(showPercentSign: false)),
        ('esiEmployer', now.esiEmployer.format(showPercentSign: false)), ('esiCeiling', now.esiCeiling.toInputString()), ('esiFreeDaily', now.esiFreeDaily.toInputString()), //
      ]) {
        _t[k] = TextEditingController(text: v);
      }
    }
    RateBps rate(String k) => RateBps.tryParse(_t[k]!.text) ?? RateBps.zero;
    void typed(String _) => setState(() {});
    Widget percent(String k, String label) => NumberField(_t[k]!, label, suffix: '%', onChanged: typed);
    return PageFrame(
      title: 'PF and ESI rates',
      bottom: FilledButton(
        onPressed: () => runWithFeedback(
          context,
          () => ctrl.savePayRates(PayRates(
            from: _from, pf: rate('pf'), pension: rate('pension'), pfCeiling: moneyIn(_t['pfCeiling']!), pfCharges: rate('pfCharges'),
            esiStaff: rate('esiStaff'), esiEmployer: rate('esiEmployer'), esiCeiling: moneyIn(_t['esiCeiling']!), esiFreeDaily: moneyIn(_t['esiFreeDaily']!), //
          )),
          success: 'These rates count from ${DateHelpers.shortDate.format(_from)}.',
        ),
        child: const Text('Save'),
      ),
      children: [
        for (final r in ctrl.payRates.reversed)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text('From ${DateHelpers.shortDate.format(r.from)}${r.from == now.from ? ', in use now' : ''}'),
            subtitle: Text(
              'PF ${r.pf.format()} up to ${r.pfCeiling.format()}, of it ${r.pension.format()} pension, charges ${r.pfCharges.format()}. '
              'ESI ${r.esiStaff.format()} and ${r.esiEmployer.format()} up to ${r.esiCeiling.format()}.',
            ),
          ),
        const SizedBox(height: 14),
        const SectionHeader(title: 'When the law changes'),
        const SizedBox(height: 10),
        FieldRow(minWidth: 200, children: [
          DateButton(label: 'From', date: _from, onPicked: (d) => setState(() => _from = d)),
          percent('pf', 'PF from each side'),
          percent('pension', 'Of it to the pension scheme'),
          AmountField(_t['pfCeiling']!, 'PF ceiling a month', onChanged: typed),
          percent('pfCharges', 'PF insurance and charges'),
          percent('esiStaff', 'ESI from the person'),
          percent('esiEmployer', 'ESI from you'),
          AmountField(_t['esiCeiling']!, 'ESI ceiling a month', onChanged: typed),
          AmountField(_t['esiFreeDaily']!, 'No ESI from the person up to, a day', onChanged: typed),
        ]),
        const SizedBox(height: 12),
        const SheetNote('Looked up in December 2026. The PF ceiling is 25,000 since 17 September 2026. The smallest PF charge for a whole business is not worked out here: check the challan.'),
      ],
    );
  }
}
