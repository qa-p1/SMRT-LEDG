part of 'ledger_database.dart';

/// Accounting beyond the khata (§4 Phase 5): entries with several lines, cost centres, categories,
/// fixed assets, loans, costs that belong to other months, and expenses that need a yes.
extension Books on LedgerDatabase {
  Money _balanceOf(String accountId, {DateTime? until}) => Money.paise((db.select(
        '''
        SELECT COALESCE(SUM(j.debit_paise - j.credit_paise), 0) AS n FROM journal_lines j
        INNER JOIN vouchers v ON v.id = j.voucher_id
        WHERE j.account_id = ? AND v.deleted_at IS NULL AND v.status != 'cancelled'
          AND (?2 IS NULL OR v.entry_date < ?2);
        ''',
        [accountId, until == null ? null : DateTime(until.year, until.month, until.day + 1).toIso8601String()],
      ).first['n'] as num).toInt());

  bool _isMoneyAccount(String accountId) => db
      .select('SELECT 1 FROM accounts WHERE id = ? AND payment_account_type IS NOT NULL;', [accountId])
      .isNotEmpty;

  // ---------------------------------------------------------------------------
  // Entries with several lines
  // ---------------------------------------------------------------------------

  /// Posts an entry whose lines are given, or changes one. [madeFor] marks entries that another part
  /// of the app makes and keeps, such as a loan instalment.
  String saveOwnLines({
    String? id,
    required VoucherType type,
    required DateTime date,
    required List<EntryLine> lines,
    String narration = '',
    String category = 'General',
    String referenceNo = '',
    PaymentMode mode = PaymentMode.cash,
    String? branchId,
    String tags = '',
    String? madeFor,
    String? idempotencyKey,
  }) =>
      _runInTransaction(() {
        if (id == null && (idempotencyKey ?? '').isNotEmpty) {
          final dup = db.select('SELECT id FROM vouchers WHERE idempotency_key = ?;', [idempotencyKey]);
          if (dup.isNotEmpty) return dup.first['id'] as String;
        }
        final used = [for (final l in lines) if (!l.debit.isZero || !l.credit.isZero) l];
        _checkOwnLines(type, used);
        final total = used.fold(Money.zero, (t, l) => t + l.debit);
        _assertDateNotLocked(date);

        // The control accounts of customers and suppliers always go with a party.
        final posted = [
          for (final l in used)
            (
              accountId: l.partyId == null ? l.accountId : _partyControlAccountId(l.partyId!),
              partyId: l.partyId,
              debitPaise: l.debit.paise,
              creditPaise: l.credit.paise,
              narration: l.note.trim(),
            ),
        ];
        final parties = {for (final l in used) ?l.partyId};
        final party = parties.length == 1 ? parties.single : null;
        final partyNet = party == null
            ? 0
            : used.where((l) => l.partyId == party).fold(0, (t, l) => t + l.debit.paise - l.credit.paise);
        final isDebit = party == null ? type.defaultIsDebitOnParty : partyNet >= 0;
        final money = [for (final l in used) if (_isMoneyAccount(l.accountId)) l];
        final account = money.firstOrNull?.accountId;
        final toAccount = type == VoucherType.contra ? money.where((l) => l.debit.isPositive).firstOrNull?.accountId : null;
        final from = type == VoucherType.contra ? money.where((l) => l.credit.isPositive).firstOrNull?.accountId : account;
        final fy = DateHelpers.financialYearForDate(date, startMonth: getBusinessProfile().fyStartMonth);
        final now = clock().toIso8601String();
        final fields = <String, Object?>{
          'fy_label': fy,
          'entry_date': date.toIso8601String(),
          'party_id': party,
          'account_id': from,
          'to_account_id': toAccount,
          'debit_paise': isDebit ? total.paise : 0,
          'credit_paise': isDebit ? 0 : total.paise,
          'amount_paise': total.paise,
          'taxable_paise': total.paise,
          'payment_mode': mode.value,
          'reference_no': referenceNo.trim(),
          'category': category.trim().isEmpty ? 'General' : category.trim(),
          'narration': narration.trim(),
          'tags': _cleanTags(tags),
          'updated_at': now,
        };

        final String vid;
        if (id == null) {
          vid = newUuid();
          final number = _nextVoucherNumber(type, date);
          _insertRow('vouchers', {
            'id': vid,
            'entry_seq': _nextEntrySeq(),
            'idempotency_key': idempotencyKey,
            'voucher_no': number,
            'voucher_type': type.value,
            ...fields,
            'branch_id': branchId,
            'made_for': madeFor,
            'has_own_lines': 1,
            'version': 1,
            'created_by_profile_id': _activeProfileId,
            'created_at': now,
          });
        } else {
          vid = id;
          final before = LedgerEntry.fromRow(_requireRow('vouchers', id, 'entry'));
          if (before.isDeleted || before.isCancelled) {
            throw const FinancialIntegrityException('This entry is cancelled or in the Recycle Bin.');
          }
          if (!before.hasOwnLines || before.madeFor != madeFor) {
            throw FinancialIntegrityException('${before.voucherNo} cannot be changed here.');
          }
          _assertDateNotLocked(before.entryDate);
          if (fy != before.fyLabel) {
            throw const FinancialIntegrityException(
              'An entry cannot move to another financial year, because its number belongs to the year. Delete it and enter it again.',
            );
          }
          _ensureBaselineVoucherVersion(before);
          _touchVoucherParties(id);
          db.execute('DELETE FROM journal_lines WHERE voucher_id = ?;', [id]);
          _updateRow('vouchers', id, {...fields, 'version': before.version + 1});
        }
        _postBalancedJournalLines(vid, posted);
        _setLineCentres(vid, used);
        final v = LedgerEntry.fromRow(_requireRow('vouchers', vid, 'entry'));
        if (id != null) _trimLinks(vid, total);
        if (id != null) _dropWrongMatches(vid);
        _recordVoucherVersion(vid, v.version, id == null ? 'Initial entry' : 'Changed');
        recordAuditEvent(
          eventType: id == null ? 'ENTRY_POSTED' : 'ENTRY_UPDATED',
          summary: '${id == null ? '' : 'Edited '}${type.label} (${v.voucherNo}) · ${total.format()}',
          entityType: 'voucher',
          entityId: vid,
          newValues: {'amountPaise': total.paise, 'voucherNo': v.voucherNo},
        );
        return vid;
      });

  void _checkOwnLines(VoucherType type, List<EntryLine> lines) {
    if (lines.length < 2) throw const FinancialIntegrityException('An entry needs at least two lines.');
    var dr = 0, cr = 0;
    for (final l in lines) {
      if (l.debit.isNegative || l.credit.isNegative || (l.debit.isPositive && l.credit.isPositive)) {
        throw const FinancialIntegrityException('Each line has one amount: debit or credit.');
      }
      dr += l.debit.paise;
      cr += l.credit.paise;
      if (l.partyId != null) continue; // Goes to the account of customers or suppliers.
      final a = LedgerAccount.fromRow(_requireRow('accounts', l.accountId, 'account'));
      final control = a.code == SystemAccountCodes.sundryDebtors || a.code == SystemAccountCodes.sundryCreditors;
      if (control) {
        throw FinancialIntegrityException('Choose the customer or supplier on the line "${a.name}".');
      }
      if (a.isArchived) throw FinancialIntegrityException('The account "${a.name}" is archived.');
    }
    if (dr != cr) {
      throw FinancialIntegrityException(
        'Debit and credit must be the same. ${Money.paise((dr - cr).abs()).format()} is missing on the ${dr > cr ? 'credit' : 'debit'} side.',
      );
    }
    final money = [for (final l in lines) if (_isMoneyAccount(l.accountId)) l];
    if (type == VoucherType.contra && money.length != lines.length) {
      throw const FinancialIntegrityException('A contra entry only moves money between cash and bank accounts.');
    }
    if (type == VoucherType.cashOut && !money.any((l) => l.credit.isPositive)) {
      throw const FinancialIntegrityException('A payment needs a cash or bank account on the credit side.');
    }
    if (type == VoucherType.cashIn && !money.any((l) => l.debit.isPositive)) {
      throw const FinancialIntegrityException('A receipt needs a cash or bank account on the debit side.');
    }
  }

