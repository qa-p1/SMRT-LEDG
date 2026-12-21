import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:uuid/uuid.dart';

import '../../core/constants/accounting_constants.dart';
import '../../core/models/counter.dart';
import '../../core/models/money.dart';
import '../../core/services/bill_pdf.dart';
import '../../core/state/ledger_controller.dart';
import '../../core/utils/date_helpers.dart';
import '../screens/counter_cart.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';
import '../widgets/page_frame.dart';
import '../widgets/sheet_parts.dart';
import '../widgets/upi_qr_widget.dart';

enum _Pay {
  cash('Cash', LucideIcons.banknote),
  upi('UPI', LucideIcons.qrCode),
  card('Card', LucideIcons.creditCard),
  later('Later', LucideIcons.notebookPen),
  split('Split', LucideIcons.split);

  final String label;
  final IconData icon;
  const _Pay(this.label, this.icon);
}

/// How the customer pays. Enter saves, so a cash sale needs no mouse.
class CounterPaySheet extends StatefulWidget {
  final CounterCart cart;
  const CounterPaySheet({super.key, required this.cart});

  @override
  State<CounterPaySheet> createState() => _CounterPaySheetState();
}

class _CounterPaySheetState extends State<CounterPaySheet> {
  final _key = const Uuid().v4();
  final _given = TextEditingController();
  final _reference = TextEditingController();
  final _cash = TextEditingController();
  final _upi = TextEditingController();
  final _card = TextEditingController();
  _Pay _pay = _Pay.cash;
  bool _saving = false;

  /// After saving.
  String? _billId;
  Money _change = Money.zero;

  @override
  void dispose() {
    for (final c in [_given, _reference, _cash, _upi, _card]) {
      c.dispose();
    }
    super.dispose();
  }

  Money _read(TextEditingController c) => Money.tryParse(c.text.trim()) ?? Money.zero;

  Future<void> _save(LedgerController ctrl, Money total) async {
    if (_saving) return;
    final given = _given.text.trim().isEmpty ? total : _read(_given);
    final reference = _reference.text;
    final tenders = switch (_pay) {
      _Pay.cash => [Tender(PaymentMode.cash, total)],
      _Pay.upi => [Tender(PaymentMode.upi, total, reference: reference)],
      _Pay.card => [Tender(PaymentMode.card, total, reference: reference)],
      _Pay.later => const <Tender>[],
      _Pay.split => [
          Tender(PaymentMode.cash, _read(_cash)),
          Tender(PaymentMode.upi, _read(_upi), reference: reference),
          Tender(PaymentMode.card, _read(_card)),
        ],
    };
    if (_pay == _Pay.cash && given < total) {
      return showSmrtSnack(context, 'That is ${ctrl.formatMoney(total - given)} less than the bill.', isError: true);
    }
    setState(() => _saving = true);
    String? id;
    final prints = widget.cart.printsAfterSale;
    final ok = await runWithFeedback(context, () async {
      id = await widget.cart.save(ctrl, tenders, _key);
    });
    if (!mounted) return;
    setState(() {
      _saving = false;
      if (ok) {
        _billId = id;
        _change = _pay == _Pay.cash ? given - total : Money.zero;
      }
    });
    if (ok && prints) await _print(ctrl);
  }

  Future<void> _print(LedgerController ctrl) => runWithFeedback(context, () => ctrl.printBill(_billId!));

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final c = context.colors;
    final fmt = ctrl.formatMoney;
    if (_billId case final id?) return _done(ctrl, id);

