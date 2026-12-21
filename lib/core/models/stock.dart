import 'item.dart';
import 'money.dart';

/// Why stock went up or down.
enum StockMoveKind {
  opening('opening', 'Opening stock'),
  purchase('purchase', 'Bought'),
  sale('sale', 'Sold'),
  challan('challan', 'Sent on challan'),
  saleReturn('sale_return', 'Came back'),
  purchaseReturn('purchase_return', 'Sent back'),
  adjust('adjust', 'Adjusted'),
  count('count', 'Counted'),
  transfer('transfer', 'Moved'),
  use('use', 'Used to make'),
  make('make', 'Made');

  final String value;
  final String label;
  const StockMoveKind(this.value, this.label);

  static StockMoveKind fromValue(String? raw) =>
      values.firstWhere((e) => e.value == raw, orElse: () => adjust);
}

/// One change of the stock of one item in one place.
class StockMove {
  final String id;
  final String itemId;
  final String godownId;
  final DateTime day;
  final StockMoveKind kind;

  /// In the item's main unit. Below zero is out.
  final QtyMilli quantity;

  /// What goods coming in cost in all. For [StockMoveKind.make] only what was spent besides the parts.
  /// Null when the cost is worked out from the stock itself.
  final Money? cost;
  final String? batchId;
  final String batchNo;
  final String? billId;

  /// The bill these goods came back from.
  final String? sourceBillId;
  final String? paperId;

  /// The number of the bill or stock paper, and the party or reason.
  final String docNo;
  final String about;

  const StockMove({
    required this.id,
    required this.itemId,
    required this.godownId,
    required this.day,
    required this.kind,
    required this.quantity,
    this.cost,
    this.batchId,
    this.batchNo = '',
    this.billId,
    this.sourceBillId,
    this.paperId,
    this.docNo = '',
    this.about = '',
  });

  factory StockMove.fromRow(Map<String, Object?> r) => StockMove(
        id: r['id'] as String,
        itemId: r['item_id'] as String,
        godownId: r['godown_id'] as String,
        day: DateTime.parse(r['day'] as String),
        kind: StockMoveKind.fromValue(r['kind'] as String?),
        quantity: QtyMilli(r['qty_milli'] as int),
        cost: r['cost_paise'] == null ? null : Money.paise(r['cost_paise'] as int),
        batchId: r['batch_id'] as String?,
        batchNo: (r['batch_no'] as String?) ?? '',
        billId: r['invoice_id'] as String?,
        sourceBillId: r['source_invoice_id'] as String?,
        paperId: r['paper_id'] as String?,
        docNo: (r['doc_no'] as String?) ?? '',
        about: (r['about'] as String?) ?? '',
      );
}

/// Papers that change stock without a bill.
enum StockPaperKind {
  opening('opening', 'Opening stock'),
  adjustment('adjustment', 'Adjustment'),
  transfer('transfer', 'Transfer'),
  production('production', 'Made from parts'),
  count('count', 'Stock count');

  final String value;
  final String label;
  const StockPaperKind(this.value, this.label);

  static StockPaperKind fromValue(String? raw) =>
      values.firstWhere((e) => e.value == raw, orElse: () => adjustment);
}

/// One item on a stock paper. [quantity] is what is added (below zero: taken away), what is moved, or
/// what was counted, depending on the paper.
class StockLine {
  final String itemId;
  final QtyMilli quantity;

  /// Cost of one, for goods that come in.
  final Money? unitCost;
  final String batchNo;
  final DateTime? batchExpiry;
  final List<String> serials;

  /// In a count: how much the app thought was there.
  final QtyMilli? expected;

  const StockLine({
    required this.itemId,
    required this.quantity,
    this.unitCost,
    this.batchNo = '',
    this.batchExpiry,
    this.serials = const [],
    this.expected,
  });

  Map<String, Object?> toJson() => {
        'item': itemId,
        'qty': quantity.milli,
        'cost': unitCost?.paise,
        'batch': batchNo,
        'expiry': batchExpiry?.toIso8601String(),
        'serials': serials,
        'expected': expected?.milli,
      };

  factory StockLine.fromJson(Map<String, Object?> j) => StockLine(
        itemId: j['item'] as String,
        quantity: QtyMilli(j['qty'] as int),
        unitCost: j['cost'] == null ? null : Money.paise(j['cost'] as int),
        batchNo: (j['batch'] as String?) ?? '',
        batchExpiry: DateTime.tryParse((j['expiry'] as String?) ?? ''),
        serials: ((j['serials'] as List?) ?? const []).cast<String>(),
        expected: j['expected'] == null ? null : QtyMilli(j['expected'] as int),
      );
}

class StockPaper {
  final String id;
  final String docNo;
  final StockPaperKind kind;
  final DateTime date;
  final String godownId;
  final String? toGodownId;
  final String reason;
  final List<StockLine> lines;
  final Money extraCost;
  final bool isCancelled;
  final String createdBy;

  const StockPaper({
    required this.id,
    required this.docNo,
    required this.kind,
    required this.date,
    required this.godownId,
    this.toGodownId,
    this.reason = '',
    this.lines = const [],
    this.extraCost = Money.zero,
    this.isCancelled = false,
    this.createdBy = '',
  });
}

/// What is there and what it cost.
class StockValueRow {
  final Item item;
  final QtyMilli quantity;
  final Money value;
  const StockValueRow(this.item, this.quantity, this.value);

  Money get averageCost => quantity.milli == 0
      ? Money.zero
      : Money.paise((value.paise * 1000 / quantity.milli).round());
}

/// What an item sold for in a period and what it had cost.
class ItemProfitRow {
  final String itemId;
  final String name;
  final String category;
  final String unit;
  final QtyMilli quantity;
  final Money sales;
  final Money cost;
  final DateTime? lastSold;
  const ItemProfitRow({
    required this.itemId,
    required this.name,
    this.category = '',
    this.unit = '',
    required this.quantity,
    required this.sales,
    required this.cost,
    this.lastSold,
  });

  Money get profit => sales - cost;

  /// Profit as a part of the sales.
  RateBps get margin => sales.isZero ? RateBps.zero : RateBps((profit.paise * 10000 / sales.paise).round());
}

/// Goods that have not been sold for a while.
class IdleStockRow {
  final ItemStock stock;
  final Money value;
  final DateTime? lastSold;
  const IdleStockRow(this.stock, this.value, this.lastSold);
}

/// Opening + bought + other in − sold − other out = closing, for one item.
class StockSummaryRow {
  final Item item;
  final QtyMilli opening;
  final QtyMilli bought;
  final QtyMilli sold;
  final QtyMilli other;
  const StockSummaryRow(this.item, {required this.opening, required this.bought, required this.sold, required this.other});

  QtyMilli get closing => QtyMilli(opening.milli + bought.milli - sold.milli + other.milli);
}

/// How the cost of what is left is worked out.
enum StockValuation {
  average('average', 'Average cost'),
  fifo('fifo', 'First in, first out (FIFO)');

  final String value;
  final String label;
  const StockValuation(this.value, this.label);

  static StockValuation fromValue(String? raw) =>
      values.firstWhere((e) => e.value == raw, orElse: () => average);
}