  void _setLineCentres(String voucherId, List<EntryLine> lines) {
    if (lines.every((l) => l.costCentreId == null)) return;
    final rows = db.select('SELECT id FROM journal_lines WHERE voucher_id = ? ORDER BY rowid;', [voucherId]);
    for (final (i, r) in rows.indexed) {
      db.execute('UPDATE journal_lines SET cost_centre_id = ? WHERE id = ?;', [lines[i].costCentreId, r['id']]);
    }
  }

  List<EntryLine> getEntryLines(String voucherId) => [
        for (final r in db.select('SELECT * FROM journal_lines WHERE voucher_id = ? ORDER BY rowid;', [voucherId]))
          EntryLine(
            accountId: r['account_id'] as String,
            partyId: r['party_id'] as String?,
            debit: Money.paise(r['debit_paise'] as int),
            credit: Money.paise(r['credit_paise'] as int),
            note: r['narration'] as String,
            costCentreId: r['cost_centre_id'] as String?,
          ),
      ];

  // ---------------------------------------------------------------------------
  // Cost centres and tags
  // ---------------------------------------------------------------------------

  static String _cleanTags(String raw) =>
      {for (final t in raw.split(',')) if (t.trim().isNotEmpty) t.trim()}.join(', ');

  List<CostCentre> getCostCentres({bool includeArchived = false}) => [
        for (final r in db.select(
          'SELECT * FROM cost_centres ${includeArchived ? '' : 'WHERE is_archived = 0'} ORDER BY name COLLATE NOCASE;',
        ))
          CostCentre(id: r['id'] as String, name: r['name'] as String, isArchived: r['is_archived'] == 1),
      ];

  String saveCostCentre({String? id, required String name}) => _runInTransaction(() {
        final clean = name.trim();
        if (clean.isEmpty) throw const FinancialIntegrityException('Give it a name.');
        if (db.select('SELECT 1 FROM cost_centres WHERE name = ? COLLATE NOCASE AND id != ?;', [clean, id ?? '']).isNotEmpty) {
          throw FinancialIntegrityException('"$clean" exists already.');
        }
        final cid = id ?? newUuid();
        id == null
            ? _insertRow('cost_centres', {'id': cid, 'name': clean, 'created_at': clock().toIso8601String()})
            : _updateRow('cost_centres', id, {'name': clean});
        recordAuditEvent(eventType: 'COST_CENTRE_SAVED', summary: 'Saved cost centre $clean');
        return cid;
      });

  void archiveCostCentre(String id, {bool archived = true}) => _runInTransaction(() {
        final r = _requireRow('cost_centres', id, 'cost centre');
        _updateRow('cost_centres', id, {'is_archived': archived ? 1 : 0});
        recordAuditEvent(eventType: 'COST_CENTRE_ARCHIVED', summary: '${archived ? 'Archived' : 'Brought back'} ${r['name']}');
      });

  /// Marks an entry or a bill as belonging to a project or shop, and with words to find it by.
  void setEntryMarks(String voucherId, {String? costCentreId, String tags = ''}) => _runInTransaction(() {
        final before = _requireRow('vouchers', voucherId, 'entry');
        final clean = _cleanTags(tags);
        if (before['cost_centre_id'] == costCentreId && before['tags'] == clean) return;
        _updateRow('vouchers', voucherId, {'cost_centre_id': costCentreId, 'tags': clean});
        final invoiceId = before['invoice_id'] as String?;
        if (invoiceId != null && VoucherType.fromValue(before['voucher_type'] as String).isInvoice) {
          _updateRow('invoices', invoiceId, {'cost_centre_id': costCentreId, 'tags': clean});
        }
        recordAuditEvent(
          eventType: 'ENTRY_MARKED',
          summary: 'Changed the cost centre or tags of ${before['voucher_no']}',
          entityType: 'voucher',
          entityId: voucherId,
          oldValues: {'costCentreId': before['cost_centre_id'], 'tags': before['tags']},
          newValues: {'costCentreId': costCentreId, 'tags': clean},
        );
      });

  /// Every tag in use, on entries, bills and parties.
  List<String> getTags() {
    final out = <String>{};
    for (final r in db.select(
      "SELECT tags FROM vouchers WHERE tags != '' AND deleted_at IS NULL UNION SELECT tags FROM parties WHERE tags != '';",
    )) {
      out.addAll((r['tags'] as String).split(',').map((t) => t.trim()).where((t) => t.isNotEmpty));
    }
    return out.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  }

  // ---------------------------------------------------------------------------
  // Categories and accounts
  // ---------------------------------------------------------------------------

  List<EntryCategory> getCategories({bool includeArchived = false}) => [
        for (final r in db.select(
          '''
          SELECT c.*, COALESCE(p.name, '') AS parent_name FROM categories c
          LEFT JOIN categories p ON p.id = c.parent_id
          ${includeArchived ? '' : 'WHERE c.is_archived = 0'}
          ORDER BY COALESCE(p.name, c.name) COLLATE NOCASE, p.name IS NOT NULL, c.name COLLATE NOCASE;
          ''',
        ))
          EntryCategory(
            id: r['id'] as String,
            name: r['name'] as String,
            parentId: r['parent_id'] as String?,
            parentName: r['parent_name'] as String,
            isIncome: r['kind'] == 'income',
            accountId: r['account_id'] as String?,
            isArchived: r['is_archived'] == 1,
          ),
      ];

  String saveCategory(EntryCategory c) => _runInTransaction(() {
        final name = c.name.trim();
        if (name.isEmpty || name.contains(':')) {
          throw const FinancialIntegrityException('Give it a name without a colon.');
        }
        final parent = c.parentId == null ? null : _requireRow('categories', c.parentId!, 'category');
        if (parent != null && (parent['parent_id'] != null || c.parentId == c.id)) {
          throw const FinancialIntegrityException('A sub-category cannot have its own sub-categories.');
        }
        final others = getCategories(includeArchived: true).where((o) => o.id != c.id);
        final full = parent == null ? name : '${parent['name']}: $name';
        if (others.any((o) => o.fullName.toLowerCase() == full.toLowerCase()) ||
            kExpenseCategories.any((k) => k.toLowerCase() == full.toLowerCase())) {
          throw FinancialIntegrityException('"$full" exists already.');
        }
        final before = c.id.isEmpty ? null : getCategories(includeArchived: true).firstWhere((o) => o.id == c.id);
        final fields = {
          'name': name,
          'parent_id': c.parentId,
          'kind': c.isIncome ? 'income' : 'expense',
          'account_id': c.accountId,
        };
        final id = c.id.isEmpty ? newUuid() : c.id;
        c.id.isEmpty
            ? _insertRow('categories', {'id': id, ...fields, 'created_at': clock().toIso8601String()})
            : _updateRow('categories', id, fields);
        // Entries keep the words, so a new name goes to them too. Their postings stay as they are.
        if (before != null && before.fullName != full) {
          db.execute('UPDATE vouchers SET category = ? WHERE category = ?;', [full, before.fullName]);
          db.execute(
            "UPDATE vouchers SET category = ?1 || substr(category, length(?2) + 1) WHERE category LIKE ?2 || ': %';",
            [full, before.fullName],
          );
        }
        recordAuditEvent(eventType: 'CATEGORY_SAVED', summary: 'Saved category $full');
        return id;
      });

