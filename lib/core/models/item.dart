import 'bill_draft.dart';
import 'money.dart';

/// Another unit an item is bought or sold in: 1 BOX = 12 PCS.
class ItemUnit {
  final String unit;

  /// How many of the item's main unit are in one of this one.
  final QtyMilli holds;
  final String barcode;

  /// Null means the usual price times [holds].
  final Money? salePrice;

  const ItemUnit({required this.unit, required this.holds, this.barcode = '', this.salePrice});
}

/// Something the business buys, makes or sells.
class Item {
  final String id;
  final String name;
  final String sku;
  final String barcode;
  final String hsn;
  final bool isService;
  final String category;
  final String unit;
  final List<ItemUnit> otherUnits;
  final Money purchasePrice;
  final Money salePrice;
  final Money mrp;
  final RateBps gstRate;
  final RateBps cessRate;
  final Money cessPerUnit;
  final LineTaxKind taxKind;
  final String description;

  /// Off for services, and for goods the owner does not want to count.
  final bool tracksStock;
  final bool tracksBatches;
  final bool tracksSerials;

  /// Warn when no more than this is left.
  final QtyMilli reorderLevel;

  /// How much to buy then.
  final QtyMilli reorderQty;

  /// The item this one is a size or colour of, and which one ("Red, M").
  final String? groupId;
  final String variant;

  /// Has sizes or colours, so it is not sold itself.
  final bool isGroup;

  /// For items made from others: how many one recipe makes, and what it costs besides its parts.
  final QtyMilli recipeMakes;
  final Money recipeExtraCost;
  final bool hasImage;
  final bool isArchived;
  final int version;

  /// Whether [text] is in the name or a code of this item.
  bool matches(String text) {
    final q = text.trim().toLowerCase();
    return q.isEmpty ||
        [name, sku, barcode, category, hsn].any((t) => t.toLowerCase().contains(q)) ||
        otherUnits.any((u) => u.barcode.contains(q));
  }

  const Item({
    this.id = '',
    required this.name,
    this.sku = '',
    this.barcode = '',
    this.hsn = '',
    this.isService = false,
    this.category = '',
    this.unit = 'PCS',
    this.otherUnits = const [],
    this.purchasePrice = Money.zero,
    this.salePrice = Money.zero,
    this.mrp = Money.zero,
    this.gstRate = RateBps.zero,
    this.cessRate = RateBps.zero,
    this.cessPerUnit = Money.zero,
    this.taxKind = LineTaxKind.taxable,
    this.description = '',
    this.tracksStock = true,
    this.tracksBatches = false,
    this.tracksSerials = false,
    this.reorderLevel = QtyMilli.zero,
    this.reorderQty = QtyMilli.zero,
    this.groupId,
    this.variant = '',
    this.isGroup = false,
    this.recipeMakes = QtyMilli.one,
    this.recipeExtraCost = Money.zero,
    this.hasImage = false,
    this.isArchived = false,
    this.version = 0,
  });

  List<String> get units => [unit, for (final u in otherUnits) u.unit];

  ItemUnit? unitOf(String name) => otherUnits.where((u) => u.unit == name).firstOrNull;

  /// [q] of [name] in the item's main unit. An unknown unit counts as the main one.
  QtyMilli inMainUnit(QtyMilli q, String name) {
    final u = unitOf(name);
    return u == null ? q : QtyMilli((BigInt.from(q.milli) * BigInt.from(u.holds.milli) ~/ BigInt.from(1000)).toInt());
  }

  /// What one [name] costs when one main unit costs [price].
  Money priceIn(String name, Money price) {
    final u = unitOf(name);
    if (u == null) return price;
    return price == salePrice && u.salePrice != null ? u.salePrice! : price.multiplyMilliUnits(u.holds.milli);
  }

  factory Item.fromRow(Map<String, Object?> r, {List<ItemUnit> units = const []}) => Item(
        id: r['id'] as String,
        name: r['name'] as String,
        sku: r['sku'] as String,
        barcode: r['barcode'] as String,
        hsn: r['hsn_sac'] as String,
        isService: r['is_service'] == 1,
        category: r['category'] as String,
        unit: r['unit'] as String,
        otherUnits: units,
        purchasePrice: Money.paise(r['purchase_price_paise'] as int),
        salePrice: Money.paise(r['sale_price_paise'] as int),
        mrp: Money.paise(r['mrp_paise'] as int),
        gstRate: RateBps(r['gst_rate_bps'] as int),
        cessRate: RateBps(r['cess_rate_bps'] as int),
        cessPerUnit: Money.paise(r['cess_per_unit_paise'] as int),
        taxKind: LineTaxKind.fromValue(r['tax_kind'] as String?),
        description: r['description'] as String,
        tracksStock: r['tracks_stock'] == 1,
        tracksBatches: r['tracks_batches'] == 1,
        tracksSerials: r['tracks_serials'] == 1,
        reorderLevel: QtyMilli(r['reorder_level_milli'] as int),
        reorderQty: QtyMilli(r['reorder_qty_milli'] as int),
        groupId: r['group_id'] as String?,
        variant: r['variant'] as String,
        isGroup: r['is_group'] == 1,
        recipeMakes: QtyMilli(r['recipe_makes_milli'] as int),
        recipeExtraCost: Money.paise(r['recipe_extra_paise'] as int),
        hasImage: r['has_image'] == 1,
        isArchived: r['is_archived'] == 1,
        version: r['version'] as int,
      );

