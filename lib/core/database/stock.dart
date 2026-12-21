part of 'ledger_database.dart';

/// What was there before a change, to refuse one that sells more than there is.
typedef _StockKey = (String itemId, String godownId, String? batchId);

/// Stock: movements from bills and stock papers, and what it all cost (§4 Phase 4).
///
/// Movements are never edited by hand. They are written again from the bill or paper they belong to
/// whenever that changes, like the journal lines of an entry.
extension Stock on LedgerDatabase {
  static String _dayText(DateTime d) => DateHelpers.isoDate.format(d);

  // ---------------------------------------------------------------------------
  // Movements
  // ---------------------------------------------------------------------------

  int _onHand(_StockKey k) => db.select(
        'SELECT COALESCE(SUM(qty_milli), 0) AS q FROM stock_moves WHERE item_id = ? AND godown_id = ? '
        '${k.$3 == null ? '' : 'AND batch_id = ?'};',
        [k.$1, k.$2, ?k.$3],
      ).first['q'] as int;

  void _touchStock(String itemId, String godownId, String? batchId) {
    for (final k in <_StockKey>{(itemId, godownId, null), (itemId, godownId, batchId)}) {
      _stockBefore.putIfAbsent(k, () => _onHand(k));
    }
  }

  void _dropMoves(String column, String id) {
    for (final r in db.select('SELECT * FROM stock_moves WHERE $column = ?;', [id])) {
      _touchStock(r['item_id'] as String, r['godown_id'] as String, r['batch_id'] as String?);
      for (final s in db.select('SELECT serial FROM stock_serials WHERE move_id = ?;', [r['id']])) {
        _touchedSerials.add((r['item_id'] as String, s['serial'] as String));
      }
      db.execute('DELETE FROM stock_serials WHERE move_id = ?;', [r['id']]);
    }
    db.execute('DELETE FROM stock_moves WHERE $column = ?;', [id]);
  }

  void _addMove({
    required int seq,
    required String itemId,
    required String godownId,
    required DateTime day,
    required StockMoveKind kind,
    required int quantity,
    Money? cost,
    String? batchId,
    List<String> serials = const [],
    String? billId,
    String? sourceBillId,
    String? paperId,
  }) {
    if (quantity == 0) return;
    _touchStock(itemId, godownId, batchId);
    final id = newUuid();
    _insertRow('stock_moves', {
      'id': id,
      'seq': seq,
      'item_id': itemId,
      'godown_id': godownId,
      'batch_id': batchId,
      'day': _dayText(day),
      'kind': kind.value,
      'qty_milli': quantity,
      'cost_paise': cost?.paise,
      'invoice_id': billId,
      'source_invoice_id': sourceBillId,
      'paper_id': paperId,
    });
    for (final s in serials) {
      _touchedSerials.add((itemId, s));
      _insertRow('stock_serials', {'move_id': id, 'item_id': itemId, 'serial': s});
    }
  }

  /// Runs at the end of every change. With "sell without stock" switched off, nothing may go below
  /// zero that was not below zero already. A serial number is one thing, so it is there once or not.
  void _checkStock() {
    if (_stockBefore.isEmpty && _touchedSerials.isEmpty) return;
    final allowed = getBusinessProfile().allowNegativeStock;
    if (!allowed) {
      for (final MapEntry(key: k, value: before) in _stockBefore.entries) {
        final after = _onHand(k);
        if (after >= 0 || after >= before) continue;
        final item = getItem(k.$1)!;
        final places = getGodowns(includeArchived: true);
        final where = places.length > 1 ? ' in ${places.firstWhere((g) => g.id == k.$2).name}' : '';
        final batch = k.$3 == null
            ? ''
            : ' of batch ${db.select('SELECT batch_no FROM item_batches WHERE id = ?;', [k.$3]).first['batch_no']}';
        throw FinancialIntegrityException(
          'Not enough "${item.name}"$batch$where: ${QtyMilli(before).format()} ${item.unit} there, '
          '${QtyMilli(before - after).format()} needed.',
        );
      }
    }
    for (final (itemId, serial) in _touchedSerials) {
      final there = db.select(
        '''
        SELECT COALESCE(SUM(CASE WHEN m.qty_milli > 0 THEN 1 ELSE -1 END), 0) AS n
        FROM stock_serials s INNER JOIN stock_moves m ON m.id = s.move_id
        WHERE s.item_id = ? AND s.serial = ?;
        ''',
        [itemId, serial],
      ).first['n'] as int;
      if (there > 1) {
        throw FinancialIntegrityException('Serial number $serial of "${getItem(itemId)!.name}" is in stock already.');
      }
      if (there < (allowed ? -1 : 0)) {
        throw FinancialIntegrityException('Serial number $serial of "${getItem(itemId)!.name}" is not in stock.');
      }
    }
  }