  void archiveCategory(String id, {bool archived = true}) => _runInTransaction(() {
        final r = _requireRow('categories', id, 'category');
        _updateRow('categories', id, {'is_archived': archived ? 1 : 0});
        recordAuditEvent(eventType: 'CATEGORY_ARCHIVED', summary: '${archived ? 'Archived' : 'Brought back'} ${r['name']}');
      });

  /// The account the person chose for this category, or for the one above it.
  String? _ownAccountOf(String category, {required bool isIncome}) {
    final all = getCategories(includeArchived: true).where((c) => c.isIncome == isIncome);
    final own = all.where((c) => c.fullName.toLowerCase() == category.trim().toLowerCase()).firstOrNull;
    return own?.accountId ?? all.where((c) => c.id == own?.parentId).firstOrNull?.accountId;
  }

  void archiveAccount(String id, {bool archived = true}) => _runInTransaction(() {
        final a = LedgerAccount.fromRow(_requireRow('accounts', id, 'account'));
        if (archived) {
          if (a.isSystem) throw FinancialIntegrityException('"${a.name}" is needed by the app.');
          if (a.isDefault) throw FinancialIntegrityException('"${a.name}" is the usual account. Choose another one first.');
          final left = _balanceOf(id);
          if (!left.isZero) {
            throw FinancialIntegrityException('"${a.name}" still has ${left.abs().format()}. Move it first.');
          }
        }
        _updateRow('accounts', id, {'is_archived': archived ? 1 : 0});
        recordAuditEvent(eventType: 'ACCOUNT_ARCHIVED', summary: '${archived ? 'Archived' : 'Brought back'} account ${a.name}');
      });

  /// Capital and drawings of one partner, each an account of its own.
  void addPartner(String name) => _runInTransaction(() {
        final clean = name.trim();
        if (clean.isEmpty) throw const FinancialIntegrityException('Enter the name of the partner.');
        for (final (kind, sub) in const [('Capital', 'Capital'), ('Drawings', 'Drawings')]) {
          saveLedgerAccount(code: _freeCode(3100), name: '$clean: $kind', group: AccountGroup.equity, subGroup: sub);
        }
      });

  String _freeCode(int from) {
    final used = {for (final r in db.select('SELECT code FROM accounts;')) r['code'] as String};
    var n = from;
    while (used.contains('$n')) {
      n++;
    }
    return '$n';
  }

  String nextAccountCode(AccountGroup group) => _freeCode(switch (group) {
        AccountGroup.assets => 1800,
        AccountGroup.liabilities => 2800,
        AccountGroup.equity => 3200,
        AccountGroup.income => 4200,
        AccountGroup.expenses => 5200,
      });

  // ---------------------------------------------------------------------------
  // Fixed assets
  // ---------------------------------------------------------------------------

  static const _writtenOff = 'Depreciation';

  List<FixedAsset> getAssets({bool includeSold = true}) => [
        for (final r in db.select(
          '''
          SELECT a.*, (
            SELECT COALESCE(SUM(v.amount_paise), 0) FROM vouchers v
            WHERE v.made_for = 'asset:' || a.id AND v.category = '$_writtenOff'
              AND v.deleted_at IS NULL AND v.status != 'cancelled'
          ) AS written FROM fixed_assets a
          WHERE a.is_deleted = 0 ${includeSold ? '' : 'AND a.sold_on IS NULL'}
          ORDER BY a.sold_on IS NOT NULL, a.bought_on DESC, a.name;
          ''',
        ))
          _assetOf(r),
      ];

  FixedAsset _assetOf(Map<String, Object?> r) {
    final opening = Money.paise(r['opening_written_off_paise'] as int);
    return FixedAsset(
      id: r['id'] as String,
      name: r['name'] as String,
      kind: r['kind'] as String,
      accountId: r['account_id'] as String,
      boughtOn: DateTime.parse(r['bought_on'] as String),
      usedFrom: DateTime.parse(r['used_from'] as String),
      cost: Money.paise(r['cost_paise'] as int),
      scrap: Money.paise(r['scrap_paise'] as int),
      method: DepreciationMethod.fromValue(r['method'] as String?),
      rate: RateBps(r['rate_bps'] as int),
      halfYearRule: r['half_year_rule'] == 1,
      openingWrittenOff: opening,
      openingOn: DateTime.tryParse(r['opening_on'] as String? ?? ''),
      soldOn: DateTime.tryParse(r['sold_on'] as String? ?? ''),
      soldFor: Money.paise(r['sold_for_paise'] as int),
      serialNo: r['serial_no'] as String,
      place: r['place'] as String,
      notes: r['notes'] as String,
      writtenOff: opening + Money.paise((r['written'] as num? ?? 0).toInt()),
    );
  }