    final cart = widget.cart;
    final total = cart.isEmpty ? Money.zero : cart.totals(ctrl).grandTotal;
    final split = _read(_cash) + _read(_upi) + _read(_card);
    final given = _read(_given);
    const decimal = TextInputType.numberWithOptions(decimal: true);
    final symbol = '${ctrl.profile.currencySymbol} ';
    Widget amount(TextEditingController t, String label, {bool focus = false}) => TextField(
          controller: t,
          autofocus: focus,
          keyboardType: decimal,
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) => _save(ctrl, total),
          decoration: InputDecoration(labelText: label, prefixText: symbol),
        );
    final reference = TextField(
      controller: _reference,
      autofocus: _pay == _Pay.card || _pay == _Pay.upi,
      onSubmitted: (_) => _save(ctrl, total),
      decoration: const InputDecoration(labelText: 'Reference number, if you want to note it'),
    );
    Widget qr(Money m) => ctrl.profile.upiId.isEmpty
        ? const SheetNote('Add your UPI ID in Settings, and a code to scan shows here.')
        : Center(
            child: Column(
              children: [
                OfflineQrCodeWidget(data: upiLink(ctrl.profile, amount: m, note: 'Bill'), size: 190),
                const SizedBox(height: 6),
                Text('${fmt(m)} to ${ctrl.profile.upiId}', style: Theme.of(context).textTheme.bodySmall),
              ],
            ),
          );

    return SheetBody(
      title: fmt(total),
      subtitle: cart.partyId == null ? 'Cash customer' : ctrl.getPartySummary(cart.partyId!)?.party.name,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final p in _Pay.values)
              ChoiceChip(
                avatar: Icon(p.icon, size: 15, color: _pay == p ? c.brand : c.inkSecondary),
                label: Text(p.label),
                selected: _pay == p,
                onSelected: (_) => setState(() => _pay = p),
              ),
          ],
        ),
        const SizedBox(height: 14),
        ...switch (_pay) {
          _Pay.cash => [
              amount(_given, 'Cash given', focus: true),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final (i, m) in likelyCash(total).indexed)
                    ActionChip(
                      label: Text(i == 0 ? 'Exact' : fmt(m)),
                      onPressed: () => setState(() => _given.text = m.toInputString(trimZeroDecimals: true)),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              AmountRow(
                given.isZero || given >= total ? 'Give back' : 'Still missing',
                fmt(given.isZero ? Money.zero : (given - total).abs()),
                strong: true,
                color: given.isZero || given >= total ? null : c.debit,
              ),
            ],
          _Pay.upi => [qr(total), const SizedBox(height: 12), reference],
          _Pay.card => [reference],
          _Pay.later => [
              SheetNote(
                cart.partyId == null
                    ? 'Close this and choose the customer first, so that you know who owes you.'
                    : 'The whole amount goes on the khata.',
                warning: cart.partyId == null,
              ),
            ],
          _Pay.split => [
              FieldRow(children: [amount(_cash, 'Cash', focus: true), amount(_upi, 'UPI'), amount(_card, 'Card')]),
              if (_read(_upi).isPositive && ctrl.profile.upiId.isNotEmpty) ...[
                const SizedBox(height: 12),
                qr(_read(_upi)),
              ],
              const SizedBox(height: 12),
              AmountRow(
                split > total ? 'Too much' : (cart.partyId == null ? 'Still missing' : 'Goes on the khata'),
                fmt((total - split).abs()),
                strong: true,
                color: split > total || (split < total && cart.partyId == null) ? c.debit : null,
              ),
            ],
        },
        const SizedBox(height: 8),
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          dense: true,
          value: cart.printsAfterSale,
          onChanged: (v) => setState(() => cart.printsAfterSale = v),
          title: const Text('Print the bill after each sale'),
        ),
        const SizedBox(height: 8),
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            onPressed: _saving || cart.isEmpty || (_pay == _Pay.later && cart.partyId == null)
                ? null
                : () => _save(ctrl, total),
            child: Text(_saving ? 'Saving…' : 'Save the sale'),
          ),
        ),
      ],
    );
  }

  Widget _done(LedgerController ctrl, String id) {
    final c = context.colors;
    final bill = ctrl.getInvoiceById(id);
    return SheetBody(
      title: bill?.invoiceNo ?? 'Saved',
      subtitle: 'Saved, ${ctrl.formatMoney(bill?.grandTotal ?? Money.zero)}',
      children: [
        if (_change.isPositive)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(vertical: 18),
            decoration: BoxDecoration(color: c.brandSoft, borderRadius: BorderRadius.circular(14)),
            child: Column(
              children: [
                Text('Give back', style: TextStyle(color: c.inkSecondary)),
                Text(ctrl.formatMoney(_change), style: SmrtTheme.numeric(size: 34, color: c.brand)),
              ],
            ),
          )
        else
          Center(child: Icon(LucideIcons.circleCheck, size: 48, color: c.credit)),
        const SizedBox(height: 18),
        if (ctrl.canExport) ...[
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => _print(ctrl),
                  icon: const Icon(LucideIcons.printer, size: 16),
                  label: const Text('Print'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => runWithFeedback(context, () => ctrl.exportInvoicePdf(id)),
                  icon: const Icon(LucideIcons.share2, size: 16),
                  label: const Text('Send'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
        ],
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            autofocus: true,
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Next customer'),
          ),
        ),
      ],
    );
  }
}