  String? _batchIdFor(Item item, String batchNo, DateTime? expiry, {required bool comesIn}) {
    if (!item.tracksBatches) return null;
    final no = batchNo.trim();
    if (no.isEmpty) throw FinancialIntegrityException('Choose the batch of "${item.name}".');
    final old = db.select(
      'SELECT id, expiry_date FROM item_batches WHERE item_id = ? AND batch_no = ? COLLATE NOCASE;',
      [item.id, no],
    ).firstOrNull;
    if (old != null) {
      final known = DateTime.tryParse((old['expiry_date'] as String?) ?? '');
      if (comesIn && expiry != null && known == null) {
        _updateRow('item_batches', old['id'] as String, {'expiry_date': _dayText(expiry)});
      } else if (comesIn && expiry != null && !DateHelpers.isSameDay(expiry, known!)) {
        throw FinancialIntegrityException(
          'Batch $no of "${item.name}" expires on ${DateHelpers.shortDate.format(known)}. A batch has one expiry date.',
        );
      }
      return old['id'] as String;
    }
    final id = newUuid();
    _insertRow('item_batches', {
      'id': id,
      'item_id': item.id,
      'batch_no': no,
      'expiry_date': expiry == null ? null : _dayText(expiry),
      'created_at': clock().toIso8601String(),
    });
    return id;
  }

  void _assertSerials(Item item, int quantity, List<String> serials) {
    if (!item.tracksSerials) return;
    if (serials.toSet().length != serials.length) {
      throw FinancialIntegrityException('A serial number of "${item.name}" is entered twice.');
    }
    if (serials.length * 1000 != quantity.abs()) {
      throw FinancialIntegrityException(
        '"${item.name}" needs a serial number for each piece: ${QtyMilli(quantity.abs()).format()} pieces, '
        '${serials.length} ${serials.length == 1 ? 'number' : 'numbers'}.',
      );
    }
  }

  /// Writes the movements of a bill again from its lines, or removes them when it is not in force.
  ///
  /// Goods sent on a challan are out from that day. When the bill for them is made, the bill takes the
  /// movement over, on the day of the challan, and the challan keeps only what is not billed yet.
  void _syncStockOfBill(String billId) {
    final seq = db.select('SELECT MIN(seq) AS s FROM stock_moves WHERE invoice_id = ?;', [billId]).first['s'] as int?;
    _dropMoves('invoice_id', billId);
    final bill = getInvoiceById(billId);
    if (bill == null) return;
    final source = bill.sourceDocId == null ? null : getInvoiceById(bill.sourceDocId!);
    final fromChallan = bill.invoiceType == VoucherType.saleInvoice &&
        source?.invoiceType == VoucherType.deliveryChallan &&
        source!.deletedAt == null &&
        !source.isCancelled;
    final direction = bill.invoiceType.stockDirection;
    if (direction != 0 && !bill.isDraft && !bill.isCancelled && bill.deletedAt == null) {
      _addMovesOfBill(bill, seq ?? _nextEntrySeq(), direction, day: fromChallan ? source.invoiceDate : bill.invoiceDate);
    }
    if (fromChallan) _syncStockOfBill(source.id);
  }