  /// Adds an asset with its first entry, or changes its details. Cost, dates and method can only
  /// change while nothing was written off.
  String saveAsset(FixedAsset a, {AssetSource source = AssetSource.paid, String? moneyAccountId, String? partyId}) =>
      _runInTransaction(() {
        if (a.name.trim().isEmpty) throw const FinancialIntegrityException('Give the asset a name.');
        if (!a.cost.isPositive) throw const FinancialIntegrityException('Enter what it cost.');
        if (a.rate.bps <= 0 || a.rate.bps > 10000) {
          throw const FinancialIntegrityException('Enter how much it loses each year, up to 100%.');
        }
        if (a.scrap + a.openingWrittenOff > a.cost) {
          throw const FinancialIntegrityException('It cannot lose more than it cost.');
        }
        if (_dayText(a.usedFrom).compareTo(_dayText(a.boughtOn)) < 0) {
          throw const FinancialIntegrityException('It cannot be used before it was bought.');
        }
        final account = a.accountId.isEmpty ? _systemAccountId(SystemAccountCodes.fixedAssets) : a.accountId;
        final fields = <String, Object?>{
          'name': a.name.trim(),
          'kind': a.kind.trim(),
          'serial_no': a.serialNo.trim(),
          'place': a.place.trim(),
          'notes': a.notes.trim(),
          'scrap_paise': a.scrap.paise,
          'method': a.method.value,
          'rate_bps': a.rate.bps,
          'half_year_rule': a.halfYearRule ? 1 : 0,
        };
        if (a.id.isNotEmpty) {
          final before = _requireRow('fixed_assets', a.id, 'asset');
          final old = getAssets().firstWhere((x) => x.id == a.id);
          final sums = old.scrap != a.scrap || old.method != a.method || old.rate != a.rate || old.halfYearRule != a.halfYearRule;
          if (sums && (old.writtenOff > old.openingWrittenOff || old.isSold)) {
            throw const FinancialIntegrityException(
              'Its depreciation is in the books already, so the way it is worked out stays. Delete those entries first.',
            );
          }
          _updateRow('fixed_assets', a.id, fields);
          _recordRowChange(
            entityType: 'fixed_asset', table: 'fixed_assets', id: a.id, before: before,
            eventType: 'ASSET_UPDATED', summary: 'Changed asset ${a.name.trim()}', //
          );
          return a.id;
        }
        final id = newUuid();
        final day = source == AssetSource.opening ? (a.openingOn ?? a.boughtOn) : a.boughtOn;
        _insertRow('fixed_assets', {
          'id': id,
          ...fields,
          'account_id': account,
          'bought_on': _dayText(a.boughtOn),
          'used_from': _dayText(a.usedFrom),
          'cost_paise': a.cost.paise,
          'opening_written_off_paise': source == AssetSource.opening ? a.openingWrittenOff.paise : 0,
          'opening_on': source == AssetSource.opening ? _dayText(day) : null,
          'created_at': clock().toIso8601String(),
        });
        EntryLine credit(String code, Money m) => EntryLine(accountId: _systemAccountId(code), credit: m);
        saveOwnLines(
          type: source == AssetSource.paid && partyId == null ? VoucherType.cashOut : VoucherType.journal,
          date: day,
          category: 'Fixed asset',
          narration: a.name.trim(),
          madeFor: 'asset:$id',
          lines: [
            EntryLine(accountId: account, debit: a.cost),
            ...switch (source) {
              AssetSource.opening => [
                  if (a.openingWrittenOff.isPositive)
                    credit(SystemAccountCodes.accumulatedDepreciation, a.openingWrittenOff),
                  if (a.cost > a.openingWrittenOff)
                    credit(SystemAccountCodes.openingBalanceEquity, a.cost - a.openingWrittenOff),
                ],
              AssetSource.bill => [credit(SystemAccountCodes.purchases, a.cost)],
              AssetSource.paid => [
                  partyId != null
                      ? EntryLine(accountId: _partyControlAccountId(partyId), partyId: partyId, credit: a.cost)
                      : EntryLine(accountId: _chosenMoneyAccount(moneyAccountId), credit: a.cost),
                ],
            },
          ],
        );
        _recordRowVersion('fixed_asset', 'fixed_assets', id, 'Asset added');
        recordAuditEvent(eventType: 'ASSET_ADDED', summary: 'Added asset ${a.name.trim()}, ${a.cost.format()}');
        return id;
      });

  String _chosenMoneyAccount(String? id) {
    if (id == null || !_isMoneyAccount(id)) {
      throw const FinancialIntegrityException('Choose the cash or bank account.');
    }
    return id;
  }

  /// What is not in the books yet, per financial year until [until].
  List<({DateTime day, Money amount})> depreciationDue(FixedAsset a, DateTime until) {
    if (a.isSold) return const [];
    var posted = a.writtenOff - a.openingWrittenOff;
    final out = <({DateTime day, Money amount})>[];
    for (final y in Schedules.depreciation(a, until, fyStartMonth: getBusinessProfile().fyStartMonth)) {
      final covered = posted < y.charge ? posted : y.charge;
      posted -= covered;
      final rest = y.charge - covered;
      if (rest.isPositive) out.add((day: DateTime(y.to.year, y.to.month, y.to.day), amount: rest));
    }
    return out;
  }

  /// Writes off all assets until [until], one entry per asset and year. Returns how many it made.
  int postDepreciation(DateTime until, {String? assetId}) => _runInTransaction(() {
        var made = 0;
        for (final a in getAssets(includeSold: false)) {
          if (assetId != null && a.id != assetId) continue;
          for (final due in depreciationDue(a, until)) {
            saveOwnLines(
              type: VoucherType.journal,
              date: due.day,
              category: _writtenOff,
              narration: a.name,
              madeFor: 'asset:${a.id}',
              lines: [
                EntryLine(accountId: _systemAccountId(SystemAccountCodes.depreciationExpense), debit: due.amount),
                EntryLine(accountId: _systemAccountId(SystemAccountCodes.accumulatedDepreciation), credit: due.amount),
              ],
            );
            made++;
          }
        }
        return made;
      });

  /// Takes an asset out of the books: writes it off until the day, then books the money and the
  /// profit or loss. [onSaleBill]: the money is on a sale bill, so it moves from sales.
  void sellAsset(
    String id, {
    required DateTime on,
    required Money amount,
    String? moneyAccountId,
    String? partyId,
    bool onSaleBill = false,
  }) =>
      _runInTransaction(() {
        final before = _requireRow('fixed_assets', id, 'asset');
        var a = getAssets().firstWhere((x) => x.id == id);
        if (a.isSold) throw FinancialIntegrityException('${a.name} is sold already.');
        if (_dayText(on).compareTo(_dayText(a.openingOn ?? a.boughtOn)) < 0) {
          throw const FinancialIntegrityException('It cannot be sold before it was bought.');
        }
        if (amount.isNegative) throw const FinancialIntegrityException('Enter what you got for it.');
        postDepreciation(on, assetId: id);
        a = getAssets().firstWhere((x) => x.id == id);
        final gain = amount - a.bookValue;
        saveOwnLines(
          type: amount.isPositive && partyId == null && !onSaleBill ? VoucherType.cashIn : VoucherType.journal,
          date: on,
          category: 'Fixed asset',
          narration: '${a.name} ${amount.isZero ? 'thrown away' : 'sold'}',
          madeFor: 'asset:$id',
          lines: [
            if (amount.isPositive)
              onSaleBill
                  ? EntryLine(accountId: _systemAccountId(SystemAccountCodes.sales), debit: amount)
                  : partyId != null
                      ? EntryLine(accountId: _partyControlAccountId(partyId), partyId: partyId, debit: amount)
                      : EntryLine(accountId: _chosenMoneyAccount(moneyAccountId), debit: amount),
            if (a.writtenOff.isPositive)
              EntryLine(accountId: _systemAccountId(SystemAccountCodes.accumulatedDepreciation), debit: a.writtenOff),
            EntryLine(accountId: a.accountId, credit: a.cost),
            if (gain.isPositive) EntryLine(accountId: _systemAccountId(SystemAccountCodes.assetProfit), credit: gain),
            if (gain.isNegative) EntryLine(accountId: _systemAccountId(SystemAccountCodes.assetLoss), debit: gain.abs()),
          ],
        );
        _updateRow('fixed_assets', id, {'sold_on': _dayText(on), 'sold_for_paise': amount.paise});
        _recordRowChange(
          entityType: 'fixed_asset', table: 'fixed_assets', id: id, before: before,
          eventType: 'ASSET_SOLD', summary: '${a.name} left the books on ${DateHelpers.shortDate.format(on)}', //
        );
      });

  // ---------------------------------------------------------------------------
  // Loans
  // ---------------------------------------------------------------------------

  static const _instalment = 'Loan instalment';

