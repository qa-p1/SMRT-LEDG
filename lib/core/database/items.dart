part of 'ledger_database.dart';

const _kItemColumns = '''
  i.id, i.name, i.sku, i.barcode, i.hsn_sac, i.is_service, i.category, i.unit, i.purchase_price_paise,
  i.sale_price_paise, i.mrp_paise, i.gst_rate_bps, i.cess_rate_bps, i.cess_per_unit_paise, i.tax_kind,
  i.description, i.tracks_stock, i.tracks_batches, i.tracks_serials, i.reorder_level_milli,
  i.reorder_qty_milli, i.group_id, i.variant, i.is_group, i.recipe_makes_milli, i.recipe_extra_paise,
  i.image_base64 != '' AS has_image, i.is_archived, i.version
''';

/// Items, their units, sizes, recipes and prices, and the places they are kept (§4 Phase 4).
extension Items on LedgerDatabase {
  // ---------------------------------------------------------------------------
  // Reading
  // ---------------------------------------------------------------------------

  Map<String, List<ItemUnit>> _unitsOfItems([String? itemId]) {
    final out = <String, List<ItemUnit>>{};
    for (final r in db.select(
      'SELECT * FROM item_units ${itemId == null ? '' : 'WHERE item_id = ?'} ORDER BY holds_milli;',
      [?itemId],
    )) {
      (out[r['item_id'] as String] ??= []).add(ItemUnit(
        unit: r['unit'] as String,
        holds: QtyMilli(r['holds_milli'] as int),
        barcode: r['barcode'] as String,
        salePrice: r['sale_price_paise'] == null ? null : Money.paise(r['sale_price_paise'] as int),
      ));
    }
    return out;
  }

  /// All items by name, with what is there now, in all places or in one.
  List<ItemStock> getItems({String? godownId, bool includeArchived = false}) {
    final units = _unitsOfItems();
    return [
      for (final r in db.select(
        '''
        SELECT $_kItemColumns, COALESCE(s.qty, 0) AS on_hand
        FROM items i LEFT JOIN (
          SELECT item_id, SUM(qty_milli) AS qty FROM stock_moves
          ${godownId == null ? '' : 'WHERE godown_id = ?'} GROUP BY item_id
        ) s ON s.item_id = i.id
        ${includeArchived ? '' : 'WHERE i.is_archived = 0'}
        ORDER BY i.name COLLATE NOCASE;
        ''',
        [?godownId],
      ))
        ItemStock(Item.fromRow(r, units: units[r['id']] ?? const []), QtyMilli(r['on_hand'] as int)),
    ];
  }

  Item? getItem(String id) => db
      .select('SELECT $_kItemColumns FROM items i WHERE i.id = ?;', [id])
      .map((r) => Item.fromRow(r, units: _unitsOfItems(id)[id] ?? const []))
      .firstOrNull;

  String getItemImage(String id) =>
      db.select('SELECT image_base64 FROM items WHERE id = ?;', [id]).firstOrNull?['image_base64'] as String? ?? '';

  /// The item (and unit, or serial number) a scanned or typed code belongs to.
  ({Item item, String unit, String? serial})? findItemByCode(String code) {
    final c = code.trim();
    if (c.isEmpty) return null;
    final own = db.select(
      'SELECT id FROM items WHERE is_archived = 0 AND is_group = 0 AND (barcode = ?1 OR sku = ?1 COLLATE NOCASE) '
      'ORDER BY barcode = ?1 DESC LIMIT 1;',
      [c],
    ).firstOrNull;
    if (own != null) {
      final item = getItem(own['id'] as String)!;
      return (item: item, unit: item.unit, serial: null);
    }
    final unit = db.select(
      'SELECT u.item_id, u.unit FROM item_units u INNER JOIN items i ON i.id = u.item_id '
      'WHERE u.barcode = ? AND i.is_archived = 0 LIMIT 1;',
      [c],
    ).firstOrNull;
    if (unit != null) {
      return (item: getItem(unit['item_id'] as String)!, unit: unit['unit'] as String, serial: null);
    }
    final serial = db.select('SELECT item_id, serial FROM stock_serials WHERE serial = ? LIMIT 1;', [c]).firstOrNull;
    if (serial != null) {
      final item = getItem(serial['item_id'] as String)!;
      return (item: item, unit: item.unit, serial: serial['serial'] as String);
    }
    return null;
  }

  // ---------------------------------------------------------------------------
  // Saving
  // ---------------------------------------------------------------------------