  void _addMovesOfBill(Invoice bill, int seq, int direction, {required DateTime day}) {
    final stocked = {
      for (final id in {for (final l in bill.items) ?l.itemId}) id: ?getItem(id),
    }..removeWhere((_, i) => !i.tracksStock);
    if (stocked.isEmpty) return;
    final comesIn = direction > 0;
    final isPurchase = bill.invoiceType == VoucherType.purchaseBill;
    final kind = switch (bill.invoiceType) {
      VoucherType.purchaseBill => StockMoveKind.purchase,
      VoucherType.salesReturn => StockMoveKind.saleReturn,
      VoucherType.purchaseReturn => StockMoveKind.purchaseReturn,
      VoucherType.deliveryChallan => StockMoveKind.challan,
      _ => StockMoveKind.sale,
    };

    // What the goods cost us: their value, GST we cannot claim, and their part of freight and packing.
    Money costOf(InvoiceLineItem l) => bill.itc == ItcStatus.eligible ? l.taxableValue : l.taxableValue + l.totalTax;
    final charges = bill.items.where((l) => l.isCharge).fold(Money.zero, (t, l) => t + costOf(l));
    final shares = BillTotals.share(charges, [for (final l in bill.items) l.isCharge ? Money.zero : l.taxableValue]);

    final billed = <(String item, String batch), int>{};
    final billedSerials = <String>{};
    if (kind == StockMoveKind.challan) {
      for (final r in db.select(
        '''
        SELECT it.item_id, it.batch_no, COALESCE(it.main_qty_milli, it.quantity_milli) AS q, it.serials
        FROM invoice_items it INNER JOIN invoices i ON i.id = it.invoice_id
        WHERE i.source_doc_id = ? AND i.doc_type = 'sale_invoice' AND i.deleted_at IS NULL
          AND i.status NOT IN ('cancelled', 'draft') AND it.item_id IS NOT NULL;
        ''',
        [bill.id],
      )) {
        final k = (r['item_id'] as String, (r['batch_no'] as String).toLowerCase());
        billed[k] = (billed[k] ?? 0) + (r['q'] as int);
        billedSerials.addAll((r['serials'] as String).split('\n'));
      }
    }

    for (final (i, l) in bill.items.indexed) {
      final item = stocked[l.itemId];
      if (item == null || l.isCharge) continue;
      var quantity = item.inMainUnit(l.quantity, l.unit).milli;
      _assertSerials(item, quantity, l.serials);
      var serials = l.serials;
      if (kind == StockMoveKind.challan) {
        final k = (item.id, l.batchNo.toLowerCase());
        final done = min(quantity, billed[k] ?? 0);
        billed[k] = (billed[k] ?? 0) - done;
        quantity -= done;
        serials = [for (final s in l.serials) if (!billedSerials.contains(s)) s];
      }
      _addMove(
        seq: seq,
        itemId: item.id,
        godownId: bill.godownId ?? defaultGodownId,
        day: day,
        kind: kind,
        quantity: quantity * direction,
        cost: isPurchase ? costOf(l) + shares[i] : null,
        batchId: _batchIdFor(item, l.batchNo, l.batchExpiry, comesIn: comesIn),
        serials: serials,
        billId: bill.id,
        sourceBillId: bill.sourceDocId,
      );
    }
  }

  bool _movesStock(Invoice bill) =>
      db.select('SELECT 1 FROM stock_moves WHERE invoice_id = ? LIMIT 1;', [bill.id]).isNotEmpty;

  // ---------------------------------------------------------------------------
  // Stock papers: opening stock, adjustments, transfers, production, counts
  // ---------------------------------------------------------------------------