  List<Loan> getLoans() => [
        for (final r in db.select(
          '''
          SELECT l.*, (
            SELECT COUNT(*) FROM vouchers v WHERE v.made_for = 'loan:' || l.id AND v.category = '$_instalment'
              AND v.deleted_at IS NULL AND v.status != 'cancelled'
          ) AS paid, (
            SELECT COALESCE(SUM(j.debit_paise + j.credit_paise), 0) FROM vouchers v
            INNER JOIN journal_lines j ON j.voucher_id = v.id INNER JOIN accounts a ON a.id = j.account_id
            WHERE v.made_for = 'loan:' || l.id AND a.code IN ('${SystemAccountCodes.interestPaid}', '${SystemAccountCodes.interestIncome}')
              AND v.deleted_at IS NULL AND v.status != 'cancelled'
          ) AS interest
          FROM loans l WHERE l.is_deleted = 0 ORDER BY l.is_closed, l.started_on DESC;
          ''',
        ))
          () {
            final isTaken = r['is_taken'] == 1;
            final balance = _balanceOf(r['account_id'] as String);
            return Loan(
              id: r['id'] as String,
              name: r['name'] as String,
              isTaken: isTaken,
              accountId: r['account_id'] as String,
              moneyAccountId: r['money_account_id'] as String?,
              principal: Money.paise(r['principal_paise'] as int),
              rate: RateBps(r['rate_bps'] as int),
              method: LoanMethod.fromValue(r['method'] as String?),
              months: r['months'] as int,
              emi: Money.paise(r['emi_paise'] as int),
              startedOn: DateTime.parse(r['started_on'] as String),
              firstDue: DateTime.parse(r['first_due'] as String),
              paidBefore: r['paid_before'] as int,
              notes: r['notes'] as String,
              isClosed: r['is_closed'] == 1,
              outstanding: isTaken ? -balance : balance,
              paidCount: (r['paid'] as num).toInt(),
              interestSoFar: Money.paise((r['interest'] as num).toInt()),
            );
          }(),
      ];

  /// Adds a loan with an account of its own. [isOpening]: it was there before this file, and
  /// [Loan.principal] is what is still owed.
  String addLoan(Loan l, {bool isOpening = false, Money charges = Money.zero}) => _runInTransaction(() {
        if (l.name.trim().isEmpty) throw const FinancialIntegrityException('Say from whom, or to whom.');
        if (!l.principal.isPositive) throw const FinancialIntegrityException('Enter the amount of the loan.');
        if (l.months < 1 || l.months > 600) throw const FinancialIntegrityException('Enter for how many months it runs.');
        if (l.rate.bps < 0 || l.rate.bps > 10000) throw const FinancialIntegrityException('Check the interest rate.');
        if (charges.isNegative || charges >= l.principal) {
          throw const FinancialIntegrityException('The charges must be less than the loan.');
        }
        final smallest = Schedules.monthlyInterest(l.principal, l.rate);
        if (l.method == LoanMethod.reducing && l.emi <= smallest) {
          throw FinancialIntegrityException('An instalment of ${l.emi.format()} does not even pay the interest.');
        }
        final id = newUuid();
        final account = saveLedgerAccount(
          code: _freeCode(l.isTaken ? 2510 : 1610),
          name: 'Loan: ${l.name.trim()}',
          group: l.isTaken ? AccountGroup.liabilities : AccountGroup.assets,
          subGroup: l.isTaken ? 'Loans' : 'Loans Given',
        );
        _insertRow('loans', {
          'id': id,
          'name': l.name.trim(),
          'is_taken': l.isTaken ? 1 : 0,
          'account_id': account,
          'money_account_id': l.moneyAccountId,
          'principal_paise': l.principal.paise,
          'rate_bps': l.rate.bps,
          'method': l.method.value,
          'months': l.months,
          'emi_paise': l.emi.paise,
          'started_on': _dayText(l.startedOn),
          'first_due': _dayText(l.firstDue),
          'paid_before': l.paidBefore,
          'notes': l.notes.trim(),
          'created_at': clock().toIso8601String(),
        });
        final other = isOpening
            ? _systemAccountId(SystemAccountCodes.openingBalanceEquity)
            : _chosenMoneyAccount(l.moneyAccountId);
        final arrived = l.principal - charges;
        saveOwnLines(
          type: isOpening ? VoucherType.journal : (l.isTaken ? VoucherType.cashIn : VoucherType.cashOut),
          date: l.startedOn,
          category: 'Loan',
          narration: l.name.trim(),
          madeFor: 'loan:$id',
          lines: l.isTaken
              ? [
                  EntryLine(accountId: other, debit: arrived),
                  if (charges.isPositive)
                    EntryLine(accountId: _systemAccountId(SystemAccountCodes.bankCharges), debit: charges),
                  EntryLine(accountId: account, credit: l.principal),
                ]
              : [
                  EntryLine(accountId: account, debit: l.principal),
                  EntryLine(accountId: other, credit: arrived),
                  if (charges.isPositive)
                    EntryLine(accountId: _systemAccountId(SystemAccountCodes.directIncome), credit: charges),
                ],
        );
        recordAuditEvent(eventType: 'LOAN_ADDED', summary: 'Added loan ${l.name.trim()}, ${l.principal.format()}');
        return id;
      });

  /// One instalment, or with [isExtra] a payment on top that only makes the loan smaller.
  String payLoan(
    String loanId, {
    required DateTime date,
    required Money principal,
    required Money interest,
    Money penalty = Money.zero,
    required String moneyAccountId,
    PaymentMode mode = PaymentMode.bankTransfer,
    String referenceNo = '',
    bool isExtra = false,
    String? idempotencyKey,
  }) =>
      _runInTransaction(() {
        if ((idempotencyKey ?? '').isNotEmpty) {
          final dup = db.select('SELECT id FROM vouchers WHERE idempotency_key = ?;', [idempotencyKey]);
          if (dup.isNotEmpty) return dup.first['id'] as String;
        }
        final l = getLoans().firstWhere((x) => x.id == loanId);
        if (principal.isNegative || interest.isNegative || penalty.isNegative) {
          throw const FinancialIntegrityException('Amounts cannot be below zero.');
        }
        if (principal > l.outstanding) {
          throw FinancialIntegrityException('Only ${l.outstanding.format()} of the loan is left.');
        }
        final total = principal + interest + penalty;
        if (!total.isPositive) throw const FinancialIntegrityException('Enter the amount.');
        final interestCode = l.isTaken ? SystemAccountCodes.interestPaid : SystemAccountCodes.interestIncome;
        final penaltyCode = l.isTaken ? SystemAccountCodes.bankCharges : SystemAccountCodes.directIncome;
        EntryLine line(String account, Money m, {required bool money}) => money == l.isTaken
            ? EntryLine(accountId: account, credit: m)
            : EntryLine(accountId: account, debit: m);
        final vid = saveOwnLines(
          type: l.isTaken ? VoucherType.cashOut : VoucherType.cashIn,
          date: date,
          category: isExtra ? 'Loan part payment' : _instalment,
          narration: l.name,
          referenceNo: referenceNo,
          mode: mode,
          madeFor: 'loan:$loanId',
          idempotencyKey: idempotencyKey,
          lines: [
            if (principal.isPositive) line(l.accountId, principal, money: false),
            if (interest.isPositive) line(_systemAccountId(interestCode), interest, money: false),
            if (penalty.isPositive) line(_systemAccountId(penaltyCode), penalty, money: false),
            line(_chosenMoneyAccount(moneyAccountId), total, money: true),
          ],
        );
        return vid;
      });

