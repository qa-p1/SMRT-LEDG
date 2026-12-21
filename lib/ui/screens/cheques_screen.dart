import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/constants/accounting_constants.dart';
import '../../core/models/money.dart';
import '../../core/models/payments.dart';
import '../../core/state/ledger_controller.dart';
import '../../core/utils/date_helpers.dart';
import '../sheets/payment_sheet.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';
import '../widgets/page_frame.dart';
import '../widgets/sheet_parts.dart';

/// Cheques received and given: which to deposit today, which are at the bank, which came back.
class ChequesScreen extends StatefulWidget {
  const ChequesScreen({super.key});

  @override
  State<ChequesScreen> createState() => _ChequesScreenState();
}

class _ChequesScreenState extends State<ChequesScreen> {
  bool _received = true;

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final c = context.colors;
    final all = ctrl.getCheques().where((q) => q.isReceived == _received).toList();
    final today = DateTime.now();
    bool ready(Cheque q) => q.status == ChequeStatus.inHand && !q.chequeDate.isAfter(today);
    final groups = <(String, List<Cheque>)>[
      (_received ? 'Deposit now' : 'Can be presented now', all.where(ready).toList()),
      ('For a later day', all.where((q) => q.status == ChequeStatus.inHand && !ready(q)).toList()),
      ('At the bank', all.where((q) => q.status == ChequeStatus.deposited).toList()),
      (
        'Done',
        all
            .where((q) => const {ChequeStatus.cleared, ChequeStatus.returned, ChequeStatus.cancelled}.contains(q.status))
            .take(100)
            .toList(),
      ),
    ];

    return PageFrame(
      title: 'Cheques',
      actions: [
        if (ctrl.canCreate)
          TextButton.icon(
            onPressed: () => showSmrtSheet<void>(
              context: context,
              builder: (_) => PaymentSheet(received: _received, mode: PaymentMode.cheque),
            ),
            icon: const Icon(LucideIcons.plus, size: 16),
            label: const Text('Add'),
          ),
      ],
      children: [
        SegmentedButton<bool>(
          showSelectedIcon: false,
          segments: const [
            ButtonSegment(value: true, label: Text('Received')),
            ButtonSegment(value: false, label: Text('Given')),
          ],
          selected: {_received},
          onSelectionChanged: (s) => setState(() => _received = s.first),
        ),
        const SizedBox(height: 14),
        if (all.isEmpty)
          EmptyStateView(
            icon: LucideIcons.landmark,
            title: _received ? 'No cheques received' : 'No cheques given',
            description: 'Cheques for a later day wait here and count as paid once they are deposited.',
          ),
        for (final (title, list) in groups)
          if (list.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(2, 8, 2, 6),
              child: Row(
                children: [
                  Expanded(child: Text(title, style: Theme.of(context).textTheme.titleSmall)),
                  if (title != 'Done')
                    Text(
                      ctrl.formatMoney(list.fold(Money.zero, (t, q) => t + q.amount)),
                      style: SmrtTheme.numeric(size: 13, color: c.inkSecondary),
                    ),
                ],
              ),
            ),
            SmrtSurface(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(
                children: [
                  for (final q in list)
                    ListTile(
                      contentPadding: const EdgeInsets.symmetric(horizontal: 14),
                      title: Text(q.partyName, maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: Text(
                        [
                          DateHelpers.shortDate.format(q.chequeDate),
                          if (q.chequeNo.isNotEmpty) 'no. ${q.chequeNo}',
                          if (q.bankName.isNotEmpty) q.bankName,
                        ].join(' · '),
                      ),
                      trailing: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text(ctrl.formatMoney(q.amount), style: SmrtTheme.numeric(size: 14)),
                          const SizedBox(height: 3),
                          StatusTag(
                            label: q.statusLabel,
                            fg: switch (q.status) {
                              ChequeStatus.cleared => c.credit,
                              ChequeStatus.returned => c.debit,
                              ChequeStatus.deposited => c.brass,
                              _ => c.inkSecondary,
                            },
                            bg: switch (q.status) {
                              ChequeStatus.cleared => c.creditSoft,
                              ChequeStatus.returned => c.debitSoft,
                              ChequeStatus.deposited => c.brassSoft,
                              _ => c.surfaceSubtle,
                            },
                          ),
                        ],
                      ),
                      onTap: () => showSmrtSheet<void>(context: context, builder: (_) => ChequeSheet(cheque: q)),
                    ),
                ],
              ),
            ),
          ],
      ],
    );
  }
}

/// One cheque and what can happen to it next.
class ChequeSheet extends StatefulWidget {
  final Cheque cheque;
  const ChequeSheet({super.key, required this.cheque});

  @override
  State<ChequeSheet> createState() => _ChequeSheetState();
}

class _ChequeSheetState extends State<ChequeSheet> {
  final _reason = TextEditingController();
  final _bankCharge = TextEditingController();
  final _partyCharge = TextEditingController();
  DateTime _date = DateTime.now();
  String? _accountId;
  bool _returning = false;
  bool _busy = false;