  /// Saves a stock paper and returns its id.
  ///
  /// A [StockPaperKind.count] gives what was counted; the difference with what the app thought is
  /// booked. For [StockPaperKind.production] the first line is what was made, the others are the parts
  /// used, and [extraCost] is what the work cost besides them.
  String saveStockPaper({
    required StockPaperKind kind,
    required DateTime date,
    required List<StockLine> lines,
    String? godownId,
    String? toGodownId,
    String reason = '',
    Money extraCost = Money.zero,
  }) =>
      _runInTransaction(() {
        if (lines.isEmpty) throw const FinancialIntegrityException('Add at least one item.');
        _assertDateNotLocked(date);
        final from = godownId ?? defaultGodownId;
        if (kind == StockPaperKind.transfer && (toGodownId == null || toGodownId == from)) {
          throw const FinancialIntegrityException('Choose another place to move the goods to.');
        }
        final id = newUuid();
        final number = 'STK/${'${(db.select('SELECT COUNT(*) AS n FROM stock_papers;').first['n'] as int) + 1}'.padLeft(4, '0')}';
        final nowIso = clock().toIso8601String();
        _insertRow('stock_papers', {
          'id': id,
          'doc_no': number,
          'kind': kind.value,
          'paper_date': date.toIso8601String(),
          'godown_id': from,
          'to_godown_id': toGodownId,
          'reason': reason.trim(),
          'lines_json': '[]',
          'extra_paise': extraCost.paise,
          'created_by': _activeProfileName,
          'created_at': nowIso,
          'updated_at': nowIso,
        });
        final seq = _nextEntrySeq();
        final saved = <StockLine>[];

        void move(StockLine l, int quantity, StockMoveKind why, {Money? cost, String? place, String? toPlace}) {
          final item = getItem(l.itemId)!;
          if (!item.tracksStock) throw FinancialIntegrityException('The stock of "${item.name}" is not counted.');
          _assertSerials(item, quantity, l.serials);
          final at = place ?? from;
          final parts = item.tracksBatches && l.batchNo.trim().isEmpty && quantity < 0
              ? [for (final (b, q) in _oldestBatches(item, at, -quantity)) (b, -q)]
              : [(_batchIdFor(item, l.batchNo, l.batchExpiry, comesIn: quantity > 0), quantity)];
          for (final (batchId, q) in parts) {
            _addMove(
              seq: seq,
              itemId: item.id,
              godownId: at,
              day: date,
              kind: why,
              quantity: q,
              cost: cost,
              batchId: batchId,
              serials: l.serials,
              paperId: id,
            );
            if (toPlace != null) {
              _addMove(
                seq: seq,
                itemId: item.id,
                godownId: toPlace,
                day: date,
                kind: why,
                quantity: -q,
                batchId: batchId,
                serials: l.serials,
                paperId: id,
              );
            }
          }
        }

        for (final (i, l) in lines.indexed) {
          final q = l.quantity.milli;
          Money? costOf(int quantity) => l.unitCost?.multiplyMilliUnits(quantity);
          switch (kind) {
            case StockPaperKind.opening:
              if (q <= 0) throw const FinancialIntegrityException('Opening stock is above zero.');
              move(l, q, StockMoveKind.opening, cost: costOf(q));
              saved.add(l);
            case StockPaperKind.adjustment:
              if (q == 0) throw const FinancialIntegrityException('Say how many to add or take away.');
              move(l, q, StockMoveKind.adjust, cost: q > 0 ? costOf(q) : null);
              saved.add(l);
            case StockPaperKind.transfer:
              if (q <= 0) throw const FinancialIntegrityException('Say how many to move.');
              move(l, -q, StockMoveKind.transfer, toPlace: toGodownId);
              saved.add(l);
            case StockPaperKind.production:
              if (q <= 0) throw const FinancialIntegrityException('Every quantity must be above zero.');
              if (i > 0) move(l, -q, StockMoveKind.use);
              saved.add(l);
            case StockPaperKind.count:
              final item = getItem(l.itemId)!;
              final batch = _batchIdFor(item, l.batchNo, l.batchExpiry, comesIn: true);
              final expected = db.select(
                'SELECT COALESCE(SUM(qty_milli), 0) AS q FROM stock_moves WHERE item_id = ? AND godown_id = ? '
                'AND day <= ? ${batch == null ? '' : 'AND batch_id = ?'};',
                [l.itemId, from, _dayText(date), ?batch],
              ).first['q'] as int;
              if (item.tracksSerials && q != expected) {
                throw FinancialIntegrityException(
                  '"${item.name}" is kept by serial number. Add or take away the missing numbers with an adjustment.',
                );
              }
              if (q != expected) move(l, q - expected, StockMoveKind.count);
              saved.add(StockLine(
                itemId: l.itemId,
                quantity: l.quantity,
                batchNo: l.batchNo,
                batchExpiry: l.batchExpiry,
                expected: QtyMilli(expected),
              ));
          }
        }
        if (kind == StockPaperKind.production) {
          // After its parts, so that it can cost what they cost.
          move(lines.first, lines.first.quantity.milli, StockMoveKind.make, cost: extraCost);
        }
        _updateRow('stock_papers', id, {'lines_json': jsonEncode([for (final l in saved) l.toJson()])});
        recordAuditEvent(
          eventType: 'STOCK_CHANGED',
          summary: '${kind.label} $number: ${lines.length == 1 ? getItem(lines.single.itemId)!.name : '${lines.length} items'}'
              '${reason.trim().isEmpty ? '' : ' (${reason.trim()})'}',
          entityType: 'stock_paper',
          entityId: id,
        );
        return id;
      });

