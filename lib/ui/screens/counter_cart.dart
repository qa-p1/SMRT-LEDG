import 'package:flutter/foundation.dart';

import '../../core/constants/accounting_constants.dart';
import '../../core/models/bill_draft.dart';
import '../../core/models/counter.dart';
import '../../core/models/item.dart';
import '../../core/models/money.dart';
import '../../core/state/ledger_controller.dart';

/// The bill being made at the counter. It lives as long as the main screen, so looking something up
/// elsewhere in the app does not lose it, and it is put aside by itself when the file locks.
class CounterCart extends ChangeNotifier {
  final List<BillLine> lines = [];

  /// Null: a customer who gave no name.
  String? partyId;
  Money discount = Money.zero;
  RateBps discountRate = RateBps.zero;
  String note = '';

  /// The bill this was put aside as.
  String? heldId;
  int selected = -1;
  bool printsAfterSale = false;

  bool get isEmpty => lines.isEmpty;

  void _changed() => notifyListeners();

  void clear() {
    lines.clear();
    partyId = null;
    discount = Money.zero;
    discountRate = RateBps.zero;
    note = '';
    heldId = null;
    selected = -1;
    _changed();
  }

  static bool _inclusive(LedgerController ctrl) => ctrl.gstEnabled && ctrl.billSettings.pricesIncludeTax;

  bool withGst(LedgerController ctrl) => ctrl.gstAppliesTo(VoucherType.saleInvoice, DateTime.now());

  BillLine lineOf(LedgerController ctrl, Item item, {String? unit, QtyMilli quantity = QtyMilli.one, List<String> serials = const []}) =>
      ctrl.lineFor(
        item,
        forSale: true,
        withGst: withGst(ctrl),
        taxInclusive: _inclusive(ctrl),
        unit: unit,
        partyId: partyId,
        quantity: quantity,
        serials: serials,
      );

  /// Adds one more to the line that is there already, or a new line.
  void add(LedgerController ctrl, Item item, {String? unit, QtyMilli quantity = QtyMilli.one, String? serial}) {
    final l = lineOf(ctrl, item, unit: unit, quantity: quantity, serials: [?serial]);
    final i = lines.indexWhere((e) => e.itemId == item.id && e.unit == l.unit && e.batchNo.isEmpty);
    if (i < 0) {
      lines.add(l);
      selected = lines.length - 1;
    } else {
      final old = lines[i];
      if (serial != null && old.serials.contains(serial)) return;
      lines[i] = old.copyWith(
        quantity: QtyMilli(old.quantity.milli + quantity.milli),
        serials: [...old.serials, ?serial],
      );
      selected = i;
    }
    _changed();
  }

  void put(BillLine line, {int? at}) {
    at == null ? lines.add(line) : lines[at] = line;
    selected = at ?? lines.length - 1;
    _changed();
  }

  /// One more or one less. The last one takes the line away.
  void step(int index, int by) {
    if (index < 0 || index >= lines.length) return;
    final l = lines[index];
    if (by > 0 && l.serials.isNotEmpty) return;
    final q = l.quantity.milli + by * 1000;
    if (q <= 0) return removeAt(index);
    put(l.copyWith(quantity: QtyMilli(q), serials: l.serials.isEmpty ? null : l.serials.sublist(0, l.serials.length - 1)), at: index);
  }

  void removeAt(int index) {
    if (index < 0 || index >= lines.length) return;
    lines.removeAt(index);
    selected = lines.isEmpty ? -1 : index.clamp(0, lines.length - 1);
    _changed();
  }

  void select(int index) {
    if (lines.isEmpty) return;
    selected = index.clamp(0, lines.length - 1);
    _changed();
  }

  /// Another customer can have other prices. Prices that were typed by hand stay.
  void setParty(LedgerController ctrl, String? id) {
    Money? usual(BillLine l) {
      final item = l.itemId == null ? null : ctrl.getItem(l.itemId!);
      return item == null ? null : lineOf(ctrl, item, unit: l.unit).rate;
    }

    final untouched = [for (final l in lines) usual(l) == l.rate];
    partyId = id == ctrl.walkInPartyId ? null : id;
    for (final (i, l) in lines.indexed) {
      if (!untouched[i]) continue;
      if (usual(l) case final rate?) lines[i] = l.copyWith(rate: rate);
    }
    _changed();
  }

  void setDiscount({Money flat = Money.zero, RateBps rate = RateBps.zero}) {
    discount = flat;
    discountRate = rate;
    _changed();
  }

  BillDraft draft(LedgerController ctrl) => BillDraft(
        type: VoucherType.saleInvoice,
        partyId: partyId ?? ctrl.walkInPartyId ?? '',
        date: DateTime.now(),
        isTaxInclusive: _inclusive(ctrl),
        lines: List.of(lines),
        discountRate: discountRate,
        discountFlat: discount,
        notes: note,
        isCounterSale: true,
      );

  BillTotals totals(LedgerController ctrl) => ctrl.billTotals(draft(ctrl));

  Future<String> save(LedgerController ctrl, List<Tender> tenders, String key) async {
    await ctrl.prepareCounter();
    final id = await ctrl.saveCounterSale(draft(ctrl), tenders, heldId: heldId, idempotencyKey: key);
    clear();
    return id;
  }

  /// Puts the bill aside for later. It has no number yet and changes neither stock nor money.
  Future<void> hold(LedgerController ctrl) async {
    if (isEmpty) return;
    await ctrl.prepareCounter();
    await ctrl.holdCounterBill(draft(ctrl), heldId: heldId);
    clear();
  }

  void resume(LedgerController ctrl, String billId) {
    final d = BillDraft.of(ctrl.getInvoiceById(billId)!);
    lines
      ..clear()
      ..addAll(d.lines);
    partyId = d.partyId == ctrl.walkInPartyId ? null : d.partyId;
    discount = d.discountFlat;
    discountRate = d.discountRate;
    note = d.notes;
    heldId = billId;
    selected = lines.length - 1;
    _changed();
  }
}

/// Amounts a customer is likely to hand over for [total]: exact, then up to the next round notes.
List<Money> likelyCash(Money total) {
  final out = <Money>{total};
  for (final step in const [10, 50, 100, 500, 2000]) {
    final paise = step * 100;
    out.add(Money.paise(((total.paise + paise - 1) ~/ paise) * paise));
  }
  return out.take(5).toList();
}
