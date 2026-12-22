import '../models/bill_draft.dart';
import '../models/item.dart';
import '../models/money.dart';

/// The columns an item list can have, and the headings other apps and people use for them.
enum ItemColumn {
  name('Name', ['name', 'item', 'item name', 'product', 'product name', 'particulars', 'description of goods', 'stock item']),
  sku('Code', ['code', 'sku', 'item code', 'product code', 'part no', 'article']),
  barcode('Barcode', ['barcode', 'ean', 'upc', 'bar code']),
  hsn('HSN or SAC', ['hsn', 'sac', 'hsn code', 'hsn/sac', 'hsn or sac']),
  category('Category', ['category', 'group', 'item group', 'item category', 'under']),
  unit('Unit', ['unit', 'uom', 'units', 'base unit', 'primary unit']),
  salePrice('Sale price', ['sale price', 'selling price', 'price', 'rate', 'sales price', 'sp']),
  purchasePrice('Purchase price', ['purchase price', 'cost', 'cost price', 'buy price', 'buying price', 'cp']),
  mrp('MRP', ['mrp']),
  gst('GST %', ['gst', 'gst %', 'gst rate', 'tax', 'tax rate', 'tax %', 'gst%']),
  stock('Stock', ['stock', 'quantity', 'qty', 'opening stock', 'current stock', 'opening quantity', 'closing stock', 'on hand']),
  reorder('Warn at', ['warn at', 'reorder level', 'min stock', 'minimum stock', 'low stock', 'min qty']);

  final String label;
  final List<String> headings;
  const ItemColumn(this.label, this.headings);
}

/// One line of the file: the item it makes or changes, or what is wrong with it.
class ItemImportRow {
  final int line;
  final Item? item;
  final QtyMilli? stock;
  final String problem;

  /// Imported all the same, but worth a look.
  final String warning;
  const ItemImportRow(this.line, {this.item, this.stock, this.problem = '', this.warning = ''});

  bool get isNew => item != null && item!.id.isEmpty;
}

class ItemImport {
  /// Which column of the file is what, from its first line.
  static Map<ItemColumn, int> guess(List<String> header) {
    final names = [
      for (final h in header) h.toLowerCase().replaceAll(RegExp(r'[^a-z0-9%/ ]'), ' ').replaceAll(RegExp(r' +'), ' ').trim(),
    ];
    final out = <ItemColumn, int>{};
    for (final exact in const [true, false]) {
      for (final c in ItemColumn.values) {
        if (out.containsKey(c)) continue;
        final i = names.indexWhere(
          (n) => !out.containsValue(names.indexOf(n)) && c.headings.any((h) => exact ? n == h : n.contains(h) && h.length > 2),
        );
        if (i >= 0) out[c] = i;
      }
    }
    return out;
  }

  /// "1,200.00", "₹ 1200", "Rs. 1,200/-" and "1200.5" all mean what they look like.
  static String _number(String s) =>
      s.replaceAll(RegExp(r'(rs\.?|inr|₹|/-|,|\s|%)', caseSensitive: false), '');