  /// The batches to take [quantity] from: the one that expires first goes first. When there is not
  /// enough, the rest comes from the last one, and [_checkStock] decides whether that is allowed.
  List<(String batchId, int quantity)> _oldestBatches(Item item, String godownId, int quantity) {
    final out = <(String, int)>[];
    var left = quantity;
    final batches = getBatches(item.id, godownId: godownId);
    for (final b in batches) {
      if (left == 0) break;
      final q = min(left, b.onHand.milli);
      out.add((b.id, q));
      left -= q;
    }
    if (left > 0) {
      if (out.isEmpty) throw FinancialIntegrityException('There is no batch of "${item.name}" here.');
      out.last = (out.last.$1, out.last.$2 + left);
    }
    return out;
  }

  /// A stock paper is not edited. A wrong one is cancelled and made again, and both stay visible.
  void cancelStockPaper(String id) => _runInTransaction(() {
        final p = _requireRow('stock_papers', id, 'stock paper');
        if (p['is_cancelled'] == 1) return;
        _assertDateNotLocked(DateTime.parse(p['paper_date'] as String));
        _dropMoves('paper_id', id);
        _updateRow('stock_papers', id, {'is_cancelled': 1, 'updated_at': clock().toIso8601String()});
        recordAuditEvent(
          eventType: 'STOCK_PAPER_CANCELLED',
          summary: 'Cancelled ${StockPaperKind.fromValue(p['kind'] as String).label.toLowerCase()} ${p['doc_no']}',
          entityType: 'stock_paper',
          entityId: id,
        );
      });

  /// Sets what was there of one item in one place when counting began, in place of what was set before.
  void setOpeningStock(String itemId, {String? godownId, required DateTime date, required List<StockLine> lines}) =>
      _runInTransaction(() {
        final place = godownId ?? defaultGodownId;
        for (final p in getStockPapers(kind: StockPaperKind.opening, itemId: itemId)) {
          if (!p.isCancelled && p.godownId == place) cancelStockPaper(p.id);
        }
        if (lines.isEmpty) return;
        saveStockPaper(kind: StockPaperKind.opening, date: date, godownId: place, lines: lines);
      });

  List<StockPaper> getStockPapers({StockPaperKind? kind, String? itemId, int? limit}) => [
        for (final r in db.select(
          '''
          SELECT * FROM stock_papers
          WHERE (?1 IS NULL OR kind = ?1) AND (?2 IS NULL OR instr(lines_json, ?2) > 0)
          ORDER BY paper_date DESC, created_at DESC ${limit == null ? '' : 'LIMIT $limit'};
          ''',
          [kind?.value, itemId],
        ))
          StockPaper(
            id: r['id'] as String,
            docNo: r['doc_no'] as String,
            kind: StockPaperKind.fromValue(r['kind'] as String?),
            date: DateTime.parse(r['paper_date'] as String),
            godownId: r['godown_id'] as String,
            toGodownId: r['to_godown_id'] as String?,
            reason: r['reason'] as String,
            lines: [
              for (final l in jsonDecode(r['lines_json'] as String) as List)
                StockLine.fromJson((l as Map).cast<String, Object?>()),
            ],
            extraCost: Money.paise(r['extra_paise'] as int),
            isCancelled: r['is_cancelled'] == 1,
            createdBy: r['created_by'] as String,
          ),
      ];

  // ---------------------------------------------------------------------------
  // What is there
  // ---------------------------------------------------------------------------