  /// Saves an item and returns its id. [image] is left alone when null and removed when empty.
  String saveItem(Item item, {String? image, List<RecipePart>? recipe}) => _runInTransaction(() {
        final name = item.name.trim();
        if (name.isEmpty) throw const FinancialIntegrityException('Give the item a name.');
        final isNew = item.id.isEmpty;
        final id = isNew ? newUuid() : item.id;
        final before = isNew ? null : _requireRow('items', id, 'item');
        final old = isNew ? null : getItem(id)!;
        _assertItemIsUnique(id, item.copyWith(name: name));
        if (old != null) _assertItemCanChange(old, item);
        final tracks = item.tracksStock && !item.isService && !item.isGroup;
        final nowIso = clock().toIso8601String();
        final row = <String, Object?>{
          'name': name,
          'sku': item.sku.trim(),
          'barcode': item.barcode.trim(),
          'hsn_sac': item.hsn.trim(),
          'is_service': item.isService ? 1 : 0,
          'category': item.category.trim(),
          'unit': item.unit,
          'purchase_price_paise': item.purchasePrice.paise,
          'sale_price_paise': item.salePrice.paise,
          'mrp_paise': item.mrp.paise,
          'gst_rate_bps': item.gstRate.bps,
          'cess_rate_bps': item.cessRate.bps,
          'cess_per_unit_paise': item.cessPerUnit.paise,
          'tax_kind': item.taxKind.value,
          'description': item.description.trim(),
          'tracks_stock': tracks ? 1 : 0,
          'tracks_batches': tracks && item.tracksBatches ? 1 : 0,
          'tracks_serials': tracks && item.tracksSerials ? 1 : 0,
          'reorder_level_milli': item.reorderLevel.milli,
          'reorder_qty_milli': item.reorderQty.milli,
          'group_id': item.groupId,
          'variant': item.variant.trim(),
          'is_group': item.isGroup ? 1 : 0,
          'recipe_makes_milli': item.recipeMakes.milli,
          'recipe_extra_paise': item.recipeExtraCost.paise,
          'image_base64': ?image,
          'version': (before?['version'] as int? ?? 0) + 1,
          'updated_at': nowIso,
          if (isNew) ...{'id': id, 'created_at': nowIso},
        };
        isNew ? _insertRow('items', row) : _updateRow('items', id, row);
        db.execute('DELETE FROM item_units WHERE item_id = ?;', [id]);
        for (final u in item.otherUnits) {
          if (u.holds.milli <= 0 || u.unit == item.unit) {
            throw FinancialIntegrityException('Say how many ${item.unit} are in one ${u.unit}.');
          }
          _insertRow('item_units', {
            'item_id': id,
            'unit': u.unit,
            'holds_milli': u.holds.milli,
            'barcode': u.barcode.trim(),
            'sale_price_paise': u.salePrice?.paise,
          });
        }
        if (recipe != null) _saveRecipe(id, name, recipe);
        if (item.isGroup) _copyGroupToSizes(id);
        if (isNew) {
          _recordRowVersion('item', 'items', id, 'Added');
          recordAuditEvent(eventType: 'ITEM_ADDED', summary: 'Added item $name', entityType: 'item', entityId: id);
        } else {
          _recordRowChange(
            entityType: 'item',
            table: 'items',
            id: id,
            before: before!,
            eventType: 'ITEM_CHANGED',
            summary: 'Changed item $name',
          );
        }
        return id;
      });

  void _assertItemIsUnique(String id, Item item) {
    if (db.select(
      'SELECT 1 FROM items WHERE name = ? COLLATE NOCASE AND id != ? AND is_archived = 0;',
      [item.name, id],
    ).isNotEmpty) {
      throw FinancialIntegrityException('There is already an item called "${item.name}".');
    }
    final sku = item.sku.trim();
    if (sku.isNotEmpty &&
        db.select('SELECT 1 FROM items WHERE sku = ? COLLATE NOCASE AND id != ?;', [sku, id]).isNotEmpty) {
      throw FinancialIntegrityException('The code "$sku" belongs to another item.');
    }
    final codes = [item.barcode.trim(), for (final u in item.otherUnits) u.barcode.trim()]
        .where((c) => c.isNotEmpty)
        .toList();
    if (codes.toSet().length != codes.length) {
      throw const FinancialIntegrityException('Two units cannot share one barcode.');
    }
    for (final c in codes) {
      final other = db.select(
        'SELECT name FROM items WHERE barcode = ?1 AND id != ?2 UNION ALL '
        'SELECT i.name FROM item_units u INNER JOIN items i ON i.id = u.item_id WHERE u.barcode = ?1 AND u.item_id != ?2;',
        [c, id],
      ).firstOrNull;
      if (other != null) throw FinancialIntegrityException('The barcode $c belongs to "${other['name']}".');
    }
  }

