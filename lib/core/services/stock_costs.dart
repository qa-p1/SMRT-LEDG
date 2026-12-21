import 'dart:collection';

import '../models/money.dart';
import '../models/stock.dart';

/// Goods that went out (or came back, below zero) on [day], and what they had cost.
typedef CostOfGoods = ({String itemId, DateTime day, StockMoveKind kind, QtyMilli quantity, Money cost});

/// Works out what stock cost, by weighted average or first in, first out.
///
/// All items are worked through together, day by day, because something made from parts costs what
/// its parts cost. Within a day, goods come in before they go out, so a purchase typed in after a sale
/// of the same day still counts.
///
/// More can go out than there is, when a purchase is entered late. It is costed at the last known
/// cost, and put right when the purchase arrives; the difference is a cost of that day.
class StockCosts {
  final StockValuation method;

  /// The cost to use for an item that never came in: its purchase price.
  final Money Function(String itemId) usualCost;

  StockCosts(this.method, {required this.usualCost});

  final Map<String, _Pool> _pools = {};
  final List<CostOfGoods> goodsOut = [];

  /// The value of all stock at the end of each day asked for in [run].
  final Map<DateTime, Money> valueOn = {};

  /// Everything that came in as opening stock, by day.
  final Map<DateTime, Money> openings = {};

  ({QtyMilli quantity, Money value}) stockOf(String itemId) {
    final p = _pools[itemId];
    return p == null
        ? (quantity: QtyMilli.zero, value: Money.zero)
        : (quantity: QtyMilli(p.quantity), value: Money.paise(p.value));
  }

  Iterable<String> get items => _pools.keys;

  Money get total => Money.paise(_total);
  int _total = 0;

  static int _order(StockMove m) => switch (m.kind) {
        StockMoveKind.opening => 0,
        StockMoveKind.make || StockMoveKind.use => 2,
        StockMoveKind.saleReturn => 4,
        _ => m.quantity.milli > 0 ? 1 : 3,
      };

  /// [moves] must be in the order they were entered. Transfers change no value and are skipped.
  void run(List<StockMove> moves, {List<DateTime> on = const []}) {
    final sorted = [
      for (final (i, m) in moves.indexed)
        if (m.kind != StockMoveKind.transfer) (m, i),
    ]..sort((a, b) {
        final byDay = a.$1.day.compareTo(b.$1.day);
        if (byDay != 0) return byDay;
        final byOrder = _order(a.$1).compareTo(_order(b.$1));
        return byOrder != 0 ? byOrder : a.$2.compareTo(b.$2);
      });
    final days = Queue.of([...on]..sort());
    final costOfParts = <String, int>{};
    final costOfSale = <(String bill, String item), (int quantity, int cost)>{};

    for (final (m, _) in sorted) {
      while (days.isNotEmpty && m.day.isAfter(days.first)) {
        valueOn[days.removeFirst()] = total;
      }
      final pool = _pools.putIfAbsent(
        m.itemId,
        () => _Pool(method == StockValuation.fifo, usualCost(m.itemId).paise),
      );
      final before = pool.value;
      final q = m.quantity.milli;
      if (q > 0) {
        var cost = m.cost?.paise;
        if (m.kind == StockMoveKind.make) {
          cost = (cost ?? 0) + (costOfParts.remove(m.paperId) ?? 0);
        } else if (m.kind == StockMoveKind.saleReturn) {
          final sold = costOfSale[(m.sourceBillId ?? '', m.itemId)];
          if (sold != null && sold.$1 > 0) cost = _part(sold.$2, q, sold.$1);
        }
        cost ??= pool.costOf(q);
        final late = pool.add(q, cost);
        if (m.kind == StockMoveKind.opening) {
          openings[m.day] = (openings[m.day] ?? Money.zero) + Money.paise(cost);
        }
        if (m.kind == StockMoveKind.saleReturn) _out(m, -q, -cost);
        if (late != 0) _out(m, 0, late);
      } else if (q < 0) {
        final cost = pool.take(-q);
        if (m.kind == StockMoveKind.use && m.paperId != null) {
          costOfParts[m.paperId!] = (costOfParts[m.paperId!] ?? 0) + cost;
        }
        if (m.billId != null) {
          final sold = costOfSale[(m.billId!, m.itemId)] ?? (0, 0);
          costOfSale[(m.billId!, m.itemId)] = (sold.$1 - q, sold.$2 + cost);
        }
        _out(m, -q, cost);
      }
      _total += pool.value - before;
    }
    while (days.isNotEmpty) {
      valueOn[days.removeFirst()] = total;
    }
  }

  void _out(StockMove m, int quantity, int cost) => goodsOut.add((
        itemId: m.itemId,
        day: m.day,
        kind: m.kind,
        quantity: QtyMilli(quantity),
        cost: Money.paise(cost),
      ));

  /// [value] × [q] / [of], rounded, without overflowing on the web.
  static int _part(int value, int q, int of) => q == of
      ? value
      : Money.roundHalfUpBigInt(BigInt.from(value) * BigInt.from(q), BigInt.from(of));
}

class _Pool {
  final bool _fifo;
  _Pool(this._fifo, int usual) : _lastCost = (usual, 1000);

  int quantity = 0;
  int value = 0;
  final Queue<(int quantity, int value)> _layers = Queue();

  /// (paise, milli-units): the cost of the goods that came in last.
  (int, int) _lastCost;

  int costOf(int q) => quantity > 0 && !_fifo
      ? StockCosts._part(value, q, quantity)
      : StockCosts._part(_lastCost.$1, q, _lastCost.$2);

  /// Returns how much more (or less) goods already sold had cost than was thought.
  int add(int q, int cost) {
    if (cost > 0) _lastCost = (cost, q);
    if (quantity >= 0) {
      quantity += q;
      value += cost;
      if (_fifo) _layers.add((q, cost));
      return 0;
    }
    final owed = -quantity;
    final covered = q < owed ? q : owed;
    final thought = StockCosts._part(-value, covered, owed);
    final real = StockCosts._part(cost, covered, q);
    quantity += q;
    if (quantity > 0) {
      value = cost - real;
      if (_fifo) _layers.add((quantity, value));
    } else {
      value += thought;
      if (quantity == 0) value = 0;
    }
    return real - thought;
  }

  int take(int q) {
    var cost = 0;
    var left = q;
    if (quantity > 0) {
      final here = left < quantity ? left : quantity;
      if (_fifo) {
        var need = here;
        while (need > 0) {
          final (lq, lv) = _layers.removeFirst();
          if (lq <= need) {
            cost += lv;
            need -= lq;
          } else {
            final part = StockCosts._part(lv, need, lq);
            cost += part;
            _layers.addFirst((lq - need, lv - part));
            need = 0;
          }
        }
      } else {
        cost = StockCosts._part(value, here, quantity);
      }
      quantity -= here;
      value -= cost;
      left -= here;
    }
    if (left > 0) {
      final guess = StockCosts._part(_lastCost.$1, left, _lastCost.$2);
      quantity -= left;
      value -= guess;
      cost += guess;
    }
    return cost;
  }
}