  Map<String, QtyMilli> getStockByGodown(String itemId) => {
        for (final r in db.select(
          'SELECT godown_id, SUM(qty_milli) AS q FROM stock_moves WHERE item_id = ? GROUP BY godown_id;',
          [itemId],
        ))
          r['godown_id'] as String: QtyMilli(r['q'] as int),
      };

  /// Batches of an item, the one that expires first on top. Empty ones only when asked for.
  List<ItemBatch> getBatches(String itemId, {String? godownId, bool includeEmpty = false}) => [
        for (final r in db.select(
          '''
          SELECT b.*, COALESCE((
            SELECT SUM(m.qty_milli) FROM stock_moves m
            WHERE m.batch_id = b.id AND m.item_id = b.item_id ${godownId == null ? '' : 'AND m.godown_id = ?2'}
          ), 0) AS on_hand
          FROM item_batches b WHERE b.item_id = ?1
          ORDER BY b.expiry_date IS NULL, b.expiry_date, b.created_at;
          ''',
          [itemId, ?godownId],
        ))
          if (includeEmpty || (r['on_hand'] as int) > 0) ItemBatch.fromRow(r),
      ];

  /// Batches of all items that expire up to [until] and are still there.
  List<(Item, ItemBatch)> getExpiringBatches(DateTime until) => [
        for (final r in db.select(
          '''
          SELECT b.*, SUM(m.qty_milli) AS on_hand FROM item_batches b
          INNER JOIN stock_moves m ON m.batch_id = b.id
          WHERE b.expiry_date IS NOT NULL AND b.expiry_date <= ?
          GROUP BY b.id HAVING SUM(m.qty_milli) > 0 ORDER BY b.expiry_date;
          ''',
          [_dayText(until)],
        ))
          (getItem(r['item_id'] as String)!, ItemBatch.fromRow(r)),
      ];

  List<String> getSerialsInStock(String itemId, {String? godownId}) => [
        for (final r in db.select(
          '''
          SELECT s.serial FROM stock_serials s INNER JOIN stock_moves m ON m.id = s.move_id
          WHERE s.item_id = ?1 ${godownId == null ? '' : 'AND m.godown_id = ?2'}
          GROUP BY s.serial HAVING SUM(CASE WHEN m.qty_milli > 0 THEN 1 ELSE -1 END) > 0
          ORDER BY s.serial;
          ''',
          [itemId, ?godownId],
        ))
          r['serial'] as String,
      ];

  /// Where a serial number has been, oldest first.
  List<StockMove> getSerialHistory(String itemId, String serial) => _moves(
        "m.item_id = ? AND m.id IN (SELECT move_id FROM stock_serials WHERE item_id = m.item_id AND serial = ?)",
        [itemId, serial],
      );

  /// All movements of an item, oldest first.
  List<StockMove> getStockMoves(String itemId, {String? godownId}) =>
      _moves('m.item_id = ? ${godownId == null ? '' : 'AND m.godown_id = ?'}', [itemId, ?godownId]);

  List<StockMove> _moves(String where, List<Object?> args) => [
        for (final r in db.select(
          '''
          SELECT m.*, b.batch_no, COALESCE(i.invoice_no, p.doc_no) AS doc_no,
            COALESCE(pa.name, p.reason) AS about
          FROM stock_moves m LEFT JOIN item_batches b ON b.id = m.batch_id
          LEFT JOIN invoices i ON i.id = m.invoice_id LEFT JOIN parties pa ON pa.id = i.party_id
          LEFT JOIN stock_papers p ON p.id = m.paper_id
          WHERE $where ORDER BY m.day, m.seq, m.qty_milli DESC;
          ''',
          args,
        ))
          StockMove.fromRow(r),
      ];

  // ---------------------------------------------------------------------------
  // What it cost
  // ---------------------------------------------------------------------------

  StockValuation get stockValuation => StockValuation.fromValue(getSetting('stock_valuation'));

  void setStockValuation(StockValuation v) => setSetting('stock_valuation', v.value);

  bool get _hasStock => db.select('SELECT 1 FROM stock_moves LIMIT 1;').isNotEmpty;