  void closeLoan(String id, {bool closed = true}) => _runInTransaction(() {
        final l = getLoans().firstWhere((x) => x.id == id);
        if (closed && !l.outstanding.isZero) {
          throw FinancialIntegrityException('${l.outstanding.format()} is still open.');
        }
        _updateRow('loans', id, {'is_closed': closed ? 1 : 0});
        recordAuditEvent(eventType: 'LOAN_CLOSED', summary: '${closed ? 'Closed' : 'Opened again'}: ${l.name}');
      });

  // ---------------------------------------------------------------------------
  // Taking one back
  // ---------------------------------------------------------------------------

  static const _parents = {
    'asset': ('fixed_assets', 'asset', 'Fixed assets'),
    'loan': ('loans', 'loan', 'Loans'),
    'spread': ('spread_costs', 'cost', 'Month end'),
  };

  /// Parts that can be taken out one by one, because what is left is worked out from the rest.
  static bool _canGoAlone(LedgerEntry v) =>
      v.category == _writtenOff || v.category == _instalment || v.category == 'Loan part payment' || v.referenceNo == 'part';

  /// Refuses to delete or restore an entry alone when an asset, a loan or a spread cost needs it.
  void _assertGoesAlone(LedgerEntry v) {
    final kind = v.madeFor?.split(':').first;
    // Pay of staff has no record of its own to go with: each entry can go by itself.
    final kept = _parents[kind];
    if (kept == null) return;
    final (table, what, place) = kept;
    final parent = _requireRow(table, v.madeFor!.split(':').last, what);
    if (parent['is_deleted'] == 1) {
      throw FinancialIntegrityException('${v.voucherNo} belongs to "${parent['name']}", which was removed. Bring that back under "$place".');
    }
    if (!_canGoAlone(v)) {
      throw FinancialIntegrityException('${v.voucherNo} belongs to "${parent['name']}". Change it under "$place".');
    }
    if (kind == 'asset' && parent['sold_on'] != null) {
      throw FinancialIntegrityException('"${parent['name']}" is sold. Undo the sale first.');
    }
  }

  /// Takes an asset, a loan or a spread cost out of the books with all its entries, or brings it back.
  /// [madeFor] is `asset:<id>` and so on.
  void setMadeForRemoved(String madeFor, {required bool removed}) => _runInTransaction(() {
        final [kind, id] = madeFor.split(':');
        final (table, what, _) = _parents[kind]!;
        final row = _requireRow(table, id, what);
        if ((row['is_deleted'] == 1) == removed) return;
        final reason = 'Removed with ${row['name']}';
        final now = clock().toIso8601String();
        for (final r in db.select('SELECT * FROM vouchers WHERE made_for = ?;', [madeFor])) {
          final v = LedgerEntry.fromRow(r);
          if (removed ? v.isDeleted : v.deleteReason != reason || !v.isDeleted) continue;
          _assertDateNotLocked(v.entryDate);
          _updateRow('vouchers', v.id, {
            'deleted_at': removed ? now : null,
            'deleted_by': removed ? _activeProfileName : null,
            'delete_reason': removed ? reason : null,
            'updated_at': now,
          });
          _touchVoucherParties(v.id);
          _dropWrongMatches(v.id);
        }
        _updateRow(table, id, {'is_deleted': removed ? 1 : 0});
        recordAuditEvent(
          eventType: removed ? 'REMOVED' : 'BROUGHT_BACK',
          summary: '${removed ? 'Removed' : 'Brought back'} $what ${row['name']} and its entries',
        );
      });

  /// What is purged together: like [_unitOf], or everything of a removed asset, loan or spread cost.
  ({bool isBill, List<LedgerEntry> entries}) _purgeUnitOf(LedgerEntry v) {
    final parent = _parents[v.madeFor?.split(':').first];
    if (parent == null) return _unitOf(v);
    final id = v.madeFor!.split(':').last;
    final (table, what, _) = parent;
    if (_requireRow(table, id, what)['is_deleted'] != 1) return (isBill: false, entries: [v]);
    db.execute('DELETE FROM $table WHERE id = ?;', [id]);
    return (
      isBill: false,
      entries: db.select('SELECT * FROM vouchers WHERE made_for = ?;', [v.madeFor]).map(LedgerEntry.fromRow).toList(),
    );
  }

  /// Assets, loans and spread costs that were removed: what to call them, and what to pass to
  /// [setMadeForRemoved].
  List<({String madeFor, String name})> getRemoved(String kind) => [
        for (final r in db.select('SELECT id, name FROM ${_parents[kind]!.$1} WHERE is_deleted = 1 ORDER BY name;'))
          (madeFor: '$kind:${r['id']}', name: r['name'] as String),
      ];

  /// Undoes [sellAsset]: the asset is there again.
  void undoAssetSale(String id) => _runInTransaction(() {
        final before = _requireRow('fixed_assets', id, 'asset');
        if (before['sold_on'] == null) return;
        final sale = db.select(
          "SELECT * FROM vouchers WHERE made_for = ? AND category = 'Fixed asset' AND deleted_at IS NULL ORDER BY entry_seq DESC LIMIT 1;",
          ['asset:$id'],
        ).map(LedgerEntry.fromRow).single;
        _assertDateNotLocked(sale.entryDate);
        final now = clock().toIso8601String();
        _touchVoucherParties(sale.id);
        _updateRow('vouchers', sale.id, {
          'deleted_at': now, 'deleted_by': _activeProfileName, 'delete_reason': 'Sale undone', 'updated_at': now, //
        });
        _dropWrongMatches(sale.id);
        _updateRow('fixed_assets', id, {'sold_on': null, 'sold_for_paise': 0});
        _recordRowChange(
          entityType: 'fixed_asset', table: 'fixed_assets', id: id, before: before,
          eventType: 'ASSET_SALE_UNDONE', summary: 'Undid the sale of ${before['name']}', //
        );
      });

  // ---------------------------------------------------------------------------
  // Paid in advance, received in advance, owed but not billed
  // ---------------------------------------------------------------------------

  List<SpreadCost> getSpreadCosts() => [
        for (final r in db.select(
          '''
          SELECT s.*, (
            SELECT group_concat(substr(v.entry_date, 1, 10)) FROM vouchers v WHERE v.made_for = 'spread:' || s.id
              AND v.reference_no = 'part' AND v.deleted_at IS NULL AND v.status != 'cancelled'
          ) AS posted FROM spread_costs s WHERE s.is_deleted = 0 ORDER BY s.is_stopped, s.first_month DESC;
          ''',
        ))
          SpreadCost(
            id: r['id'] as String,
            name: r['name'] as String,
            kind: SpreadKind.fromValue(r['kind'] as String?),
            category: r['category'] as String,
            total: Money.paise(r['total_paise'] as int),
            firstMonth: DateTime.parse(r['first_month'] as String),
            months: r['months'] as int,
            partyId: r['party_id'] as String?,
            isStopped: r['is_stopped'] == 1,
            posted: {for (final d in ((r['posted'] as String?) ?? '').split(',')) if (d.isNotEmpty) DateTime.parse(d)},
          ),
      ];

