part of 'ledger_database.dart';

/// Takes over what another app exported, and undoes it (§4 Phase 6).
///
/// Everything an import adds carries its number, `import_batch`. An import never changes what was in
/// the file already: a party, account or item with the same name is used as it is.
extension Imports on LedgerDatabase {
  static const _own = {
    'sales': 'sales account',
    'purchase': 'purchase account',
    'purchases': 'purchase account',
    'cash': 'cash drawer',
    'profit & loss a/c': 'retained earnings',
  };

  List<ImportBatch> getImports() => [
        for (final r in db.select('SELECT * FROM import_batches ORDER BY made_at DESC, rowid DESC;'))
          ImportBatch(
            id: r['id'] as String,
            at: DateTime.parse(r['made_at'] as String),
            by: r['made_by'] as String,
            source: r['source'] as String,
            fileName: r['file_name'] as String,
            parties: r['parties'] as int,
            accounts: r['accounts'] as int,
            items: r['items'] as int,
            entries: r['entries'] as int,
            undoneAt: DateTime.tryParse(r['undone_at'] as String? ?? ''),
          ),
      ];

  /// When this very file was imported before, and not undone.
  DateTime? importedBefore(String fileHash) {
    final r = db.select(
      "SELECT made_at FROM import_batches WHERE file_hash = ? AND file_hash != '' AND undone_at IS NULL ORDER BY made_at DESC;",
      [fileHash],
    ).firstOrNull;
    return r == null ? null : DateTime.parse(r['made_at'] as String);
  }

  /// What an undone import left in the archive is used again when the same file comes back.
  String? _leftByUndone(String table, String name) => db.select(
        'SELECT t.id FROM $table t INNER JOIN import_batches b ON b.id = t.import_batch '
        'WHERE t.name = ? COLLATE NOCASE AND t.is_archived = 1 AND b.undone_at IS NOT NULL ORDER BY b.made_at DESC;',
        [name],
      ).firstOrNull?['id'] as String?;

  Map<String, String> _accountsByName() {
    final out = {
      for (final r in db.select(
        'SELECT id, name FROM accounts WHERE is_archived = 0 AND code NOT IN (?, ?) ORDER BY rowid DESC;',
        [SystemAccountCodes.sundryDebtors, SystemAccountCodes.sundryCreditors],
      ))
        (r['name'] as String).toLowerCase(): r['id'] as String,
    };
    for (final MapEntry(key: other, value: ours) in Imports._own.entries) {
      if (out[ours] case final id?) out.putIfAbsent(other, () => id);
    }
    return out;
  }

  Map<String, List<({String id, String phone})>> _partiesByName() {
    final out = <String, List<({String id, String phone})>>{};
    for (final r in db.select('SELECT id, name, phone FROM parties WHERE is_archived = 0 ORDER BY created_at, rowid;')) {
      (out[(r['name'] as String).trim().toLowerCase()] ??= []).add((id: r['id'] as String, phone: TableImport.cleanPhone(r['phone'] as String)));
    }
    return out;
  }

  /// Two people can have one name. A different phone number tells them apart.
  static String? _findParty(Map<String, List<({String id, String phone})>> all, String name, String phone) {
    final same = all[name.trim().toLowerCase()] ?? const [];
    if (phone.isEmpty) return same.firstOrNull?.id;
    return (same.where((p) => p.phone == phone).firstOrNull ?? same.where((p) => p.phone.isEmpty).firstOrNull)?.id;
  }

  /// Ledgers that entries of [data] use and nobody has described. Their entries cannot be imported.
  Set<String> missingLedgers(ImportData data) {
    if (data.entries.every((e) => e.lines.isEmpty)) return const {};
    final known = {
      for (final p in data.parties) p.name.toLowerCase(),
      for (final a in data.accounts) a.name.toLowerCase(),
      ..._accountsByName().keys,
      ..._partiesByName().keys,
    };
    return {
      for (final e in data.entries)
        for (final l in e.lines) if (!known.contains(l.ledger.toLowerCase())) l.ledger,
    };
  }