  /// Works through all movements up to [until]. [on] asks for the total value on certain days.
  StockCosts getStockCosts({DateTime? until, List<DateTime> on = const []}) {
    final usual = {
      for (final r in db.select('SELECT id, purchase_price_paise FROM items;'))
        r['id'] as String: Money.paise(r['purchase_price_paise'] as int),
    };
    return StockCosts(stockValuation, usualCost: (id) => usual[id] ?? Money.zero)
      ..run(
        [
          for (final r in db.select(
            "SELECT * FROM stock_moves WHERE kind != 'transfer' ${until == null ? '' : 'AND day <= ?'} "
            'ORDER BY seq, qty_milli;',
            [if (until != null) _dayText(until)],
          ))
            StockMove.fromRow(r),
        ],
        on: on,
      );
  }

  /// Opening and closing stock for a profit and loss account. Opening stock typed in during the
  /// period counts as opening, so the first year comes out right.
  ({Money opening, Money closing}) getStockForPeriod({DateTime? from, DateTime? to}) {
    if (!_hasStock) return (opening: Money.zero, closing: Money.zero);
    final dayBefore = from == null ? null : DateTime(from.year, from.month, from.day - 1);
    final costs = getStockCosts(until: to, on: [?dayBefore]);
    final typedIn = costs.openings.entries
        .where((e) => dayBefore == null || e.key.isAfter(dayBefore))
        .fold(Money.zero, (t, e) => t + e.value);
    return (opening: (costs.valueOn[dayBefore] ?? Money.zero) + typedIn, closing: costs.total);
  }

  Money getOpeningStockValue({DateTime? until}) => !_hasStock
      ? Money.zero
      : getStockCosts(until: until).openings.values.fold(Money.zero, (t, v) => t + v);

  // ---------------------------------------------------------------------------
  // Reports
  // ---------------------------------------------------------------------------

  /// What is there at the end of [asOf] and what it cost, by name. In one [godownId] it is valued at the
  /// average cost of the item.
  List<StockValueRow> getStockValue({DateTime? asOf, String? godownId}) {
    final costs = getStockCosts(until: asOf);
    final here = godownId == null
        ? null
        : {
            for (final r in db.select(
              'SELECT item_id, SUM(qty_milli) AS q FROM stock_moves WHERE godown_id = ? AND day <= ? GROUP BY item_id;',
              [godownId, _dayText(asOf ?? DateTime(9999))],
            ))
              r['item_id'] as String: r['q'] as int,
          };
    return [
      for (final s in getItems(includeArchived: true))
        if (costs.stockOf(s.item.id) case (:final quantity, :final value)
            when here == null ? quantity.milli != 0 || !value.isZero : (here[s.item.id] ?? 0) != 0)
          here == null
              ? StockValueRow(s.item, quantity, value)
              : StockValueRow(
                  s.item,
                  QtyMilli(here[s.item.id]!),
                  quantity.milli == 0
                      ? Money.zero
                      : Money.paise(Money.roundHalfUpBigInt(
                          BigInt.from(value.paise) * BigInt.from(here[s.item.id]!) * BigInt.from(quantity.milli.sign),
                          BigInt.from(quantity.milli.abs()),
                        )),
                ),
    ];
  }

  List<StockSummaryRow> getStockSummary(DateTime from, DateTime to, {String? godownId}) {
    final rows = {
      for (final r in db.select(
        '''
        SELECT item_id,
          SUM(CASE WHEN day < ?1 THEN qty_milli ELSE 0 END) AS opening,
          SUM(CASE WHEN day >= ?1 AND kind IN ('purchase', 'purchase_return') THEN qty_milli ELSE 0 END) AS bought,
          SUM(CASE WHEN day >= ?1 AND kind IN ('sale', 'challan', 'sale_return') THEN -qty_milli ELSE 0 END) AS sold,
          SUM(CASE WHEN day >= ?1 AND kind NOT IN ('purchase', 'purchase_return', 'sale', 'challan', 'sale_return')
            THEN qty_milli ELSE 0 END) AS other
        FROM stock_moves WHERE day <= ?2 ${godownId == null ? '' : 'AND godown_id = ?3'} GROUP BY item_id;
        ''',
        [_dayText(from), _dayText(to), ?godownId],
      ))
        r['item_id'] as String: r,
    };
    return [
      for (final s in getItems(includeArchived: true))
        if (rows[s.item.id] case final r?)
          StockSummaryRow(
            s.item,
            opening: QtyMilli(r['opening'] as int),
            bought: QtyMilli(r['bought'] as int),
            sold: QtyMilli(r['sold'] as int),
            other: QtyMilli(r['other'] as int),
          ),
    ];
  }