  String _spreadAccount(SpreadKind kind) => _systemAccountId(switch (kind) {
        SpreadKind.prepaid => SystemAccountCodes.prepaidExpenses,
        SpreadKind.incomeInAdvance => SystemAccountCodes.incomeInAdvance,
        SpreadKind.accrued => SystemAccountCodes.accruedExpenses,
      });

  String _spreadCategoryAccount(SpreadCost s) => s.kind == SpreadKind.incomeInAdvance
      ? _ownAccountOf(s.category, isIncome: true) ?? _systemAccountId(SystemAccountCodes.directIncome)
      : _expenseAccountForCategory(s.category);

  /// Notes a cost or income that belongs to other months. [moneyAccountId] is where it was paid from
  /// or came in; without one, an entry made earlier is moved out of its category. An accrued cost
  /// counts in its month at once.
  String addSpreadCost(SpreadCost s, {DateTime? paidOn, String? moneyAccountId}) => _runInTransaction(() {
        if (s.name.trim().isEmpty) throw const FinancialIntegrityException('Say what it is for.');
        if (!s.total.isPositive) throw const FinancialIntegrityException('Enter the amount.');
        if (s.months < 1 || s.months > 120) throw const FinancialIntegrityException('Enter for how many months it is.');
        final id = newUuid();
        final accrued = s.kind == SpreadKind.accrued;
        final first = DateTime(s.firstMonth.year, s.firstMonth.month);
        final saved = SpreadCost(
          id: id, name: s.name.trim(), kind: s.kind, category: s.category, total: s.total,
          firstMonth: first, months: accrued ? 1 : s.months, partyId: s.partyId, //
        );
        _insertRow('spread_costs', {
          'id': id,
          'name': saved.name,
          'kind': s.kind.value,
          'category': s.category,
          'total_paise': s.total.paise,
          'first_month': _dayText(first),
          'months': saved.months,
          'party_id': s.partyId,
          'created_at': clock().toIso8601String(),
        });
        final holds = _spreadAccount(s.kind), counts = _spreadCategoryAccount(saved);
        final fromMoney = !accrued && moneyAccountId != null;
        final day = accrued ? saved.endOf(0) : (paidOn ?? clock());
        final other = fromMoney ? _chosenMoneyAccount(moneyAccountId) : counts;
        final incoming = s.kind == SpreadKind.incomeInAdvance;
        saveOwnLines(
          type: !fromMoney ? VoucherType.journal : (incoming ? VoucherType.cashIn : VoucherType.cashOut),
          date: day,
          category: fromMoney || accrued ? s.category : 'Moved',
          narration: saved.name,
          madeFor: 'spread:$id',
          lines: switch (s.kind) {
            SpreadKind.prepaid => [EntryLine(accountId: holds, debit: s.total), EntryLine(accountId: other, credit: s.total)],
            SpreadKind.incomeInAdvance => [EntryLine(accountId: other, debit: s.total), EntryLine(accountId: holds, credit: s.total)],
            SpreadKind.accrued => [EntryLine(accountId: counts, debit: s.total), EntryLine(accountId: holds, credit: s.total)],
          },
        );
        recordAuditEvent(eventType: 'SPREAD_ADDED', summary: '${s.kind.label}: ${saved.name}, ${s.total.format()}');
        return id;
      });

  void _postPart(SpreadCost s, int number) {
    final m = s.part(number);
    if (m.isZero) return;
    final holds = _spreadAccount(s.kind), counts = _spreadCategoryAccount(s);
    saveOwnLines(
      type: VoucherType.journal,
      date: s.endOf(number),
      category: s.category,
      referenceNo: 'part',
      narration: '${s.name}, ${DateHelpers.monthYear.format(s.endOf(number))}',
      madeFor: 'spread:${s.id}',
      lines: s.kind == SpreadKind.prepaid
          ? [EntryLine(accountId: counts, debit: m), EntryLine(accountId: holds, credit: m)]
          : [EntryLine(accountId: holds, debit: m), EntryLine(accountId: counts, credit: m)],
    );
  }

  /// An accrued cost is paid now. [amount] may differ from what was expected; the rest goes to the cost.
  void payAccrued(String id, {required DateTime date, required Money amount, required String moneyAccountId, PaymentMode mode = PaymentMode.cash}) =>
      _runInTransaction(() {
        final s = getSpreadCosts().firstWhere((x) => x.id == id);
        if (s.isDone) throw FinancialIntegrityException('${s.name} is paid already.');
        final more = amount - s.total;
        final counts = _spreadCategoryAccount(s);
        saveOwnLines(
          type: VoucherType.cashOut,
          date: date,
          category: s.category,
          narration: s.name,
          referenceNo: 'part',
          mode: mode,
          madeFor: 'spread:$id',
          lines: [
            EntryLine(accountId: _spreadAccount(s.kind), debit: s.total),
            if (more.isPositive) EntryLine(accountId: counts, debit: more),
            if (more.isNegative) EntryLine(accountId: counts, credit: more.abs()),
            EntryLine(accountId: _chosenMoneyAccount(moneyAccountId), credit: amount),
          ],
        );
      });

  /// Stops spreading. What is left counts in the month of [on].
  void stopSpread(String id, {required DateTime on}) => _runInTransaction(() {
        final s = getSpreadCosts().firstWhere((x) => x.id == id);
        final left = s.left;
        if (left.isPositive && s.kind != SpreadKind.accrued) {
          final holds = _spreadAccount(s.kind), counts = _spreadCategoryAccount(s);
          saveOwnLines(
            type: VoucherType.journal,
            date: on,
            category: s.category,
            narration: '${s.name}, the rest',
            madeFor: 'spread:$id',
            lines: s.kind == SpreadKind.prepaid
                ? [EntryLine(accountId: counts, debit: left), EntryLine(accountId: holds, credit: left)]
                : [EntryLine(accountId: holds, debit: left), EntryLine(accountId: counts, credit: left)],
          );
        }
        _updateRow('spread_costs', id, {'is_stopped': 1});
        recordAuditEvent(eventType: 'SPREAD_STOPPED', summary: 'Stopped spreading ${s.name}');
      });

  /// Entries for months that are over: parts of costs paid in advance, and depreciation of closed
  /// financial years.
  List<DueWork> getMonthEndWork() {
    final now = clock();
    final profile = getBusinessProfile();
    final lastMonthEnd = DateTime(now.year, now.month, 0);
    final startYear = now.month >= profile.fyStartMonth ? now.year : now.year - 1;
    final yearEnd = DateTime(startYear, profile.fyStartMonth, 0);
    bool open(DateTime d) => !profile.isDateLocked(d);
    return [
      for (final s in getSpreadCosts())
        if (s.kind != SpreadKind.accrued && !s.isDone)
          for (final i in s.open)
            if (!s.endOf(i).isAfter(lastMonthEnd) && open(s.endOf(i)))
              DueWork('${s.name}, ${DateHelpers.monthYear.format(s.endOf(i))}', s.endOf(i), s.part(i)),
      for (final a in getAssets(includeSold: false))
        for (final due in depreciationDue(a, yearEnd))
          if (open(due.day)) DueWork('Depreciation of ${a.name}', due.day, due.amount),
    ];
  }