  @override
  void dispose() {
    _reason.dispose();
    _bankCharge.dispose();
    _partyCharge.dispose();
    super.dispose();
  }

  Future<void> _do(Future<void> Function() action, String success) async {
    setState(() => _busy = true);
    final ok = await runWithFeedback(context, action, success: success);
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final c = context.colors;
    final q = widget.cheque;
    final symbol = '${ctrl.profile.currencySymbol} ';
    const decimal = TextInputType.numberWithOptions(decimal: true);
    final inHand = q.status == ChequeStatus.inHand;
    final atBank = q.status == ChequeStatus.deposited;
    final canReturn = atBank || q.status == ChequeStatus.cleared;
    final banks = ctrl.accounts.where((a) => a.accountType == AccountType.bank).toList();
    final account = _accountId ??
        (ctrl.accounts.any((a) => a.id == q.accountId) ? q.accountId : null) ??
        banks.firstOrNull?.id;
    Money read(TextEditingController t) => Money.tryParse(t.text.trim()) ?? Money.zero;

    return SheetBody(
      title: '${ctrl.formatMoney(q.amount)} ${q.isReceived ? 'from' : 'to'} ${q.partyName}',
      subtitle: [
        'Cheque${q.chequeNo.isEmpty ? '' : ' ${q.chequeNo}'}',
        if (q.bankName.isNotEmpty) q.bankName,
        'dated ${DateHelpers.shortDate.format(q.chequeDate)}',
        q.statusLabel.toLowerCase(),
      ].join(' · '),
      children: [
        if (q.note.isNotEmpty) ...[SheetNote(q.note), const SizedBox(height: 10)],
        if (q.status == ChequeStatus.returned || q.status == ChequeStatus.cancelled)
          SheetNote(
            q.status == ChequeStatus.returned
                ? 'It came back on ${DateHelpers.shortDate.format(q.statusDate)}, so the amount is owed again.'
                : 'Cancelled on ${DateHelpers.shortDate.format(q.statusDate)}. It never counted as paid.',
          )
        else ...[
          DateButton(
            label: _returning ? 'Came back on' : (inHand ? (q.isReceived ? 'Deposited on' : 'Presented on') : 'Cleared on'),
            date: _date,
            onPicked: (v) => setState(() => _date = v),
          ),
          const SizedBox(height: 10),
          if (inHand) ...[
            DropdownButtonFormField<String>(
              initialValue: account,
              isExpanded: true,
              decoration: InputDecoration(labelText: q.isReceived ? 'Into which account' : 'From which account'),
              items: [
                for (final a in ctrl.accounts)
                  DropdownMenuItem(value: a.id, child: Text(a.name, overflow: TextOverflow.ellipsis)),
              ],
              onChanged: (v) => setState(() => _accountId = v),
            ),
            const SizedBox(height: 12),
            if (ctrl.canCreate)
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: _busy
                      ? null
                      : () => _do(
                            () => ctrl.depositCheque(q, date: _date, accountId: account),
                            'It counts as paid from now on.',
                          ),
                  child: Text(q.isReceived ? 'Deposited' : 'Presented'),
                ),
              ),
            if (ctrl.canEdit)
              SizedBox(
                width: double.infinity,
                child: TextButton(
                  onPressed: _busy ? null : () => _do(() => ctrl.cancelCheque(q), 'Cheque cancelled.'),
                  child: Text('Given back or torn up', style: TextStyle(color: c.debit)),
                ),
              ),
          ],
          if (atBank && !_returning && ctrl.canEdit)
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: _busy ? null : () => _do(() => ctrl.clearCheque(q, date: _date), 'Cheque cleared.'),
                child: const Text('Cleared'),
              ),
            ),
          if (_returning) ...[
            TextField(
              controller: _reason,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(labelText: 'Reason', hintText: 'Not enough money in the account'),
            ),
            const SizedBox(height: 10),
            FieldRow(
              children: [
                TextField(
                  controller: _bankCharge,
                  keyboardType: decimal,
                  decoration: InputDecoration(labelText: 'Your bank charged', prefixText: symbol),
                ),
                if (q.isReceived)
                  TextField(
                    controller: _partyCharge,
                    keyboardType: decimal,
                    decoration: InputDecoration(labelText: 'Charge the customer', prefixText: symbol),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            const SheetNote('The payment is undone, and the bills it had paid are unpaid again.'),
          ],
          if (canReturn && ctrl.canEdit) ...[
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: _returning
                  ? FilledButton(
                      style: FilledButton.styleFrom(backgroundColor: c.debit),
                      onPressed: _busy
                          ? null
                          : () => _do(
                                () => ctrl.returnCheque(
                                  q,
                                  date: _date,
                                  reason: _reason.text,
                                  bankCharge: read(_bankCharge),
                                  partyCharge: read(_partyCharge),
                                ),
                                'The cheque is marked as returned.',
                              ),
                      child: const Text('It came back'),
                    )
                  : OutlinedButton(
                      onPressed: () => setState(() => _returning = true),
                      child: const Text('It came back (bounced)'),
                    ),
            ),
          ],
        ],
      ],
    );
  }
}