/// Counter bills that were put aside.
class HeldBillsSheet extends StatelessWidget {
  final CounterCart cart;
  const HeldBillsSheet({super.key, required this.cart});

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final held = ctrl.heldBills;
    return SheetBody(
      title: 'Put aside',
      subtitle: cart.isEmpty ? null : 'The bill you are making now is put aside when you open another one.',
      children: [
        if (held.isEmpty) const SheetNote('No bill is waiting.'),
        for (final b in held)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(b.partyId == ctrl.walkInPartyId ? 'Cash customer' : b.partyName,
                maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text(
              '${b.items.length} ${b.items.length == 1 ? 'item' : 'items'} · ${DateHelpers.shortDate.format(b.invoiceDate)}',
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(ctrl.formatMoney(b.grandTotal), style: SmrtTheme.numeric(size: 14)),
                if (ctrl.canDelete)
                  IconButton(
                    tooltip: 'Throw away',
                    icon: Icon(LucideIcons.trash2, size: 16, color: context.colors.debit),
                    onPressed: () => runWithFeedback(context, () => ctrl.deleteBill(b.id), success: 'Moved to the Recycle Bin.'),
                  ),
              ],
            ),
            onTap: () async {
              final ok = await runWithFeedback(context, () => cart.hold(ctrl));
              if (!ok || !context.mounted) return;
              cart.resume(ctrl, b.id);
              Navigator.of(context).pop();
            },
          ),
      ],
    );
  }
}

/// Opens or closes the day: count the drawer, see whether it is right.
class CounterDaySheet extends StatefulWidget {
  const CounterDaySheet({super.key});

  @override
  State<CounterDaySheet> createState() => _CounterDaySheetState();
}

class _CounterDaySheetState extends State<CounterDaySheet> {
  final _pieces = {for (final d in kCashDenominations) d: TextEditingController()};
  final _loose = TextEditingController();
  final _note = TextEditingController();
  String? _account;
  bool _book = true;

  @override
  void dispose() {
    for (final c in [..._pieces.values, _loose, _note]) {
      c.dispose();
    }
    super.dispose();
  }

  CashCount get _count => {
        for (final e in _pieces.entries)
          if ((int.tryParse(e.value.text.trim()) ?? 0) > 0) e.key: int.parse(e.value.text.trim()),
      };

  Money get _total => cashCountTotal(_count) + (Money.tryParse(_loose.text.trim()) ?? Money.zero);

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final c = context.colors;
    final fmt = ctrl.formatMoney;
    final day = ctrl.openCounterDay;
    final cash = [
      for (final a in ctrl.accounts)
        if (a.accountType == AccountType.cash || a.accountType == AccountType.pettyCash) a,
    ];
    final account = _account ?? cash.firstOrNull?.id;
    final total = _total;
    final difference = day == null ? Money.zero : total - day.expected;
    final earlier = ctrl.canViewBalances
        ? ctrl.getCounterDays().where((d) => !d.isOpen).take(10).toList()
        : const <CounterDay>[];