  int postMonthEndWork() => _runInTransaction(() {
        final now = clock();
        final profile = getBusinessProfile();
        final lastMonthEnd = DateTime(now.year, now.month, 0);
        var made = 0;
        for (final s in getSpreadCosts()) {
          if (s.kind == SpreadKind.accrued || s.isDone) continue;
          for (final i in s.open) {
            if (s.endOf(i).isAfter(lastMonthEnd) || profile.isDateLocked(s.endOf(i))) continue;
            _postPart(s, i);
            made++;
          }
        }
        final startYear = now.month >= profile.fyStartMonth ? now.year : now.year - 1;
        return made + postDepreciation(DateTime(startYear, profile.fyStartMonth, 0));
      });

  // ---------------------------------------------------------------------------
  // Expenses that wait for a yes
  // ---------------------------------------------------------------------------

  /// Keeps an expense until someone who may approve it says yes. Nothing is booked before that.
  String askForExpense({
    required Money amount,
    required DateTime day,
    required String category,
    String narration = '',
    PaymentMode mode = PaymentMode.cash,
    String? accountId,
    String? partyId,
    String? branchId,
    String referenceNo = '',
    List<NewAttachment> attachments = const [],
  }) =>
      _runInTransaction(() {
        if (!amount.isPositive) throw const FinancialIntegrityException('Enter the amount.');
        _assertDateNotLocked(day);
        final id = newUuid();
        _insertRow('pending_expenses', {
          'id': id,
          'amount_paise': amount.paise,
          'day': day.toIso8601String(),
          'category': category,
          'narration': narration.trim(),
          'details_json': jsonEncode({
            'mode': mode.value,
            'account': accountId,
            'party': partyId,
            'branch': branchId,
            'reference': referenceNo,
            'files': [
              for (final a in attachments)
                {'name': a.fileName, 'mime': a.mimeType, 'type': a.type, 'data': base64Encode(a.bytes)},
            ],
          }),
          'asked_by_id': _activeProfileId,
          'asked_by': _activeProfileName,
          'created_at': clock().toIso8601String(),
        });
        recordAuditEvent(eventType: 'EXPENSE_ASKED', summary: '$_activeProfileName asks for ${amount.format()}, $category');
        return id;
      });

  List<PendingExpense> getPendingExpenses({bool onlyWaiting = true}) => [
        for (final r in db.select(
          "SELECT * FROM pending_expenses ${onlyWaiting ? "WHERE status = 'waiting'" : ''} ORDER BY status != 'waiting', created_at DESC LIMIT 200;",
        ))
          () {
            final d = (jsonDecode(r['details_json'] as String) as Map).cast<String, Object?>();
            return PendingExpense(
              id: r['id'] as String,
              amount: Money.paise(r['amount_paise'] as int),
              day: DateTime.parse(r['day'] as String),
              category: r['category'] as String,
              narration: r['narration'] as String,
              askedBy: r['asked_by'] as String,
              askedById: r['asked_by_id'] as String?,
              status: r['status'] as String,
              answer: r['answer'] as String,
              answeredBy: r['answered_by'] as String,
              voucherId: r['voucher_id'] as String?,
              createdAt: DateTime.parse(r['created_at'] as String),
              mode: PaymentMode.fromValue(d['mode'] as String?),
              partyId: d['party'] as String?,
              photoCount: (d['files'] as List?)?.length ?? 0,
            );
          }(),
      ];

  List<NewAttachment> pendingAttachments(String id) {
    final d = jsonDecode(_requireRow('pending_expenses', id, 'request')['details_json'] as String) as Map;
    return [
      for (final f in (d['files'] as List? ?? const []).cast<Map>())
        NewAttachment(
          fileName: f['name'] as String,
          mimeType: f['mime'] as String,
          type: f['type'] as String,
          bytes: base64Decode(f['data'] as String),
        ),
    ];
  }

  /// Books the expense, or notes why not.
  String? answerExpense(String id, {required bool approve, String answer = ''}) => _runInTransaction(() {
        final r = _requireRow('pending_expenses', id, 'request');
        if (r['status'] != 'waiting') throw const FinancialIntegrityException('This was answered already.');
        final d = (jsonDecode(r['details_json'] as String) as Map).cast<String, Object?>();
        String? voucher;
        if (approve) {
          voucher = addLedgerEntry(
            voucherType: d['party'] == null ? VoucherType.cashOut : VoucherType.youGave,
            amount: Money.paise(r['amount_paise'] as int),
            entryDate: DateTime.parse(r['day'] as String),
            partyId: d['party'] as String?,
            accountId: d['account'] as String?,
            branchId: d['branch'] as String?,
            category: r['category'] as String,
            narration: r['narration'] as String,
            paymentMode: PaymentMode.fromValue(d['mode'] as String?),
            referenceNo: d['reference'] as String? ?? '',
          );
          final files = pendingAttachments(id);
          for (final a in files) {
            addEntryAttachment(
              voucherId: voucher,
              fileName: a.fileName,
              mimeType: a.mimeType,
              attachmentType: a.type,
              dataBase64: base64Encode(a.bytes),
              sizeBytes: a.bytes.length,
            );
          }
          // The entry has them now; two copies would only make the file bigger.
          _updateRow('pending_expenses', id, {'details_json': jsonEncode({...d, 'files': const <Object?>[]})});
        }
        _updateRow('pending_expenses', id, {
          'status': approve ? 'approved' : 'refused',
          'answer': answer.trim(),
          'answered_by': _activeProfileName,
          'answered_at': clock().toIso8601String(),
          'voucher_id': voucher,
        });
        recordAuditEvent(
          eventType: approve ? 'EXPENSE_APPROVED' : 'EXPENSE_REFUSED',
          summary: '${approve ? 'Approved' : 'Refused'} ${Money.paise(r['amount_paise'] as int).format()} of ${r['asked_by']}',
        );
        return voucher;
      });

  // ---------------------------------------------------------------------------
  // Small suppliers that must be paid in time
  // ---------------------------------------------------------------------------

  /// Unpaid bills of suppliers registered as micro or small enterprises, the most urgent first.
  /// Section 15 of the MSMED Act: by the agreed day but within 45 days, or within 15 days without a
  /// written agreement. Income tax allows a later payment as a cost only in the year it is made
  /// (section 37(2)(g) of the Income-tax Act, 2025; section 43B(h) of the 1961 Act before that).
  List<MsmeBill> getMsmeBills() {
    final out = <MsmeBill>[];
    for (final p in db.select(
      "SELECT id, name, msme_agreement FROM parties WHERE is_msme = 1 AND msme_kind NOT IN ('medium', 'trader');",
    )) {
      final agreed = p['msme_agreement'] == 1;
      for (final item in getOpenItems(p['id'] as String)) {
        if (item.voucherType != VoucherType.purchaseBill) continue;
        final from = item.entryDate;
        final limit = DateTime(from.year, from.month, from.day + (agreed ? 45 : 15));
        final last = agreed && item.dueDate.isBefore(limit) ? item.dueDate : limit;
        final bill = db.select('SELECT invoice_id FROM vouchers WHERE id = ?;', [item.voucherId]).first['invoice_id'] as String?;
        if (bill == null) continue;
        out.add(MsmeBill(
          billId: bill,
          billNo: getInvoiceById(bill)?.invoiceNo ?? item.voucherNo,
          partyId: p['id'] as String,
          partyName: p['name'] as String,
          billDate: from,
          lastDay: last,
          unpaid: item.unpaid,
        ));
      }
    }
    return out..sort((a, b) => a.lastDay.compareTo(b.lastDay));
  }
}