  bool _hasStockHistory(String itemId) =>
      db.select('SELECT 1 FROM stock_moves WHERE item_id = ? LIMIT 1;', [itemId]).isNotEmpty;

  void _assertItemCanChange(Item old, Item item) {
    if (_hasStockHistory(old.id)) {
      if (old.unit != item.unit) {
        throw FinancialIntegrityException(
          'The stock of "${old.name}" is counted in ${old.unit}. Add ${item.unit} as another unit instead.',
        );
      }
      if (old.tracksStock && (!item.tracksStock || item.isService || item.isGroup)) {
        throw FinancialIntegrityException('"${old.name}" has stock entries. Archive it instead.');
      }
      if (old.tracksBatches != item.tracksBatches || old.tracksSerials != item.tracksSerials) {
        throw FinancialIntegrityException(
          '"${old.name}" already has stock entries, so batches and serial numbers cannot be switched on or off now.',
        );
      }
    }
    for (final u in old.otherUnits) {
      final now = item.unitOf(u.unit);
      if (now?.holds == u.holds) continue;
      if (db.select(
        'SELECT 1 FROM invoice_items WHERE item_id = ? AND unit = ? LIMIT 1;',
        [old.id, u.unit],
      ).isNotEmpty) {
        throw FinancialIntegrityException(
          'Bills were made with 1 ${u.unit} = ${u.holds.format()} ${old.unit}. Add a unit with another name instead.',
        );
      }
    }
    if (item.isGroup && !old.isGroup &&
        db.select('SELECT 1 FROM invoice_items WHERE item_id = ? LIMIT 1;', [old.id]).isNotEmpty) {
      throw FinancialIntegrityException('"${old.name}" is on bills already. Make a new item with sizes.');
    }
  }

  void _copyGroupToSizes(String groupId) => db.execute(
        '''
        UPDATE items SET
          name = g.name || ' ' || items.variant, hsn_sac = g.hsn_sac, category = g.category, unit = g.unit,
          gst_rate_bps = g.gst_rate_bps, cess_rate_bps = g.cess_rate_bps,
          cess_per_unit_paise = g.cess_per_unit_paise, tax_kind = g.tax_kind
        FROM (SELECT * FROM items WHERE id = ?1) AS g WHERE items.group_id = ?1;
        ''',
        [groupId],
      );

  /// Adds the sizes or colours of a group that are not there yet, with the prices of the group.
  void addSizes(String groupId, List<String> variants) => _runInTransaction(() {
        final group = getItem(groupId)!;
        if (!group.isGroup) throw FinancialIntegrityException('"${group.name}" is not an item with sizes.');
        final have = {
          for (final r in db.select('SELECT variant FROM items WHERE group_id = ?;', [groupId]))
            (r['variant'] as String).toLowerCase(),
        };
        for (final v in variants.map((v) => v.trim()).where((v) => v.isNotEmpty)) {
          if (!have.add(v.toLowerCase())) continue;
          saveItem(Item(
            name: '${group.name} $v',
            hsn: group.hsn,
            category: group.category,
            unit: group.unit,
            purchasePrice: group.purchasePrice,
            salePrice: group.salePrice,
            mrp: group.mrp,
            gstRate: group.gstRate,
            cessRate: group.cessRate,
            cessPerUnit: group.cessPerUnit,
            taxKind: group.taxKind,
            reorderLevel: group.reorderLevel,
            reorderQty: group.reorderQty,
            groupId: groupId,
            variant: v,
          ));
        }
      });