    return SheetBody(
      title: day == null ? 'Open the day' : 'Close the day',
      subtitle: day == null
          ? 'Count what is in the drawer before the first sale.'
          : 'Open since ${DateHelpers.dateTime.format(day.openedAt)}${day.openedBy.isEmpty ? '' : ', by ${day.openedBy}'}',
      children: [
        if (day != null && ctrl.canViewBalances) ...[
          AmountRow('Bills', '${day.billCount}'),
          AmountRow('Sales', fmt(day.sales)),
          for (final e in day.received.entries) AmountRow('Received by ${e.key.label}', fmt(e.value)),
          AmountRow('In the drawer at the start', fmt(day.opening)),
          AmountRow('Should be in the drawer now', fmt(day.expected)),
          const SizedBox(height: 12),
        ],
        if (day == null && cash.length > 1) ...[
          DropdownButtonFormField<String>(
            initialValue: account,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Drawer'),
            items: [for (final a in cash) DropdownMenuItem(value: a.id, child: Text(a.name))],
            onChanged: (v) => setState(() => _account = v),
          ),
          const SizedBox(height: 12),
        ],
        Text('How many of each', style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: 8),
        FieldRow(minWidth: 96, children: [
          for (final d in kCashDenominations)
            TextField(
              controller: _pieces[d],
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              textInputAction: TextInputAction.next,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(labelText: '${ctrl.profile.currencySymbol}$d', isDense: true),
            ),
          TextField(
            controller: _loose,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(labelText: 'Or an amount', isDense: true),
          ),
        ]),
        const SizedBox(height: 14),
        AmountRow('Counted', fmt(total), strong: true),
        if (day != null) ...[
          if (ctrl.canViewBalances && total.isPositive) ...[
            AmountRow(
              difference.isZero ? 'Exactly right' : (difference.isNegative ? 'Missing' : 'Too much'),
              fmt(difference.abs()),
              color: difference.isZero ? c.credit : c.debit,
            ),
            if (!difference.isZero)
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                dense: true,
                value: _book,
                onChanged: (v) => setState(() => _book = v),
                title: const Text('Book the difference'),
                subtitle: Text(
                  'As ${difference.isNegative ? 'an expense' : 'income'}, so that your books show what is really there',
                ),
              ),
          ],
          const SizedBox(height: 8),
          TextField(
            controller: _note,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(labelText: 'Note'),
          ),
        ],
        const SizedBox(height: 14),
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            onPressed: account == null && day == null
                ? null
                : () async {
                    if (day != null && total.isZero) {
                      final sure = await confirmAction(
                        context,
                        title: 'Is the drawer empty?',
                        message: 'You did not count anything.',
                        action: 'Yes, it is empty',
                      );
                      if (!sure || !context.mounted) return;
                    }
                    final ok = await runWithFeedback(
                      context,
                      () => day == null
                          ? ctrl.startCounterDay(accountId: account!, opening: total, count: _count)
                          : ctrl.closeCounterDay(
                              counted: total,
                              count: _count,
                              bookDifference: _book && ctrl.canViewBalances,
                              note: _note.text,
                            ),
                      success: day == null ? 'The day is open.' : 'The day is closed.',
                    );
                    if (ok && context.mounted) Navigator.of(context).pop();
                  },
            child: Text(day == null ? 'Open the day' : 'Close the day'),
          ),
        ),
        if (earlier.isNotEmpty) ...[
          const SizedBox(height: 10),
          MoreOptions(
            title: 'Earlier days',
            children: [
              for (final d in earlier)
                AmountRow(
                  '${DateHelpers.shortDate.format(d.closedAt!)} · ${d.billCount} bills, ${fmt(d.sales)}',
                  d.difference.isZero
                      ? 'right'
                      : '${fmt(d.difference.abs())} ${d.difference.isNegative ? 'missing' : 'too much'}',
                  color: d.difference.isZero ? c.credit : c.debit,
                ),
            ],
          ),
        ],
      ],
    );
  }
}