  /// Saves all of [data], or nothing.
  ImportResult importData(ImportData data, ImportChoices choices, {String fileName = '', String fileHash = ''}) =>
      _runInTransaction(() {
        if (data.isEmpty) throw const FinancialIntegrityException('There is nothing to import in this file.');
        final batch = newUuid();
        final nowIso = clock().toIso8601String();
        final notes = <String>[];
        _insertRow('import_batches', {
          'id': batch,
          'made_at': nowIso,
          'made_by': _activeProfileName,
          'source': data.source,
          'file_name': fileName,
          'file_hash': fileHash,
        });
        void mark(String table, String id) => db.execute('UPDATE $table SET import_batch = ? WHERE id = ?;', [batch, id]);

        var newParties = 0, newAccounts = 0, newItems = 0, newEntries = 0;
        final parties = _partiesByName();
        final accounts = _accountsByName();
        String addParty(ImportParty p) {
          final old = _leftByUndone('parties', p.name);
          if (old != null) db.execute('UPDATE parties SET is_archived = 0 WHERE id = ?;', [old]);
          final id = saveParty(
            id: old,
            name: p.name,
            partyType: p.type,
            phone: p.phone,
            email: p.email,
            address: p.address,
            stateCode: p.stateCode,
            gstin: p.gstin,
            pan: p.gstin.length == 15 ? p.gstin.substring(2, 12) : '',
            openingBalance: p.opening,
            openingBalanceDate: choices.openingDate,
          );
          mark('parties', id);
          db.execute("UPDATE vouchers SET import_batch = ? WHERE party_id = ? AND voucher_type = 'opening' AND status = 'active';", [batch, id]);
          (parties[p.name.trim().toLowerCase()] ??= []).add((id: id, phone: p.phone));
          newParties++;
          return id;
        }

        // Parties.
        final kept = <String>[];
        for (final p in data.parties) {
          if (_findParty(parties, p.name, p.phone) != null) {
            if (!p.opening.isZero) kept.add(p.name);
            continue;
          }
          addParty(p);
        }
        if (kept.isNotEmpty) {
          notes.add('Already in this app, so their opening balance was not changed: ${_some(kept)}.');
        }

        // Accounts. An opening balance on one that is there already goes into one entry of its own.
        final openings = <EntryLine>[];
        final keptAccounts = <String>[];
        for (final a in data.accounts) {
          final there = accounts[a.name.toLowerCase()];
          if (there != null) {
            if (a.opening.isZero) continue;
            final used = db.select(
              "SELECT 1 FROM journal_lines j INNER JOIN vouchers v ON v.id = j.voucher_id WHERE j.account_id = ? AND v.deleted_at IS NULL AND v.status != 'cancelled' LIMIT 1;",
              [there],
            ).isNotEmpty;
            if (used) {
              keptAccounts.add(a.name);
            } else {
              openings.add(EntryLine(
                accountId: there,
                debit: a.opening.isPositive ? a.opening : Money.zero,
                credit: a.opening.isNegative ? a.opening.abs() : Money.zero,
                note: 'Opening balance',
              ));
            }
            continue;
          }
          final old = _leftByUndone('accounts', a.name);
          if (old != null) db.execute('UPDATE accounts SET is_archived = 0 WHERE id = ?;', [old]);
          final opening = a.group.normalSide == 'debit' ? a.opening : -a.opening;
          final id = a.moneyKind != null
              ? savePaymentAccount(
                  id: old,
                  name: a.name,
                  accountType: a.moneyKind!,
                  openingBalance: opening,
                  openingBalanceDate: choices.openingDate,
                )
              : saveLedgerAccount(
                  id: old,
                  code: old == null ? _freeAccountCode(a.group) : '',
                  name: a.name,
                  group: a.group,
                  subGroup: a.subGroup,
                  openingBalance: opening,
                  openingBalanceDate: choices.openingDate,
                );
          mark('accounts', id);
          db.execute(
            "UPDATE vouchers SET import_batch = ? WHERE account_id = ? AND party_id IS NULL AND voucher_type = 'opening' AND status = 'active';",
            [batch, id],
          );
          accounts[a.name.toLowerCase()] = id;
          newAccounts++;
        }
        if (keptAccounts.isNotEmpty) {
          notes.add('Already used in this app, so their opening balance was not changed: ${_some(keptAccounts)}.');
        }
        final equity = _systemAccountId(SystemAccountCodes.openingBalanceEquity);
        if (openings.isNotEmpty) {
          final net = openings.fold(Money.zero, (t, l) => t + l.debit - l.credit);
          final id = saveOwnLines(
            type: VoucherType.journal,
            date: choices.openingDate,
            narration: 'Opening balances from ${data.source}',
            lines: [
              ...openings,
              if (!net.isZero)
                EntryLine(accountId: equity, debit: net.isNegative ? net.abs() : Money.zero, credit: net.isPositive ? net : Money.zero),
            ],
          );
          mark('vouchers', id);
        }

        // Items.
        final items = {
          for (final r in db.select('SELECT id, name FROM items WHERE is_archived = 0;'))
            (r['name'] as String).toLowerCase(): r['id'] as String,
        };
        final opened = <StockLine>[];
        for (final i in data.items) {
          final key = i.item.name.toLowerCase();
          var id = items[key];
          if (id == null) {
            final old = _leftByUndone('items', i.item.name);
            if (old != null) db.execute('UPDATE items SET is_archived = 0 WHERE id = ?;', [old]);
            id = saveItem(old == null ? i.item : i.item.copyWith(id: old));
            mark('items', id);
            items[key] = id;
            newItems++;
          }
          final item = getItem(id)!;
          if (i.stock != null && item.tracksStock && !item.tracksBatches && !item.tracksSerials && !_hasStockHistory(id)) {
            opened.add(StockLine(
              itemId: id,
              quantity: i.stock!,
              unitCost: item.purchasePrice.isPositive ? item.purchasePrice : null,
            ));
          }
        }
        if (opened.isNotEmpty) {
          mark('stock_papers', saveStockPaper(kind: StockPaperKind.opening, date: choices.openingDate, lines: opened, reason: 'From ${data.source}'));
        }

        // Entries, oldest first, so that their numbers follow the dates.
        final missing = missingLedgers(data).map((n) => n.toLowerCase()).toSet();
        final order = [for (final (i, e) in data.entries.indexed) (i, e)]
          ..sort((a, b) {
            final byDay = a.$2.date.compareTo(b.$2.date);
            return byDay != 0 ? byDay : a.$1 - b.$1;
          });
        final seen = <String, int>{};
        var already = 0, withoutLedger = 0;
        for (final (_, e) in order) {
          if (e.lines.any((l) => missing.contains(l.ledger.toLowerCase()))) {
            withoutLedger++;
            continue;
          }
          final same = [
            _dayText(e.date), e.party?.toLowerCase(), e.phone, e.kind?.name, e.type?.value, e.amount.paise, e.number, e.narration,
            for (final l in e.lines) '${l.ledger.toLowerCase()}=${l.amount.paise}', //
          ].join('|');
          final times = seen[same] = (seen[same] ?? 0) + 1;
          final key = 'import:${dart_crypto.sha256.convert(utf8.encode('$same|$times'))}';
          if (db.select('SELECT 1 FROM vouchers WHERE idempotency_key = ?;', [key]).isNotEmpty) {
            already++;
            continue;
          }
          final id = e.lines.isEmpty
              ? _importSimple(e, choices, key, equity, (name, phone) {
                  return _findParty(parties, name, phone) ??
                      addParty(ImportParty(name, phone: phone, type: _typeFrom(e.kind!)));
                })
              : _importLines(e, key, (name) {
                  final party = _findParty(parties, name, '');
                  return (party: party, account: party == null ? accounts[name.toLowerCase()] : null);
                });
          mark('vouchers', id);
          newEntries++;
          final moved = [
            for (final g in e.goods)
              if (items[g.item.toLowerCase()] case final itemId? when getItem(itemId)!.tracksStock)
                StockLine(
                  itemId: itemId,
                  quantity: g.quantity,
                  unitCost: g.cost == null || g.quantity.milli <= 0
                      ? null
                      : Money.paise((BigInt.from(g.cost!.paise) * BigInt.from(1000) ~/ BigInt.from(g.quantity.milli)).toInt()),
                ),
          ];
          if (moved.isNotEmpty) {
            mark('stock_papers', saveStockPaper(kind: StockPaperKind.adjustment, date: e.date, lines: moved, reason: '${data.source}: ${e.narration.split(' · ').first}'));
          }
        }
        // The other app allowed these sales, whatever it thought was in stock.
        _stockBefore.clear();
        if (withoutLedger > 0) notes.add('$withoutLedger ${withoutLedger == 1 ? 'entry' : 'entries'} left out, because the file does not describe their ledgers.');
        if (already > 0) notes.add('$already ${already == 1 ? 'entry was' : 'entries were'} here already from an earlier import.');
        if (newParties + newAccounts + newItems + newEntries == 0) {
          throw const FinancialIntegrityException('Everything in this file is here already.');
        }

        _updateRow('import_batches', batch, {'parties': newParties, 'accounts': newAccounts, 'items': newItems, 'entries': newEntries});
        final done = getImports().firstWhere((b) => b.id == batch);
        recordAuditEvent(
          eventType: 'IMPORTED',
          summary: 'Imported ${done.summary} from ${data.source}${fileName.isEmpty ? '' : ' ($fileName)'}',
          entityType: 'import',
          entityId: batch,
        );
        return ImportResult(done, alreadyThere: already, notes: notes);
      });