  void archiveItem(String id, {bool archived = true}) => _runInTransaction(() {
        final before = _requireRow('items', id, 'item');
        final name = before['name'];
        if (archived) {
          final left = db.select(
            'SELECT COALESCE(SUM(s.qty_milli), 0) AS q FROM stock_moves s INNER JOIN items i ON i.id = s.item_id '
            'WHERE i.id = ?1 OR i.group_id = ?1;',
            [id],
          ).first['q'] as int;
          if (left != 0) {
            throw FinancialIntegrityException(
              'There are still ${QtyMilli(left).format()} ${before['unit']} of "$name". Set the stock to zero first.',
            );
          }
        } else {
          _assertItemIsUnique(id, getItem(id)!);
        }
        db.execute(
          'UPDATE items SET is_archived = ?1, updated_at = ?2 WHERE id = ?3 OR group_id = ?3;',
          [archived ? 1 : 0, clock().toIso8601String(), id],
        );
        _recordRowChange(
          entityType: 'item',
          table: 'items',
          id: id,
          before: before,
          eventType: archived ? 'ITEM_ARCHIVED' : 'ITEM_RESTORED',
          summary: '${archived ? 'Archived' : 'Brought back'} item $name',
        );
      });

  /// Only for an item that was never used. One with history can be archived.
  void deleteItem(String id) => _runInTransaction(() {
        final item = getItem(id);
        if (item == null) return;
        bool used(String sql) => db.select(sql, [id]).isNotEmpty;
        if (_hasStockHistory(id) ||
            used('SELECT 1 FROM invoice_items WHERE item_id = ? LIMIT 1;') ||
            used('SELECT 1 FROM item_parts WHERE part_id = ? LIMIT 1;') ||
            used('SELECT 1 FROM items WHERE group_id = ? LIMIT 1;')) {
          throw FinancialIntegrityException(
            '"${item.name}" is used in stock, bills or recipes, so it cannot be deleted. Archive it instead.',
          );
        }
        for (final t in const ['item_units', 'item_parts', 'price_list_items', 'item_batches']) {
          db.execute('DELETE FROM $t WHERE item_id = ?;', [id]);
        }
        db.execute('DELETE FROM custom_values WHERE record_id = ?;', [id]);
        db.execute('DELETE FROM items WHERE id = ?;', [id]);
        recordAuditEvent(
          eventType: 'ITEM_DELETED',
          summary: 'Deleted unused item ${item.name}',
          entityType: 'item',
          entityId: id,
        );
      });

  /// Makes items of the goods on earlier bills, so nobody has to type them again. Returns how many.
  /// With stock, old bills are left out unless [oldBillsMoveStock]: what was there before them is not
  /// in the file, so the stock would be wrong. It starts with the opening stock instead.
  int addItemsFromBills({required bool tracksStock, bool oldBillsMoveStock = false}) => _runInTransaction(() {
        final known = {
          for (final r in db.select('SELECT name FROM items;')) (r['name'] as String).toLowerCase(),
        };
        final bought = {for (final l in itemsUsedBefore(forSale: false)) l.name.trim().toLowerCase(): l};
        final sold = {for (final l in itemsUsedBefore(forSale: true)) l.name.trim().toLowerCase(): l};
        var added = 0;
        for (final key in {...sold.keys, ...bought.keys}) {
          if (!known.add(key)) continue;
          final l = sold[key] ?? bought[key]!;
          final id = saveItem(Item(
            name: l.name,
            hsn: l.hsn,
            unit: l.unit.isEmpty ? 'PCS' : l.unit,
            isService: l.hsn.startsWith('99'),
            salePrice: sold[key]?.rate ?? Money.zero,
            purchasePrice: bought[key]?.rate ?? Money.zero,
            gstRate: l.gstRate,
            cessRate: l.cessRate,
            cessPerUnit: l.cessPerUnit,
            taxKind: l.taxKind,
            tracksStock: tracksStock,
          ));
          if (!tracksStock || oldBillsMoveStock) _useItemOnOldBills(id);
          added++;
        }
        return added;
      });

  /// Bills from before the item existed count for it too. Lines in another unit are left alone, as nobody said how many fit in one.
  void _useItemOnOldBills(String itemId) {
    final item = getItem(itemId)!;
    final bills = [
      for (final r in db.select(
        '''
        SELECT DISTINCT invoice_id FROM invoice_items
        WHERE item_id IS NULL AND is_charge = 0 AND unit = ? AND LOWER(TRIM(item_name)) = ?;
        ''',
        [item.unit, item.name.toLowerCase()],
      ))
        r['invoice_id'] as String,
    ];
    db.execute(
      '''
      UPDATE invoice_items SET item_id = ?, main_qty_milli = quantity_milli
      WHERE item_id IS NULL AND is_charge = 0 AND unit = ? AND LOWER(TRIM(item_name)) = ?;
      ''',
      [itemId, item.unit, item.name.toLowerCase()],
    );
    if (item.tracksStock) bills.forEach(_syncStockOfBill);
  }