  /// Sales, cost and profit of each item in a period, most sold (in rupees) first. The cost of goods
  /// whose stock is not counted is taken from their purchase price.
  List<ItemProfitRow> getItemProfits(DateTime from, DateTime to) {
    final costs = <String, Money>{};
    if (_hasStock) {
      final first = DateTime(from.year, from.month, from.day);
      for (final c in getStockCosts(until: to).goodsOut) {
        final isSale = c.kind == StockMoveKind.sale || c.kind == StockMoveKind.saleReturn || c.quantity.milli == 0;
        if (isSale && !c.day.isBefore(first)) costs[c.itemId] = (costs[c.itemId] ?? Money.zero) + c.cost;
      }
    }
    return [
      for (final r in db.select(
        '''
        SELECT t.id, t.name, t.category, t.unit, t.tracks_stock, t.purchase_price_paise,
          MAX(CASE WHEN i.doc_type = 'sale_invoice' THEN i.invoice_date END) AS last_sold,
          SUM(CASE i.doc_type WHEN 'sale_invoice' THEN 1 WHEN 'sales_return' THEN -1 ELSE 0 END
            * COALESCE(it.main_qty_milli, it.quantity_milli)) AS q,
          SUM(CASE WHEN i.doc_type IN ('sale_invoice', 'sale_debit_note') THEN 1 ELSE -1 END * it.taxable_paise) AS sales
        FROM invoice_items it INNER JOIN invoices i ON i.id = it.invoice_id INNER JOIN items t ON t.id = it.item_id
        WHERE i.doc_type IN ('sale_invoice', 'sale_debit_note', 'sales_return', 'credit_note')
          AND i.deleted_at IS NULL AND i.status NOT IN ('cancelled', 'draft') AND i.invoice_date >= ? AND i.invoice_date < ?
        GROUP BY t.id ORDER BY sales DESC;
        ''',
        [
          DateTime(from.year, from.month, from.day).toIso8601String(),
          DateTime(to.year, to.month, to.day + 1).toIso8601String(),
        ],
      ))
        ItemProfitRow(
          itemId: r['id'] as String,
          name: r['name'] as String,
          category: r['category'] as String,
          unit: r['unit'] as String,
          quantity: QtyMilli(r['q'] as int),
          sales: Money.paise(r['sales'] as int),
          cost: r['tracks_stock'] == 1
              ? costs[r['id']] ?? Money.zero
              : Money.paise(r['purchase_price_paise'] as int).multiplyMilliUnits(r['q'] as int),
          lastSold: DateTime.tryParse((r['last_sold'] as String?) ?? ''),
        ),
    ];
  }

  /// Goods that are there but were not sold for [days] days, most money first.
  List<IdleStockRow> getIdleStock(int days) {
    final now = clock();
    final since = _dayText(DateTime(now.year, now.month, now.day - days));
    final last = {
      for (final r in db.select(
        "SELECT item_id, MAX(CASE WHEN kind IN ('sale', 'challan') THEN day END) AS sold, MIN(day) AS first "
        'FROM stock_moves GROUP BY item_id;',
      ))
        r['item_id'] as String: (sold: r['sold'] as String?, first: r['first'] as String),
    };
    final costs = getStockCosts();
    return [
      for (final s in getItems())
        if (last[s.item.id] case final l? when s.onHand.milli > 0 && (l.sold ?? l.first).compareTo(since) < 0)
          IdleStockRow(s, costs.stockOf(s.item.id).value, l.sold == null ? null : DateTime.parse(l.sold!)),
    ]..sort((a, b) => b.value.compareTo(a.value));
  }
}