  Item copyWith({
    QtyMilli? reorderLevel,
    QtyMilli? reorderQty,
    String? id,
    String? name,
    String? sku,
    String? barcode,
    String? hsn,
    String? category,
    Money? purchasePrice,
    Money? salePrice,
    Money? mrp,
    RateBps? gstRate,
    List<ItemUnit>? otherUnits,
    String? groupId,
    String? variant,
    bool? isGroup,
    bool? tracksStock,
    QtyMilli? recipeMakes,
    Money? recipeExtraCost,
  }) =>
      Item(
        id: id ?? this.id,
        name: name ?? this.name,
        sku: sku ?? this.sku,
        barcode: barcode ?? this.barcode,
        hsn: hsn ?? this.hsn,
        isService: isService,
        category: category ?? this.category,
        unit: unit,
        otherUnits: otherUnits ?? this.otherUnits,
        purchasePrice: purchasePrice ?? this.purchasePrice,
        salePrice: salePrice ?? this.salePrice,
        mrp: mrp ?? this.mrp,
        gstRate: gstRate ?? this.gstRate,
        cessRate: cessRate,
        cessPerUnit: cessPerUnit,
        taxKind: taxKind,
        description: description,
        tracksStock: tracksStock ?? this.tracksStock,
        tracksBatches: tracksBatches,
        tracksSerials: tracksSerials,
        reorderLevel: reorderLevel ?? this.reorderLevel,
        reorderQty: reorderQty ?? this.reorderQty,
        groupId: groupId ?? this.groupId,
        variant: variant ?? this.variant,
        isGroup: isGroup ?? this.isGroup,
        recipeMakes: recipeMakes ?? this.recipeMakes,
        recipeExtraCost: recipeExtraCost ?? this.recipeExtraCost,
        hasImage: hasImage,
        isArchived: isArchived,
        version: version,
      );
}

/// An item with how much of it is there now, everywhere or in the godown asked for.
class ItemStock {
  final Item item;
  final QtyMilli onHand;
  const ItemStock(this.item, this.onHand);

  bool get isOut => item.tracksStock && onHand.milli <= 0;
  bool get isLow =>
      item.tracksStock && item.reorderLevel.milli > 0 && onHand.milli <= item.reorderLevel.milli;
}

class Godown {
  final String id;
  final String name;
  final String address;
  final bool isDefault;
  final bool isArchived;
  const Godown({
    required this.id,
    required this.name,
    this.address = '',
    this.isDefault = false,
    this.isArchived = false,
  });

  factory Godown.fromRow(Map<String, Object?> r) => Godown(
        id: r['id'] as String,
        name: r['name'] as String,
        address: r['address'] as String,
        isDefault: r['is_default'] == 1,
        isArchived: r['is_archived'] == 1,
      );
}

class ItemBatch {
  final String id;
  final String itemId;
  final String batchNo;
  final DateTime? expiry;
  final QtyMilli onHand;
  const ItemBatch({
    required this.id,
    required this.itemId,
    required this.batchNo,
    this.expiry,
    this.onHand = QtyMilli.zero,
  });

  /// A batch can be sold up to and including its last day.
  bool isExpiredOn(DateTime day) =>
      expiry != null &&
      DateTime(expiry!.year, expiry!.month, expiry!.day).isBefore(DateTime(day.year, day.month, day.day));

  factory ItemBatch.fromRow(Map<String, Object?> r) => ItemBatch(
        id: r['id'] as String,
        itemId: r['item_id'] as String,
        batchNo: r['batch_no'] as String,
        expiry: DateTime.tryParse((r['expiry_date'] as String?) ?? ''),
        onHand: QtyMilli((r['on_hand'] as int?) ?? 0),
      );
}

/// Prices for a kind of customer. Items without a price of their own get the usual price, changed by
/// [adjust] (−10% for wholesale).
class PriceList {
  final String id;
  final String name;
  final RateBps adjust;
  final Map<String, Money> prices;
  const PriceList({required this.id, required this.name, this.adjust = RateBps.zero, this.prices = const {}});

  Money priceOf(Item item) =>
      prices[item.id] ?? item.salePrice + item.salePrice.multiplyBps(adjust.bps);
}

/// One part of a recipe: how much of [itemId] goes into one batch.
typedef RecipePart = ({String itemId, QtyMilli quantity});