  int countItemsOnBillsOnly() {
    final known = {for (final r in db.select('SELECT name FROM items;')) (r['name'] as String).toLowerCase()};
    return {
      for (final forSale in const [true, false])
        for (final l in itemsUsedBefore(forSale: forSale))
          if (!known.contains(l.name.trim().toLowerCase())) l.name.trim().toLowerCase(),
    }.length;
  }

  // ---------------------------------------------------------------------------
  // Recipes
  // ---------------------------------------------------------------------------

  List<RecipePart> getRecipe(String itemId) => [
        for (final r in db.select(
          'SELECT p.part_id, p.qty_milli FROM item_parts p INNER JOIN items i ON i.id = p.part_id '
          'WHERE p.item_id = ? ORDER BY i.name COLLATE NOCASE;',
          [itemId],
        ))
          (itemId: r['part_id'] as String, quantity: QtyMilli(r['qty_milli'] as int)),
      ];

  void _saveRecipe(String itemId, String name, List<RecipePart> parts) {
    db.execute('DELETE FROM item_parts WHERE item_id = ?;', [itemId]);
    for (final p in parts) {
      _insertRow('item_parts', {'item_id': itemId, 'part_id': p.itemId, 'qty_milli': p.quantity.milli});
    }
    // Something cannot be made from itself, not even in several steps.
    final loop = db.select(
      '''
      WITH RECURSIVE inside(id) AS (
        SELECT part_id FROM item_parts WHERE item_id = ?1
        UNION SELECT p.part_id FROM item_parts p INNER JOIN inside ON p.item_id = inside.id
      ) SELECT 1 FROM inside WHERE id = ?1;
      ''',
      [itemId],
    );
    if (loop.isNotEmpty) throw FinancialIntegrityException('"$name" cannot be a part of itself.');
  }

  // ---------------------------------------------------------------------------
  // Prices
  // ---------------------------------------------------------------------------

  List<PriceList> getPriceLists() {
    final prices = <String, Map<String, Money>>{};
    for (final r in db.select('SELECT * FROM price_list_items;')) {
      (prices[r['list_id'] as String] ??= {})[r['item_id'] as String] = Money.paise(r['price_paise'] as int);
    }
    return [
      for (final r in db.select('SELECT * FROM price_lists ORDER BY name COLLATE NOCASE;'))
        PriceList(
          id: r['id'] as String,
          name: r['name'] as String,
          adjust: RateBps(r['adjust_bps'] as int),
          prices: prices[r['id']] ?? const {},
        ),
    ];
  }

  String savePriceList(PriceList list) => _runInTransaction(() {
        final name = list.name.trim();
        if (name.isEmpty) throw const FinancialIntegrityException('Give the price list a name.');
        if (list.adjust.bps < -10000) throw const FinancialIntegrityException('A price cannot go below zero.');
        final id = list.id.isEmpty ? newUuid() : list.id;
        if (db.select('SELECT 1 FROM price_lists WHERE name = ? COLLATE NOCASE AND id != ?;', [name, id]).isNotEmpty) {
          throw FinancialIntegrityException('There is already a price list called "$name".');
        }
        list.id.isEmpty
            ? _insertRow('price_lists',
                {'id': id, 'name': name, 'adjust_bps': list.adjust.bps, 'created_at': clock().toIso8601String()})
            : _updateRow('price_lists', id, {'name': name, 'adjust_bps': list.adjust.bps});
        db.execute('DELETE FROM price_list_items WHERE list_id = ?;', [id]);
        for (final e in list.prices.entries) {
          _insertRow('price_list_items', {'list_id': id, 'item_id': e.key, 'price_paise': e.value.paise});
        }
        recordAuditEvent(eventType: 'PRICE_LIST_SAVED', summary: 'Saved price list $name (${list.prices.length} own prices)');
        return id;
      });

  void deletePriceList(String id) => _runInTransaction(() {
        final name = _requireRow('price_lists', id, 'price list')['name'];
        db.execute('UPDATE parties SET price_list_id = NULL WHERE price_list_id = ?;', [id]);
        db.execute('DELETE FROM price_list_items WHERE list_id = ?;', [id]);
        db.execute('DELETE FROM price_lists WHERE id = ?;', [id]);
        recordAuditEvent(eventType: 'PRICE_LIST_DELETED', summary: 'Deleted price list $name');
      });

