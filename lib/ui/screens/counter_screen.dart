import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/constants/accounting_constants.dart';
import '../../core/device/scanner.dart';
import '../../core/models/bill_draft.dart';
import '../../core/models/item.dart';
import '../../core/models/money.dart';
import '../../core/state/ledger_controller.dart';
import '../sheets/bill_line_sheet.dart';
import '../sheets/counter_sheets.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';
import '../widgets/item_widgets.dart';
import '../widgets/page_frame.dart';
import '../widgets/party_picker.dart';
import '../widgets/sheet_parts.dart';
import 'counter_cart.dart';
import 'item_form_screen.dart';

/// Quick sales over the counter: tap, type or scan, then take the money. Works without a mouse.
class CounterScreen extends StatefulWidget {
  final CounterCart cart;
  const CounterScreen({super.key, required this.cart});

  @override
  State<CounterScreen> createState() => _CounterScreenState();
}

class _CounterScreenState extends State<CounterScreen> {
  final _search = TextEditingController();
  final _focus = FocusNode();
  String? _category;
  int _marked = 0;
  LedgerController? _ctrl;

  CounterCart get _cart => widget.cart;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_ctrl != null) return;
    final ctrl = _ctrl = LedgerScope.of(context);
    // Kept for as long as the app is open, also after leaving this screen.
    ctrl.beforeLeaving = () async {
      if (!_cart.isEmpty) await _cart.hold(ctrl);
    };
  }

  @override
  void dispose() {
    _search.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// "3*soap" means three of them.
  ({QtyMilli quantity, String text}) get _typed {
    final raw = _search.text.trim();
    final m = RegExp(r'^(\d+(?:\.\d+)?)\s*[*xX]\s*(.+)$').firstMatch(raw);
    final q = m == null ? null : QtyMilli.tryParse(m[1]!);
    return q == null || q.milli == 0 ? (quantity: QtyMilli.one, text: raw) : (quantity: q, text: m![2]!);
  }

  List<ItemStock> _found(LedgerController ctrl) => [
        for (final s in ctrl.sellableItems)
          if ((_category == null || s.item.category == _category || _search.text.isNotEmpty) && itemMatches(s.item, _typed.text)) s,
      ];

  Future<void> _add(LedgerController ctrl, Item item, {String? unit, String? serial}) async {
    // An old message must not cover the buttons at the bottom.
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    final quantity = _typed.quantity;
    _search.clear();
    _marked = 0;
    if ((item.tracksSerials && serial == null) || !item.salePrice.isPositive) {
      // Which piece it is, or what it costs, must be known, so the line opens.
      await _editLine(ctrl, _cart.lineOf(ctrl, item, unit: unit, quantity: quantity));
    } else {
      _cart.add(ctrl, item, unit: unit, quantity: serial != null ? QtyMilli.one : quantity, serial: serial);
    }
    if (mounted) setState(() {});
    _focus.requestFocus();
  }

  void _enter(LedgerController ctrl) {
    if (_search.text.trim().isEmpty) {
      _focus.requestFocus();
      return;
    }
    final byCode = ctrl.findItemByCode(_typed.text);
    if (byCode != null) {
      unawaited(_add(ctrl, byCode.item, unit: byCode.unit, serial: byCode.serial));
      return;
    }
    final list = _found(ctrl);
    if (list.isEmpty) {
      showSmrtSnack(context, 'Nothing matches "${_typed.text}".', isError: true);
      _focus.requestFocus();
    } else {
      unawaited(_add(ctrl, list[_marked.clamp(0, list.length - 1)].item));
    }
  }

  /// "only 3 PCS left", when the bill takes more of an item than there is.
  String? _shortOf(LedgerController ctrl, String? itemId) {
    final s = itemId == null ? null : ctrl.stockOf(itemId);
    if (s == null || !s.item.tracksStock) return null;
    final sold = _cart.lines
        .where((l) => l.itemId == itemId)
        .fold(0, (t, l) => t + s.item.inMainUnit(l.quantity, l.unit).milli);
    return sold <= s.onHand.milli
        ? null
        : s.onHand.milli <= 0
            ? 'none left'
            : 'only ${quantityText(s.onHand, s.item.unit)} left';
  }

  Future<void> _scan(LedgerController ctrl) => CodeScanner.scanMany(context, (code) {
        final found = ctrl.findItemByCode(code);
        if (found == null) return 'No item has the code $code';
        if (found.item.tracksSerials && found.serial == null) return 'Scan the serial number of ${found.item.name}';
        _cart.add(ctrl, found.item, unit: found.unit, serial: found.serial);
        return found.item.name;
      });

  Future<void> _editLine(LedgerController ctrl, BillLine line, {int? at}) => showSmrtSheet<void>(
        context: context,
        builder: (_) => BillLineSheet(
          existing: line,
          type: VoucherType.saleInvoice,
          partyId: _cart.partyId,
          godownId: ctrl.godowns.firstOrNull?.id,
          withGst: _cart.withGst(ctrl),
          taxInclusive: ctrl.gstEnabled && ctrl.billSettings.pricesIncludeTax,
          day: DateTime.now(),
          suggestedRate: line.gstRate,
          onSave: (l) => _cart.put(l, at: at),
        ),
      );

  Future<void> _chooseParty(LedgerController ctrl) async {
    final id = await showSmrtSheet<String>(
      context: context,
      builder: (_) => PartyPickerSheet(title: 'Who is buying?', where: (s) => s.party.id != ctrl.walkInPartyId),
    );
    if (id != null) _cart.setParty(ctrl, id);
    _focus.requestFocus();
  }

  Future<void> _pay() async {
    if (_cart.isEmpty) return;
    await showSmrtSheet<bool>(context: context, builder: (_) => CounterPaySheet(cart: _cart));
    if (mounted) _focus.requestFocus();
  }

  Future<void> _hold(LedgerController ctrl) async {
    if (_cart.isEmpty) return;
    await runWithFeedback(context, () => _cart.hold(ctrl), success: 'Put aside. The next customer can start.');
    if (mounted) _focus.requestFocus();
  }

  Future<void> _openHeld() => showSmrtSheet<void>(context: context, builder: (_) => HeldBillsSheet(cart: _cart));

  Future<void> _openDay() => showSmrtSheet<void>(context: context, builder: (_) => const CounterDaySheet());

  KeyEventResult _key(LedgerController ctrl, KeyEvent e) {
    if (e is KeyUpEvent) return KeyEventResult.ignored;
    final empty = _search.text.isEmpty;
    final key = e.logicalKey;
    void Function()? action;
    if (key == LogicalKeyboardKey.f2) {
      action = _focus.requestFocus;
    } else if (key == LogicalKeyboardKey.f4) {
      action = () => unawaited(_chooseParty(ctrl));
    } else if (key == LogicalKeyboardKey.f8) {
      action = () => unawaited(_cart.isEmpty ? _openHeld() : _hold(ctrl));
    } else if (key == LogicalKeyboardKey.f9) {
      action = () => unawaited(_pay());
    } else if (!_focus.hasFocus) {
      return KeyEventResult.ignored;
    } else if (key == LogicalKeyboardKey.arrowDown || key == LogicalKeyboardKey.arrowUp) {
      final by = key == LogicalKeyboardKey.arrowDown ? 1 : -1;
      action = empty
          ? () => _cart.select(_cart.selected + by)
          : () => setState(() => _marked = (_marked + by).clamp(0, 1000));
    } else if (empty && (key == LogicalKeyboardKey.add || key == LogicalKeyboardKey.numpadAdd || e.character == '+')) {
      action = () => _cart.step(_cart.selected, 1);
    } else if (empty && (key == LogicalKeyboardKey.minus || key == LogicalKeyboardKey.numpadSubtract)) {
      action = () => _cart.step(_cart.selected, -1);
    } else if (empty && key == LogicalKeyboardKey.delete) {
      action = () => _cart.removeAt(_cart.selected);
    }
    if (action == null) return KeyEventResult.ignored;
    action();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final c = context.colors;
    return Focus(
      canRequestFocus: false,
      onKeyEvent: (_, e) => _key(ctrl, e),
      child: LayoutBuilder(
        builder: (context, box) {
          final wide = box.maxWidth >= 820;
          final items = _items(ctrl, wide: wide);
          if (wide) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: items),
                VerticalDivider(width: 1, color: c.border),
                SizedBox(width: 380, child: Material(color: c.surface, child: _bill(ctrl))),
              ],
            );
          }
          return Column(
            children: [
              Expanded(child: items),
              ListenableBuilder(
                listenable: _cart,
                builder: (context, _) => _cart.isEmpty ? const SizedBox.shrink() : _bar(ctrl),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _items(LedgerController ctrl, {required bool wide}) {
    final c = context.colors;
    final list = _found(ctrl);
    final categories = {for (final s in ctrl.sellableItems) if (s.item.category.isNotEmpty) s.item.category}.toList()..sort();
    final searching = _search.text.isNotEmpty;
    final day = ctrl.openCounterDay;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _search,
                  focusNode: _focus,
                  // On a phone the keyboard would hide the items.
                  autofocus: wide,
                  textInputAction: TextInputAction.done,
                  onChanged: (_) => setState(() => _marked = 0),
                  onEditingComplete: () {},
                  onSubmitted: (_) => _enter(ctrl),
                  decoration: InputDecoration(
                    hintText: wide ? 'Name, code or barcode. 3*soap adds three.' : 'Name, code or barcode',
                    prefixIcon: const Icon(LucideIcons.search, size: 17),
                    isDense: true,
                    suffixIcon: !CodeScanner.hasCamera
                        ? null
                        : IconButton(
                            tooltip: 'Scan barcodes',
                            onPressed: () => _scan(ctrl),
                            icon: const Icon(LucideIcons.scanBarcode, size: 18),
                          ),
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Bills put aside',
                onPressed: _openHeld,
                icon: Badge(
                  isLabelVisible: ctrl.heldBills.isNotEmpty,
                  label: Text('${ctrl.heldBills.length}'),
                  child: const Icon(LucideIcons.circlePause, size: 19),
                ),
              ),
              IconButton(
                tooltip: day == null ? 'Open the day' : 'Close the day',
                onPressed: _openDay,
                icon: Icon(day == null ? LucideIcons.sunrise : LucideIcons.moon, size: 19, color: day == null ? c.warning : null),
              ),
            ],
          ),
        ),
        if (categories.isNotEmpty)
          SizedBox(
            height: 40,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              children: [
                for (final name in [null, ...categories])
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      label: Text(name ?? 'All'),
                      selected: _category == name,
                      onSelected: (_) => setState(() => _category = name),
                    ),
                  ),
              ],
            ),
          ),
        Expanded(
          child: ctrl.items.isEmpty
              ? SingleChildScrollView(
                  child: EmptyStateView(
                    icon: LucideIcons.package,
                    title: 'Add what you sell first',
                    description: 'Then a sale is one tap, one scan or a few letters.',
                    actionLabel: 'New item',
                    onAction: () => openPage<String>(context, const ItemFormScreen()),
                  ),
                )
              : GridView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 180,
                    mainAxisExtent: 124,
                    crossAxisSpacing: 8,
                    mainAxisSpacing: 8,
                  ),
                  itemCount: list.length,
                  itemBuilder: (context, i) => _tile(ctrl, list[i], marked: wide && searching && i == _marked.clamp(0, list.length - 1)),
                ),
        ),
      ],
    );
  }

  Widget _tile(LedgerController ctrl, ItemStock s, {required bool marked}) {
    final c = context.colors;
    return Material(
      color: c.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: marked ? c.brand : c.border, width: marked ? 2 : 1),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _add(ctrl, s.item),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  ItemThumb(s.item, size: 32),
                  const SizedBox(width: 6),
                  Expanded(child: Align(alignment: Alignment.centerRight, child: FittedBox(child: StockText(s)))),
                ],
              ),
              const SizedBox(height: 6),
              Expanded(
                child: Text(
                  s.item.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13, height: 1.25, fontWeight: FontWeight.w600),
                ),
              ),
              Text(
                ctrl.formatMoney((ctrl.priceListOf(_cart.partyId)?.priceOf(s.item)) ?? s.item.salePrice),
                style: SmrtTheme.numeric(size: 14, color: c.brand),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// On a phone: what the bill is so far.
  Widget _bar(LedgerController ctrl) {
    final c = context.colors;
    final n = _cart.lines.length;
    return Container(
      color: c.surface,
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
      child: Row(
        children: [
          Expanded(
            child: InkWell(
              onTap: () => showSmrtSheet<void>(
                context: context,
                builder: (_) => SizedBox(height: MediaQuery.sizeOf(context).height * 0.8, child: _bill(ctrl, inSheet: true)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(ctrl.formatMoney(_cart.totals(ctrl).grandTotal), style: SmrtTheme.numeric(size: 18)),
                  Text('$n ${n == 1 ? 'item' : 'items'} · see the bill', style: TextStyle(fontSize: 12.5, color: c.brand)),
                  for (final l in _cart.lines)
                    if (_shortOf(ctrl, l.itemId) case final short? when l == _cart.lines.elementAtOrNull(_cart.selected))
                      Text(
                        '${l.name}: $short',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: c.debit),
                      ),
                ],
              ),
            ),
          ),
          FilledButton.icon(
            onPressed: _pay,
            icon: const Icon(LucideIcons.banknote, size: 17),
            label: const Text('Take payment'),
          ),
        ],
      ),
    );
  }

  Widget _bill(LedgerController ctrl, {bool inSheet = false}) => ListenableBuilder(
        listenable: _cart,
        builder: (context, _) {
          final c = context.colors;
          final fmt = ctrl.formatMoney;
          final t = _cart.isEmpty ? null : _cart.totals(ctrl);
          final customer = _cart.partyId == null ? null : ctrl.getPartySummary(_cart.partyId!)?.party;
          // Money and goods leave through their own sheet, so this one closes first.
          Future<void> leave(Future<void> Function() next) async {
            if (inSheet) Navigator.of(context).pop();
            await next();
          }

          return Column(
            children: [
              ListTile(
                leading: Icon(LucideIcons.user, size: 19, color: c.brand),
                title: Text(customer?.name ?? 'Cash customer', maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text(customer == null ? 'Tap to choose a customer' : ctrl.priceListOf(customer.id)?.name ?? customer.phone),
                trailing: customer == null
                    ? const Icon(LucideIcons.chevronDown, size: 16)
                    : IconButton(
                        tooltip: 'No name',
                        onPressed: () => _cart.setParty(ctrl, null),
                        icon: const Icon(LucideIcons.x, size: 16),
                      ),
                onTap: () => _chooseParty(ctrl),
              ),
              Divider(height: 1, color: c.border),
              Expanded(
                child: _cart.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(
                            inSheet
                                ? 'Nothing on the bill yet.'
                                : 'Nothing on the bill yet.\n\nF2 search · F4 customer\nF8 put aside · F9 take payment\n↑ ↓ choose a line · + − change it',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: c.inkSecondary, height: 1.6),
                          ),
                        ),
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        itemCount: _cart.lines.length,
                        itemBuilder: (context, i) => _line(ctrl, i, t!.lines[i].lineTotal),
                      ),
              ),
              if (t != null)
                Container(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
                  decoration: BoxDecoration(border: Border(top: BorderSide(color: c.border))),
                  child: Column(
                    children: [
                      InkWell(
                        onTap: () => _askDiscount(ctrl),
                        child: t.discount.isZero
                            ? Padding(
                                padding: const EdgeInsets.symmetric(vertical: 4),
                                child: Row(
                                  children: [
                                    Icon(LucideIcons.tag, size: 14, color: c.brand),
                                    const SizedBox(width: 6),
                                    Text('Discount', style: TextStyle(fontSize: 13, color: c.brand, fontWeight: FontWeight.w600)),
                                  ],
                                ),
                              )
                            : AmountRow('Discount', '- ${fmt(t.discount)}'),
                      ),
                      if (t.gstApplied) AmountRow('GST in this bill', fmt(t.tax)),
                      if (!t.roundOff.isZero) AmountRow('Round off', fmt(t.roundOff)),
                      AmountRow('Total', fmt(t.grandTotal), strong: true),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          OutlinedButton(
                            onPressed: () => leave(() => _hold(ctrl)),
                            child: const Text('Put aside'),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: FilledButton(
                              onPressed: () => leave(_pay),
                              child: const Text('Take payment'),
                            ),
                          ),
                        ],
                      ),
                      TextButton(
                        onPressed: () async {
                          final sure = await confirmAction(
                            context,
                            title: 'Clear this bill?',
                            message: 'Everything on it is taken off.',
                            action: 'Clear',
                            danger: true,
                          );
                          if (sure) _cart.clear();
                        },
                        child: Text('Clear the bill', style: TextStyle(color: c.debit, fontSize: 13)),
                      ),
                    ],
                  ),
                ),
            ],
          );
        },
      );

  Widget _line(LedgerController ctrl, int i, Money total) {
    final c = context.colors;
    final l = _cart.lines[i];
    return Material(
      color: i == _cart.selected ? c.brandSoft : Colors.transparent,
      child: InkWell(
        onTap: () {
          _cart.select(i);
          unawaited(_editLine(ctrl, l, at: i));
        },
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 8, 6),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(l.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5)),
                    Text(
                      '${quantityText(l.quantity, l.unit)} × ${ctrl.formatMoney(l.rate)} = ${ctrl.formatMoney(total)}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    if (_shortOf(ctrl, l.itemId) case final short?)
                      Text(
                        'Your stock says $short',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: c.debit),
                      ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'One less ${l.name}',
                visualDensity: VisualDensity.compact,
                onPressed: () => _cart.step(i, -1),
                icon: Icon(l.quantity.milli <= 1000 ? LucideIcons.trash2 : LucideIcons.minus, size: 16),
              ),
              Text(l.quantity.format(), style: SmrtTheme.numeric(size: 14)),
              IconButton(
                tooltip: 'One more ${l.name}',
                visualDensity: VisualDensity.compact,
                // Each piece with a serial number is a different one.
                onPressed: l.serials.isNotEmpty ? null : () => _cart.step(i, 1),
                icon: const Icon(LucideIcons.plus, size: 16),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _askDiscount(LedgerController ctrl) async {
    final text = TextEditingController(
      text: _cart.discountRate.bps > 0
          ? _cart.discountRate.format()
          : _cart.discount.isZero
              ? ''
              : _cart.discount.toInputString(trimZeroDecimals: true),
    );
    final typed = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Discount on the bill'),
        content: TextField(
          controller: text,
          autofocus: true,
          onSubmitted: (v) => Navigator.pop(ctx, v),
          decoration: const InputDecoration(labelText: 'Amount, or a percentage such as 5%'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, ''), child: const Text('No discount')),
          FilledButton(onPressed: () => Navigator.pop(ctx, text.text), child: const Text('Done')),
        ],
      ),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) => text.dispose());
    if (typed == null || !mounted) return;
    final v = typed.trim();
    if (v.isEmpty) {
      _cart.setDiscount();
    } else if (v.endsWith('%')) {
      final rate = RateBps.tryParse(v.replaceAll('%', '').trim());
      if (rate == null || rate.bps > 10000) return showSmrtSnack(context, 'Enter a percentage up to 100.', isError: true);
      _cart.setDiscount(rate: rate);
    } else {
      final flat = Money.tryParse(v);
      if (flat == null || flat.isNegative) return showSmrtSnack(context, 'Enter an amount.', isError: true);
      _cart.setDiscount(flat: flat);
    }
  }
}