  static String _some(List<String> names) =>
      names.length <= 5 ? names.join(', ') : '${names.take(5).join(', ')} and ${names.length - 5} more';

  static PartyType _typeFrom(ImportEntryKind k) => switch (k) {
        ImportEntryKind.purchase || ImportEntryKind.debitNote || ImportEntryKind.moneyOut || ImportEntryKind.weOwed => PartyType.supplier,
        _ => PartyType.customer,
      };

  /// The next free number for an account of its own, after the ones the app uses itself.
  String _freeAccountCode(AccountGroup g) {
    final first = switch (g) {
      AccountGroup.assets => 18000,
      AccountGroup.liabilities => 28000,
      AccountGroup.equity => 38000,
      AccountGroup.income => 48000,
      AccountGroup.expenses => 58000,
    };
    final used = {for (final r in db.select("SELECT code FROM accounts WHERE code LIKE ? || '%';", ['${first ~/ 1000}'])) r['code'] as String};
    var n = first;
    while (used.contains('$n')) {
      n++;
    }
    return '$n';
  }

  String _importSimple(
    ImportEntry e,
    ImportChoices choices,
    String key,
    String equity,
    String Function(String name, String phone) partyOf,
  ) {
    final kind = e.kind!;
    final partyId = e.party == null ? null : partyOf(e.party!, e.phone);
    if (partyId == null) {
      return addLedgerEntry(
        voucherType: switch (kind) {
          ImportEntryKind.gave || ImportEntryKind.purchase || ImportEntryKind.moneyOut => VoucherType.cashOut,
          _ => VoucherType.cashIn,
        },
        amount: e.amount,
        entryDate: e.date,
        accountId: choices.moneyAccountId,
        paymentMode: e.mode,
        category: e.category.isNotEmpty ? e.category : (kind == ImportEntryKind.sale ? 'Sales & Services' : 'General'),
        referenceNo: e.number,
        narration: e.narration,
        idempotencyKey: key,
      );
    }
    final isOpening = kind == ImportEntryKind.theyOwed || kind == ImportEntryKind.weOwed;
    if (choices.balancesOnly || isOpening) {
      final more = kind.addsToParty;
      return saveOwnLines(
        type: more ? VoucherType.youGave : VoucherType.youGot,
        date: e.date,
        mode: PaymentMode.credit,
        referenceNo: e.number,
        category: 'General',
        narration: [
          if (isOpening) 'Opening balance' else if (kind != ImportEntryKind.gave && kind != ImportEntryKind.got) kind.label,
          if (e.narration.isNotEmpty) e.narration,
        ].join(' · '),
        idempotencyKey: key,
        lines: [
          EntryLine(accountId: '', partyId: partyId, debit: more ? e.amount : Money.zero, credit: more ? Money.zero : e.amount),
          EntryLine(accountId: equity, debit: more ? Money.zero : e.amount, credit: more ? e.amount : Money.zero, note: 'From another app'),
        ],
      );
    }
    final isSupplier = Party.fromRow(_requireRow('parties', partyId, 'party')).partyType == PartyType.supplier;
    final (VoucherType type, bool isMoney) = switch (kind) {
      ImportEntryKind.gave => (VoucherType.youGave, isSupplier),
      ImportEntryKind.got => (VoucherType.youGot, !isSupplier),
      ImportEntryKind.sale => (VoucherType.youGave, false),
      ImportEntryKind.purchase => (VoucherType.youGot, false),
      ImportEntryKind.moneyIn => (VoucherType.youGot, true),
      ImportEntryKind.moneyOut => (VoucherType.youGave, true),
      ImportEntryKind.creditNote => (VoucherType.creditNote, false),
      ImportEntryKind.debitNote => (VoucherType.debitNote, false),
      ImportEntryKind.theyOwed || ImportEntryKind.weOwed => throw StateError('Posted above.'),
    };
    return addLedgerEntry(
      voucherType: type,
      partyId: partyId,
      amount: e.amount,
      entryDate: e.date,
      accountId: isMoney ? choices.moneyAccountId : null,
      paymentMode: isMoney ? e.mode : PaymentMode.credit,
      category: e.category.isEmpty ? 'General' : e.category,
      referenceNo: e.number,
      narration: [if (!isMoney && kind != ImportEntryKind.gave && kind != ImportEntryKind.got) kind.label, if (e.narration.isNotEmpty) e.narration].join(' · '),
      bypassCreditLimitBlock: true,
      idempotencyKey: key,
    );
  }

