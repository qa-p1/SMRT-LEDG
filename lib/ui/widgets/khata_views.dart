import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/models/ledger_entry.dart';
import '../../core/models/money.dart';
import '../../core/state/ledger_controller.dart';
import '../../core/utils/date_helpers.dart';
import '../sheets/entry_detail_sheet.dart';
import '../theme/app_theme.dart';
import 'common_widgets.dart';

/// The entries of one party, as a timeline (what you gave on the right, what you got on the left)
/// or as a table with a running balance.
class KhataView extends StatelessWidget {
  /// Newest first.
  final List<RunningLedgerRow> rows;
  final Money? opening;
  final DateTime? openingDate;

  const KhataView({super.key, required this.rows, this.opening, this.openingDate});

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final table = ctrl.khataAsTable;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 8, 0),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '${rows.length} ${rows.length == 1 ? 'entry' : 'entries'}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
              IconButton(
                tooltip: table ? 'Show as timeline' : 'Show as table',
                visualDensity: VisualDensity.compact,
                onPressed: () => ctrl.setKhataAsTable(!table),
                icon: Icon(
                  table ? LucideIcons.messagesSquare : LucideIcons.table,
                  size: 17,
                  color: context.colors.inkSecondary,
                ),
              ),
            ],
          ),
        ),
        Expanded(child: table ? _table(context, ctrl) : _timeline(context, ctrl)),
      ],
    );
  }

  static void _open(BuildContext context, LedgerEntry e) => showSmrtSheet<void>(
        context: context,
        builder: (_) => EntryDetailSheet(entry: e),
      );

  static String _what(LedgerEntry e) {
    if (e.narration.isNotEmpty) return e.narration;
    final qty = e.quantity;
    if (qty != null) return '${qty.format()} ${e.unit}'.trim();
    return e.voucherType.label;
  }

  Widget _timeline(BuildContext context, LedgerController ctrl) {
    final c = context.colors;
    final count = rows.length + (opening == null ? 0 : 1);
    // Newest at the bottom, next to the buttons that add one, like a chat.
    return ListView.builder(
      reverse: true,
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 12),
      itemCount: count,
      itemBuilder: (context, i) {
        if (i == rows.length) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: StatusTag(
                label: 'Old balance ${ctrl.formatBalance(opening!.abs())}'
                    '${opening!.isNegative ? ' you owed' : ' they owed'}'
                    '${openingDate == null ? '' : ' · ${DateHelpers.shortDate.format(openingDate!)}'}',
                fg: c.inkSecondary,
                bg: c.surfaceSubtle,
              ),
            ),
          );
        }
        final row = rows[i];
        final older = i + 1 < rows.length ? rows[i + 1].entry.entryDate : null;
        final newDay = older == null || !DateHelpers.isSameDay(older, row.entry.entryDate);
        return Column(
          children: [
            if (newDay)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  DateHelpers.relativeLabel(row.entry.entryDate),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            _bubble(context, ctrl, row),
          ],
        );
      },
    );
  }

  Widget _bubble(BuildContext context, LedgerController ctrl, RunningLedgerRow row) {
    final c = context.colors;
    final e = row.entry;
    final gave = e.isDebit;
    final color = gave ? c.debit : c.credit;
    final balance = row.runningBalance;
    final due = e.dueDate;
    return Align(
      alignment: gave ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 330),
        child: FractionallySizedBox(
          widthFactor: 0.82,
          alignment: gave ? Alignment.centerRight : Alignment.centerLeft,
          child: Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: SmrtSurface(
              onTap: () => _open(context, e),
              padding: const EdgeInsets.fromLTRB(13, 10, 13, 9),
              borderRadius: BorderRadius.only(
                topLeft: const Radius.circular(14),
                topRight: const Radius.circular(14),
                bottomLeft: Radius.circular(gave ? 14 : 4),
                bottomRight: Radius.circular(gave ? 4 : 14),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        gave ? LucideIcons.arrowUpRight : LucideIcons.arrowDownLeft,
                        size: 15,
                        color: color,
                      ),
                      const SizedBox(width: 5),
                      Flexible(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            ctrl.formatMoney(gave ? e.debitAmount : e.creditAmount),
                            style: SmrtTheme.numeric(size: 17, color: color),
                          ),
                        ),
                      ),
                      if (e.attachmentCount > 0) ...[
                        const SizedBox(width: 8),
                        Icon(LucideIcons.paperclip, size: 13, color: c.inkMuted),
                      ],
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    _what(e),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 3),
                  Text(
                    [
                      gave ? 'You gave' : 'You got',
                      e.paymentMode.label,
                      if (due != null) 'due ${DateHelpers.compactDate.format(due)}',
                      if (e.version > 1) 'edited',
                    ].join(' · '),
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(fontSize: 11),
                  ),
                  if (ctrl.canViewBalances)
                    Text(
                      balance.isZero
                          ? 'Settled'
                          : 'Balance ${ctrl.formatBalance(balance.abs())}'
                              '${balance.isNegative ? ' you owe' : ''}',
                      style: SmrtTheme.numeric(
                        size: 11,
                        weight: FontWeight.w600,
                        color: c.inkSecondary,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _table(BuildContext context, LedgerController ctrl) {
    final c = context.colors;
    final showBalance = ctrl.canViewBalances;
    final head = Theme.of(context).textTheme.labelSmall;

    // Money columns shrink long amounts instead of cutting them off.
    Widget money(String text, Color color) => Expanded(
          flex: 3,
          child: Align(
            alignment: Alignment.centerRight,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(text, style: SmrtTheme.numeric(size: 12.5, color: color)),
            ),
          ),
        );
    Widget line({
      required String date,
      required String what,
      String gave = '',
      String got = '',
      String balance = '',
      VoidCallback? onTap,
      bool clip = false,
    }) =>
        InkWell(
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
            decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.border))),
            child: Row(
              children: [
                Expanded(
                  flex: 4,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(date, style: Theme.of(context).textTheme.bodySmall),
                          if (clip) ...[
                            const SizedBox(width: 4),
                            Icon(LucideIcons.paperclip, size: 11, color: c.inkMuted),
                          ],
                        ],
                      ),
                      Text(
                        what,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                money(gave, c.debit),
                const SizedBox(width: 6),
                money(got, c.credit),
                if (showBalance) ...[const SizedBox(width: 6), money(balance, c.inkPrimary)],
              ],
            ),
          ),
        );
    String side(Money m) => m.isZero
        ? '0'
        : '${ctrl.formatBalance(m.abs())}${m.isNegative ? ' Cr' : ''}';
    Widget title(String t, int flex, TextAlign align) =>
        Expanded(flex: flex, child: Text(t, style: head, textAlign: align));

    return Column(
      children: [
        Container(
          color: c.surfaceSubtle,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
          child: Row(
            children: [
              title('DATE', 4, TextAlign.left),
              const SizedBox(width: 6),
              title('GAVE', 3, TextAlign.right),
              const SizedBox(width: 6),
              title('GOT', 3, TextAlign.right),
              if (showBalance) ...[
                const SizedBox(width: 6),
                title('BALANCE', 3, TextAlign.right),
              ],
            ],
          ),
        ),
        Expanded(
          child: ListView.builder(
            itemCount: rows.length + (opening == null ? 0 : 1),
            itemBuilder: (context, i) {
              if (i == rows.length) {
                return line(
                  date: openingDate == null ? '' : DateHelpers.compactDate.format(openingDate!),
                  what: 'Old balance',
                  balance: side(opening!),
                );
              }
              final e = rows[i].entry;
              return line(
                date: e.entryDate.year == DateTime.now().year
                    ? DateHelpers.compactDate.format(e.entryDate)
                    : DateHelpers.shortDate.format(e.entryDate),
                what: _what(e),
                gave: e.isDebit ? ctrl.formatMoney(e.debitAmount) : '',
                got: e.isDebit ? '' : ctrl.formatMoney(e.creditAmount),
                balance: side(rows[i].runningBalance),
                clip: e.attachmentCount > 0,
                onTap: () => _open(context, e),
              );
            },
          ),
        ),
      ],
    );
  }
}