  PriceList? priceListOf(String partyId) {
    final id = db.select('SELECT price_list_id FROM parties WHERE id = ?;', [partyId]).firstOrNull?['price_list_id'];
    return id == null ? null : getPriceLists().where((l) => l.id == id).firstOrNull;
  }

  void setPriceListOf(String partyId, String? listId) => _runInTransaction(() {
        final before = _requireRow('parties', partyId, 'party');
        if (before['price_list_id'] == listId) return;
        db.execute('UPDATE parties SET price_list_id = ? WHERE id = ?;', [listId, partyId]);
        _recordRowChange(
          entityType: 'party',
          table: 'parties',
          id: partyId,
          before: before,
          eventType: 'PARTY_UPDATED',
          summary: 'Changed the price list of ${before['name']}',
        );
      });

  /// What this party paid (or charged us) for the item last time, for one [ItemUnit] or main unit.
  ({Money rate, String unit, DateTime date, bool isTaxInclusive})? lastPriceFor(
    String itemId,
    String partyId, {
    required bool forSale,
  }) =>
      db
          .select(
            '''
            SELECT it.unit_price_paise, it.unit, i.invoice_date, i.is_tax_inclusive
            FROM invoice_items it INNER JOIN invoices i ON i.id = it.invoice_id
            WHERE it.item_id = ? AND i.party_id = ? AND i.doc_type = ? AND i.deleted_at IS NULL
              AND i.status NOT IN ('cancelled', 'draft')
            ORDER BY i.invoice_date DESC, i.created_at DESC LIMIT 1;
            ''',
            [itemId, partyId, (forSale ? VoucherType.saleInvoice : VoucherType.purchaseBill).value],
          )
          .map((r) => (
                rate: Money.paise(r['unit_price_paise'] as int),
                unit: r['unit'] as String,
                date: DateTime.parse(r['invoice_date'] as String),
                isTaxInclusive: r['is_tax_inclusive'] == 1,
              ))
          .firstOrNull;

  // ---------------------------------------------------------------------------
  // Godowns
  // ---------------------------------------------------------------------------

  List<Godown> getGodowns({bool includeArchived = false}) => [
        for (final r in db.select(
          'SELECT * FROM godowns ${includeArchived ? '' : 'WHERE is_archived = 0'} '
          'ORDER BY is_default DESC, name COLLATE NOCASE;',
        ))
          Godown.fromRow(r),
      ];

  String get defaultGodownId =>
      db.select('SELECT id FROM godowns ORDER BY is_default DESC, created_at LIMIT 1;').first['id'] as String;

  String saveGodown({String? id, required String name, String address = '', bool isDefault = false}) =>
      _runInTransaction(() {
        final n = name.trim();
        if (n.isEmpty) throw const FinancialIntegrityException('Give the godown a name.');
        final godownId = id ?? newUuid();
        if (db.select('SELECT 1 FROM godowns WHERE name = ? COLLATE NOCASE AND id != ?;', [n, godownId]).isNotEmpty) {
          throw FinancialIntegrityException('There is already a place called "$n".');
        }
        if (isDefault) db.execute('UPDATE godowns SET is_default = 0;');
        final row = {'name': n, 'address': address.trim(), if (isDefault) 'is_default': 1};
        id == null
            ? _insertRow('godowns', {...row, 'id': godownId, 'created_at': clock().toIso8601String()})
            : _updateRow('godowns', godownId, row);
        recordAuditEvent(eventType: 'GODOWN_SAVED', summary: 'Saved the godown $n');
        return godownId;
      });

  void archiveGodown(String id, {bool archived = true}) => _runInTransaction(() {
        final row = _requireRow('godowns', id, 'godown');
        if (archived) {
          if (row['is_default'] == 1) {
            throw FinancialIntegrityException('"${row['name']}" is the usual place. Choose another one for that first.');
          }
          final left = db.select(
            'SELECT 1 FROM stock_moves WHERE godown_id = ? GROUP BY item_id HAVING SUM(qty_milli) != 0 LIMIT 1;',
            [id],
          );
          if (left.isNotEmpty) {
            throw FinancialIntegrityException('There is still stock in "${row['name']}". Move it to another place first.');
          }
        }
        db.execute('UPDATE godowns SET is_archived = ? WHERE id = ?;', [archived ? 1 : 0, id]);
        recordAuditEvent(
          eventType: 'GODOWN_ARCHIVED',
          summary: '${archived ? 'Archived' : 'Brought back'} the godown ${row['name']}',
        );
      });
}