  String _importLines(ImportEntry e, String key, ({String? party, String? account}) Function(String name) find) {
    final lines = [
      for (final l in e.lines)
        if (find(l.ledger) case (:final party, :final account))
          EntryLine(
            accountId: account ?? '',
            partyId: party,
            debit: l.amount.isPositive ? l.amount : Money.zero,
            credit: l.amount.isNegative ? l.amount.abs() : Money.zero,
          ),
    ];
    final people = {for (final l in lines) ?l.partyId};
    final money = [for (final l in lines) if (l.partyId == null && _isMoneyAccount(l.accountId)) l];
    final onParty = lines.where((l) => l.partyId != null).fold(Money.zero, (t, l) => t + l.debit - l.credit);
    final bank = money.firstOrNull;
    final isCash = bank == null || db.select('SELECT payment_account_type AS t FROM accounts WHERE id = ?;', [bank.accountId]).first['t'] == 'cash';
    final mode = money.isEmpty ? PaymentMode.credit : (isCash ? PaymentMode.cash : PaymentMode.bankTransfer);

    var type = e.type!;
    if (type == VoucherType.contra) {
      if (money.length != lines.length) type = VoucherType.journal;
    } else if (people.length > 1 || (people.length == 1 && onParty.isZero)) {
      type = VoucherType.journal;
    } else if (people.length == 1) {
      type = switch (type) {
        VoucherType.cashOut || VoucherType.youGave => onParty.isPositive ? VoucherType.youGave : VoucherType.journal,
        VoucherType.cashIn || VoucherType.youGot => onParty.isNegative ? VoucherType.youGot : VoucherType.journal,
        VoucherType.creditNote => onParty.isNegative ? type : VoucherType.journal,
        VoucherType.debitNote => onParty.isPositive ? type : VoucherType.journal,
        _ => VoucherType.journal,
      };
      // One party and one account is what a normal entry looks like, and it opens as one.
      if (lines.length == 2 && money.length == 1 && (type == VoucherType.youGave || type == VoucherType.youGot)) {
        return addLedgerEntry(
          voucherType: type,
          partyId: people.single,
          amount: onParty.abs(),
          entryDate: e.date,
          accountId: money.single.accountId,
          paymentMode: mode,
          referenceNo: e.number,
          narration: e.narration,
          bypassCreditLimitBlock: true,
          idempotencyKey: key,
        );
      }
    } else {
      type = switch (type) {
        VoucherType.cashIn || VoucherType.youGave when money.any((l) => l.debit.isPositive) => VoucherType.cashIn,
        VoucherType.cashOut || VoucherType.youGot when money.any((l) => l.credit.isPositive) => VoucherType.cashOut,
        _ => VoucherType.journal,
      };
    }
    return saveOwnLines(
      type: type,
      date: e.date,
      lines: lines,
      mode: mode,
      referenceNo: e.number,
      narration: e.narration,
      idempotencyKey: key,
    );
  }

