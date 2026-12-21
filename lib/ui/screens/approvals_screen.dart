import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/models/books.dart';
import '../../core/models/money.dart';
import '../../core/state/ledger_controller.dart';
import '../../core/utils/date_helpers.dart';
import '../sheets/entry_detail_sheet.dart';
import '../theme/app_theme.dart';
import '../widgets/attachments.dart';
import '../widgets/common_widgets.dart';
import '../widgets/form_fields.dart';
import '../widgets/page_frame.dart';
import '../widgets/sheet_parts.dart';

/// Expenses that wait for a yes, and what became of the others.
class ApprovalsScreen extends StatelessWidget {
  const ApprovalsScreen({super.key});

  Future<void> _answer(BuildContext context, PendingExpense p, {required bool approve}) async {
    final ctrl = LedgerScope.of(context);
    if (approve) {
      await runWithFeedback(context, () => ctrl.answerExpense(p.id, approve: true),
          success: '${ctrl.formatMoney(p.amount)} is in the books.');
      return;
    }
    final why = await askForText(context, title: 'Say no to ${ctrl.formatMoney(p.amount)}?', label: 'Why', action: 'Say no');
    if (why == null || !context.mounted) return;
    await runWithFeedback(context, () => ctrl.answerExpense(p.id, approve: false, answer: why), success: 'Not booked.');
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final c = context.colors;
    final all = ctrl.pendingExpenses(onlyWaiting: false);
    final waiting = [for (final p in all) if (p.isWaiting) p];
    final done = [for (final p in all) if (!p.isWaiting) p];
    final limit = ctrl.askAbove;

    Widget card(PendingExpense p) => Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: SmrtSurface(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(ctrl.formatMoney(p.amount), style: SmrtTheme.numeric(size: 18, color: c.inkPrimary)),
                    ),
                    if (!p.isWaiting)
                      StatusTag(
                        label: p.status == 'approved' ? 'Booked' : 'No',
                        fg: p.status == 'approved' ? c.credit : c.debit,
                        bg: p.status == 'approved' ? c.creditSoft : c.debitSoft,
                      ),
                  ],
                ),
                const SizedBox(height: 4),
                Text([p.category, p.narration].where((t) => t.isNotEmpty).join(' · ')),
                Text(
                  [
                    '${p.askedBy}, for ${DateHelpers.shortDate.format(p.day)}',
                    p.mode.label,
                    if (!p.isWaiting) 'answered by ${p.answeredBy}',
                    if (p.answer.isNotEmpty) p.answer,
                  ].join(' · '),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                if (p.isWaiting && p.photoCount > 0)
                  for (final f in ctrl.pendingAttachments(p.id))
                    AttachmentTile(fileName: f.fileName, type: f.type, bytes: f.bytes),
                if (p.isWaiting && ctrl.canApprove) ...[
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () => _answer(context, p, approve: false),
                          child: const Text('Say no'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: FilledButton(
                          onPressed: () => _answer(context, p, approve: true),
                          child: const Text('Approve'),
                        ),
                      ),
                    ],
                  ),
                ],
                if (p.voucherId != null)
                  if (ctrl.getEntryById(p.voucherId!) case final entry?)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton(
                        onPressed: () => openEntry(context, entry),
                        child: Text('Open ${entry.voucherNo}'),
                      ),
                    ),
              ],
            ),
          ),
        );

    return PageFrame(
      title: 'Approvals',
      children: [
        if (ctrl.canManageSettings) ...[
          SmrtSurface(
            padding: const EdgeInsets.fromLTRB(14, 6, 14, 6),
            child: Row(
              children: [
                Expanded(
                  child: Text(limit == null
                      ? 'Staff can enter every expense themselves.'
                      : limit.isZero
                          ? 'Staff ask before every expense.'
                          : 'Staff ask before an expense above ${ctrl.formatMoney(limit)}.'),
                ),
                TextButton(
                  onPressed: () => showSmrtSheet<void>(context: context, builder: (_) => const _AskAboveSheet()),
                  child: const Text('Change'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
        ],
        if (waiting.isEmpty)
          EmptyStateView(
            icon: LucideIcons.badgeCheck,
            title: 'Nothing is waiting',
            description: ctrl.canApprove
                ? 'Expenses that staff ask for appear here with their photos. They are in the books only after a yes.'
                : 'What you ask for appears here until somebody says yes.',
          )
        else
          for (final p in waiting) card(p),
        if (done.isNotEmpty) ...[
          const SizedBox(height: 8),
          const SectionHeader(title: 'Answered'),
          const SizedBox(height: 10),
          for (final p in done.take(50)) card(p),
        ],
      ],
    );
  }
}

class _AskAboveSheet extends StatefulWidget {
  const _AskAboveSheet();

  @override
  State<_AskAboveSheet> createState() => _AskAboveSheetState();
}

class _AskAboveSheetState extends State<_AskAboveSheet> {
  bool? _on;
  final _limit = TextEditingController();

  @override
  void dispose() {
    _limit.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    if (_on == null) {
      _on = ctrl.askAbove != null;
      _limit.text = (ctrl.askAbove ?? Money.zero).toInputString();
    }
    return SheetBody(
      title: 'Who asks first?',
      subtitle: 'Owners, and people who may approve expenses, never have to ask.',
      children: [
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          value: _on!,
          onChanged: (v) => setState(() => _on = v),
          title: const Text('Staff ask before they enter an expense'),
        ),
        if (_on!) AmountField(_limit, 'Above', helper: 'With 0 they ask every time.'),
        const SizedBox(height: 16),
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            onPressed: () async {
              final ok = await runWithFeedback(
                context,
                () => ctrl.setAskAbove(_on! ? moneyIn(_limit) : null),
                success: 'Saved.',
              );
              if (ok && context.mounted) Navigator.of(context).pop();
            },
            child: const Text('Save'),
          ),
        ),
      ],
    );
  }
}