  /// Reads [rows] below the heading. An item is found again by its code, then its barcode, then its
  /// name; then only the columns that are in the file change.
  static List<ItemImportRow> plan(
    List<List<String>> rows,
    Map<ItemColumn, int> columns,
    List<Item> existing, {
    required bool Function(RateBps) isGstRate,
  }) {
    final byCode = {for (final i in existing) if (i.sku.isNotEmpty) i.sku.toLowerCase(): i};
    final byBarcode = {for (final i in existing) if (i.barcode.isNotEmpty) i.barcode: i};
    final byName = {for (final i in existing) i.name.toLowerCase(): i};
    final seen = <String, int>{};
    final out = <ItemImportRow>[];
    for (final (index, r) in rows.indexed) {
      final line = index + 2;
      String? text(ItemColumn c) {
        final i = columns[c];
        return i == null ? null : (i < r.length ? r[i].trim() : '');
      }

      Item? old;
      final code = text(ItemColumn.sku) ?? '', barcode = text(ItemColumn.barcode) ?? '';
      old = byCode[code.toLowerCase()] ?? byBarcode[barcode] ?? byName[(text(ItemColumn.name) ?? '').toLowerCase()];
      final name = (text(ItemColumn.name) ?? '').isEmpty ? old?.name ?? '' : text(ItemColumn.name)!;
      ItemImportRow bad(String why) => ItemImportRow(line, problem: why);
      if (name.isEmpty) {
        out.add(bad('No name'));
        continue;
      }
      final twice = seen[name.toLowerCase()];
      if (twice != null) {
        out.add(bad('"$name" is on line $twice already'));
        continue;
      }
      String? wrong;
      Money? money(ItemColumn c) {
        final t = text(c);
        if (t == null || t.isEmpty) return null;
        final m = Money.tryParse(_number(t));
        if (m == null || m.isNegative) wrong ??= '${c.label} "$t" is not an amount';
        return m;
      }

      QtyMilli? quantity(ItemColumn c) {
        final t = text(c);
        if (t == null || t.isEmpty) return null;
        // "120 PCS"
        final m = QtyMilli.tryParse(_number(t).replaceAll(RegExp(r'[A-Za-z.]+$'), ''));
        if (m == null) wrong ??= '${c.label} "$t" is not a number';
        return m;
      }

      RateBps? gst;
      final gstText = text(ItemColumn.gst);
      if (gstText != null && gstText.isNotEmpty) {
        final digits = RegExp(r'\d+(\.\d+)?').firstMatch(gstText)?[0];
        gst = digits == null ? RateBps.zero : RateBps.tryParse(digits)!;
      }
      final unitText = (text(ItemColumn.unit) ?? '').toUpperCase();
      final unit = unitText.isEmpty ? old?.unit ?? 'PCS' : _units[unitText] ?? unitText.split(RegExp(r'[-( ]')).first;
      final hsn = (text(ItemColumn.hsn) ?? old?.hsn ?? '').replaceAll(RegExp(r'\.0$|\s'), '');
      final sale = money(ItemColumn.salePrice), buy = money(ItemColumn.purchasePrice), mrp = money(ItemColumn.mrp);
      final stock = quantity(ItemColumn.stock), reorder = quantity(ItemColumn.reorder);
      if (wrong != null) {
        out.add(bad(wrong!));
        continue;
      }
      seen[name.toLowerCase()] = line;
      out.add(ItemImportRow(
        line,
        stock: stock == null || stock.milli <= 0 ? null : stock,
        warning: gst != null && !isGstRate(gst) ? '${gst.format()} is not a GST rate today' : '',
        item: Item(
          id: old?.id ?? '',
          name: name,
          sku: code.isEmpty ? old?.sku ?? '' : code,
          barcode: barcode.isEmpty ? old?.barcode ?? '' : barcode,
          hsn: hsn,
          isService: old?.isService ?? hsn.startsWith('99'),
          category: text(ItemColumn.category) ?? old?.category ?? '',
          unit: unit,
          otherUnits: old?.otherUnits ?? const [],
          purchasePrice: buy ?? old?.purchasePrice ?? Money.zero,
          salePrice: sale ?? old?.salePrice ?? Money.zero,
          mrp: mrp ?? old?.mrp ?? Money.zero,
          gstRate: gst ?? old?.gstRate ?? RateBps.zero,
          cessRate: old?.cessRate ?? RateBps.zero,
          cessPerUnit: old?.cessPerUnit ?? Money.zero,
          taxKind: old?.taxKind ?? LineTaxKind.taxable,
          description: old?.description ?? '',
          tracksStock: old?.tracksStock ?? true,
          tracksBatches: old?.tracksBatches ?? false,
          tracksSerials: old?.tracksSerials ?? false,
          reorderLevel: reorder ?? old?.reorderLevel ?? QtyMilli.zero,
          reorderQty: old?.reorderQty ?? QtyMilli.zero,
          groupId: old?.groupId,
          variant: old?.variant ?? '',
          isGroup: old?.isGroup ?? false,
          recipeMakes: old?.recipeMakes ?? QtyMilli.one,
          recipeExtraCost: old?.recipeExtraCost ?? Money.zero,
        ),
      ));
    }
    return out;
  }

  /// "Pieces" and "nos." as the app writes them.
  static String unitName(String raw) {
    final s = raw.trim().toUpperCase().replaceAll(RegExp(r'\.$'), '');
    return s.isEmpty ? 'PCS' : _units[s] ?? s.split(RegExp(r'[-( ]')).first;
  }

  static const _units = {
    'PIECE': 'PCS', 'PIECES': 'PCS', 'PC': 'PCS', 'NUMBERS': 'NOS', 'NUMBER': 'NOS', 'NO': 'NOS',
    'KILOGRAM': 'KG', 'KILOGRAMS': 'KG', 'KGS': 'KG', 'GRAM': 'GM', 'GRAMS': 'GM', 'GMS': 'GM',
    'LITRE': 'LTR', 'LITRES': 'LTR', 'LITER': 'LTR', 'L': 'LTR', 'BOXES': 'BOX', 'BAGS': 'BAG',
    'METRE': 'MTR', 'METER': 'MTR', 'METERS': 'MTR', 'PACKET': 'PKT', 'PACKETS': 'PKT', 'PACK': 'PKT',
    'DOZEN': 'DOZ', 'DZN': 'DOZ', //
  };
}