  /// Takes a whole import back. Its entries go to the Recycle Bin. Parties, accounts and items it
  /// brought are archived, except those that are used by something else in the meantime.
  void undoImport(String id) => _runInTransaction(() {
        final b = getImports().where((b) => b.id == id).firstOrNull;
        if (b == null) throw const FinancialIntegrityException('This import is not in the file any more.');
        if (b.undoneAt != null) return;
        List<String> of(String table, [String and = '']) =>
            [for (final r in db.select('SELECT id FROM $table WHERE import_batch = ? $and;', [id])) r['id'] as String];

        for (final p in of('stock_papers', 'AND is_cancelled = 0')) {
          cancelStockPaper(p);
        }
        for (final v in of('vouchers', "AND deleted_at IS NULL AND voucher_type != 'opening' ORDER BY entry_seq DESC")) {
          deleteLedgerEntry(v, reason: 'Import undone');
        }
        // So that the same file can be imported again.
        db.execute('UPDATE vouchers SET idempotency_key = NULL WHERE import_batch = ?;', [id]);

        const live = "SELECT 1 FROM journal_lines j INNER JOIN vouchers v ON v.id = j.voucher_id WHERE v.deleted_at IS NULL AND v.status != 'cancelled'";
        bool any(String sql, String arg) => db.select(sql, [arg]).isNotEmpty;
        for (final p in of('parties')) {
          _syncOpeningVoucher(
            partyId: p,
            postingAccountId: _partyControlAccountId(p),
            signedPaise: 0,
            newDate: null,
            reason: 'Import undone',
          );
          _updateRow('parties', p, {'opening_balance_paise': 0, 'opening_balance_date': null});
          if (!any('$live AND j.party_id = ? LIMIT 1;', p) &&
              !any('SELECT 1 FROM invoices WHERE party_id = ? AND deleted_at IS NULL LIMIT 1;', p)) {
            archiveParty(p);
          }
        }
        for (final a in of('accounts')) {
          _syncOpeningVoucher(accountId: a, postingAccountId: a, signedPaise: 0, newDate: null, reason: 'Import undone');
          _updateRow('accounts', a, {'opening_balance_paise': 0});
          if (!any('$live AND j.account_id = ? LIMIT 1;', a)) _updateRow('accounts', a, {'is_archived': 1, 'is_default': 0});
        }
        for (final i in of('items', 'AND is_archived = 0')) {
          if (!any('SELECT 1 FROM stock_moves WHERE item_id = ? LIMIT 1;', i) &&
              !any('SELECT 1 FROM invoice_items it INNER JOIN invoices b ON b.id = it.invoice_id WHERE it.item_id = ? AND b.deleted_at IS NULL LIMIT 1;', i)) {
            archiveItem(i);
          }
        }
        _stockBefore.clear();
        _updateRow('import_batches', id, {'undone_at': clock().toIso8601String()});
        recordAuditEvent(
          eventType: 'IMPORT_UNDONE',
          summary: 'Undid the import of ${b.summary} from ${b.source}${b.fileName.isEmpty ? '' : ' (${b.fileName})'}',
          entityType: 'import',
          entityId: id,
        );
      });
}
