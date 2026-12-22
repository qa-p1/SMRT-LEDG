part of 'ledger_database.dart';

/// Looks for things in the file that cannot be right, and repairs what has only one right answer (§4
/// Phase 6). The app does not make such things; a damaged disk, another program or an old bug could.
extension Health on LedgerDatabase {
  static const _live = "v.deleted_at IS NULL AND v.status != 'cancelled'";

  static String _count(int n, String one, String more) => '$n ${n == 1 ? one : more}';

  static List<({String id, String name})> _named(Iterable<Map<String, Object?>> rows) =>
      [for (final r in rows) (id: r['id'] as String, name: r['name'] as String)];

  List<Map<String, Object?>> _unbalanced() => db.select('''
        SELECT v.id, v.voucher_no AS name, COALESCE(SUM(j.debit_paise), 0) AS dr, COALESCE(SUM(j.credit_paise), 0) AS cr
        FROM vouchers v LEFT JOIN journal_lines j ON j.voucher_id = v.id
        WHERE $_live GROUP BY v.id HAVING dr != cr OR dr = 0;
      ''');

  /// Bills keep their own total, and the tax of a reverse charge is on their lines but not in it.
  List<Map<String, Object?>> _wrongTotals() => db.select('''
        SELECT v.id, v.voucher_no AS name, v.debit_paise - v.credit_paise AS says, SUM(j.debit_paise - j.credit_paise) AS lines
        FROM vouchers v INNER JOIN journal_lines j ON j.voucher_id = v.id AND j.party_id = v.party_id
        WHERE $_live AND v.party_id IS NOT NULL AND v.invoice_id IS NULL
        GROUP BY v.id HAVING says != lines AND lines != 0;
      ''');

  static const _orphanLines = 'SELECT * FROM journal_lines WHERE voucher_id NOT IN (SELECT id FROM vouchers)';

  /// Stored opening balances of parties and accounts that differ from what is posted.
  List<({String table, String id, String name, int posted})> _wrongOpenings() => [
        for (final (table, where, sign) in const [
          ('parties', 'v.party_id = t.id', '1'),
          ('accounts', "v.party_id IS NULL AND v.account_id = t.id", "CASE WHEN t.normal_side = 'debit' THEN 1 ELSE -1 END"),
        ])
          for (final r in db.select('''
            SELECT t.id, t.name, t.opening_balance_paise AS typed, $sign * COALESCE((
              SELECT SUM(v.debit_paise - v.credit_paise) FROM vouchers v
              WHERE $where AND v.voucher_type = 'opening' AND $_live), 0) AS posted
            FROM $table t WHERE typed != posted;
          '''))
            (table: table, id: r['id'] as String, name: r['name'] as String, posted: (r['posted'] as num).toInt()),
      ];

  /// The bills whose stored state changes when it is worked out anew. Leaves the file as it is.
  List<String> _wrongBills() {
    Map<String, String> states() => {
          for (final r in db.select('SELECT invoice_no, id, paid_paise, status FROM invoices WHERE deleted_at IS NULL;'))
            '${r['id']}|${r['invoice_no']}': '${r['paid_paise']} ${r['status']}',
        };
    db.execute('SAVEPOINT health;');
    try {
      final before = states();
      for (final r in db.select('SELECT DISTINCT party_id FROM invoices;')) {
        _refreshPartyBills(r['party_id'] as String);
      }
      final after = states();
      return [for (final k in before.keys) if (before[k] != after[k]) k.split('|').skip(1).join('|')];
    } finally {
      db.execute('ROLLBACK TO health;');
      db.execute('RELEASE health;');
    }
  }

  /// Numbers of sales bills that are missing between the first and the last of a series.
  List<String> _missingNumbers() {
    final series = <String, Set<int>>{};
    final width = <String, int>{};
    for (final r in db.select("SELECT invoice_no FROM invoices WHERE doc_type = 'sale_invoice' AND status != 'draft';")) {
      final m = RegExp(r'^(.*?)(\d+)$').firstMatch(r['invoice_no'] as String);
      if (m == null || m[2]!.length > 9) continue;
      (series[m[1]!] ??= {}).add(int.parse(m[2]!));
      width[m[1]!] = max(width[m[1]!] ?? 0, m[2]!.length);
    }
    final out = <String>[];
    for (final MapEntry(key: prefix, value: used) in series.entries) {
      final sorted = used.toList()..sort();
      for (var i = 1; i < sorted.length; i++) {
        // A jump of hundreds is a new series that somebody began at 500, not missing bills.
        if (sorted[i] - sorted[i - 1] > 100) continue;
        for (var n = sorted[i - 1] + 1; n < sorted[i]; n++) {
          out.add('$prefix${'$n'.padLeft(width[prefix]!, '0')}');
        }
      }
    }
    return out;
  }

  List<HealthFinding> checkHealth() {
    final out = <HealthFinding>[];
    final bad = db.select('PRAGMA integrity_check(5);').map((r) => '${r.values.first}').where((s) => s != 'ok').toList();
    if (bad.isNotEmpty) {
      out.add(const HealthFinding(
        HealthKind.storage,
        'Part of the file is damaged',
        'Some of it cannot be read any more. Open a backup from before, under Settings, Backups, and compare. '
            'Export everything from this file first.',
      ));
      // Nothing below can be trusted when the tables themselves are broken.
      return out;
    }

    final orphans = db.select('$_orphanLines;');
    if (orphans.isNotEmpty) {
      out.add(HealthFinding(
        HealthKind.links,
        '${_count(orphans.length, 'line belongs', 'lines belong')} to no entry',
        'The entry is gone and these were left. No balance counts them. A repair writes them into the history and takes them out.',
        canRepair: true,
      ));
    }
    final loose = {
      for (final r in db.select('PRAGMA foreign_key_check;'))
        if (r['table'] != 'journal_lines' || r['parent'] != 'vouchers') '${r['table']}',
    };
    if (loose.isNotEmpty) {
      out.add(HealthFinding(
        HealthKind.links,
        'Something points to a record that is not there',
        'Found in: ${loose.map((t) => t.replaceAll('_', ' ')).join(', ')}. The app cannot know what was there. Compare with a backup from before.',
      ));
    }

    final unbalanced = _unbalanced();
    if (unbalanced.isNotEmpty) {
      out.add(HealthFinding(
        HealthKind.unbalanced,
        '${_count(unbalanced.length, 'entry does', 'entries do')} not balance',
        'Debit and credit differ, so the trial balance does not add up. A repair books the difference to the Suspense Account, '
            'where you can see it and move it to where it belongs. An entry without any lines is left for you to open and save again.',
        canRepair: unbalanced.any((r) => r['dr'] != r['cr']),
        entries: _named(unbalanced),
      ));
    }

    final totals = _wrongTotals();
    if (totals.isNotEmpty) {
      out.add(HealthFinding(
        HealthKind.entryTotals,
        '${_count(totals.length, 'entry shows', 'entries show')} another amount than it posts',
        'Balances use the posted lines. A repair makes the entry show the same amount.',
        canRepair: true,
        entries: _named(totals),
      ));
    }

    final nameless = db.select('''
      SELECT DISTINCT v.id, v.voucher_no AS name FROM journal_lines j
      INNER JOIN vouchers v ON v.id = j.voucher_id INNER JOIN accounts a ON a.id = j.account_id
      WHERE $_live AND j.party_id IS NULL AND a.code IN (?, ?);
    ''', [SystemAccountCodes.sundryDebtors, SystemAccountCodes.sundryCreditors]);
    if (nameless.isNotEmpty) {
      out.add(HealthFinding(
        HealthKind.withoutParty,
        '${_count(nameless.length, 'entry is', 'entries are')} owed by or to nobody',
        'The amount is in the total of customers or suppliers but on nobody\'s page. Open the entry and choose who it is.',
        entries: _named(nameless),
      ));
    }

    final openings = _wrongOpenings();
    if (openings.isNotEmpty) {
      out.add(HealthFinding(
        HealthKind.openings,
        '${_count(openings.length, 'opening balance is', 'opening balances are')} not what is posted',
        '${openings.take(5).map((o) => o.name).join(', ')}. Balances use what is posted. A repair makes the opening balance show that.',
        canRepair: true,
      ));
    }

    final bills = _wrongBills();
    if (bills.isNotEmpty) {
      out.add(HealthFinding(
        HealthKind.billsPaid,
        '${_count(bills.length, 'bill has', 'bills have')} the wrong paid amount',
        '${bills.take(5).join(', ')}. A repair works it out again from the payments.',
        canRepair: true,
      ));
    }

    final below = [
      for (final s in getItems(includeArchived: true)) if (s.item.tracksStock && s.onHand.milli < 0) s,
    ];
    if (below.isNotEmpty) {
      out.add(HealthFinding(
        HealthKind.stock,
        '${_count(below.length, 'item is', 'items are')} below zero',
        'More was sold than came in, so a purchase or the opening stock is missing. Count what is there and enter it.',
        items: [for (final s in below) (id: s.item.id, name: '${s.item.name}: ${s.onHand.format()} ${s.item.unit}')],
      ));
    }

    final missing = _missingNumbers();
    if (missing.isNotEmpty) {
      out.add(HealthFinding(
        HealthKind.numbers,
        '${_count(missing.length, 'bill number is', 'bill numbers are')} missing',
        '${missing.take(8).join(', ')}${missing.length > 8 ? ' and ${missing.length - 8} more' : ''}. '
            'Bills that were deleted for good leave a gap. GSTR-1 asks for the numbers you used, so be ready to explain it. '
            'Next time cancel a bill instead of deleting it.',
      ));
    }

    final far = db.select(
      "SELECT v.id, v.voucher_no || ', ' || substr(v.entry_date, 1, 10) AS name FROM vouchers v "
      'WHERE $_live AND (v.entry_date < ? OR v.entry_date > ?) ORDER BY v.entry_date;',
      ['1990', DateTime(clock().year + 2).toIso8601String()],
    );
    if (far.isNotEmpty) {
      out.add(HealthFinding(
        HealthKind.dates,
        '${_count(far.length, 'entry has', 'entries have')} a date far from today',
        'Probably a typing mistake in the year. Open the entry and correct it.',
        entries: _named(far),
      ));
    }
    return out;
  }

  /// Puts right what [checkHealth] found of these [kinds]. All of it, or nothing.
  void repairHealth(Set<HealthKind> kinds) => _runInTransaction(() {
        final done = <String>[];
        if (kinds.contains(HealthKind.links)) {
          final lost = db.select('$_orphanLines;');
          if (lost.isNotEmpty) {
            db.execute('DELETE FROM journal_lines WHERE voucher_id NOT IN (SELECT id FROM vouchers);');
            recordAuditEvent(
              eventType: 'REPAIRED',
              summary: 'Took out ${_count(lost.length, 'line', 'lines')} that belonged to no entry',
              oldValues: {'lines': [for (final r in lost) {...r}]},
            );
            done.add('lines without an entry');
          }
        }
        if (kinds.contains(HealthKind.unbalanced)) {
          for (final r in _unbalanced()) {
            final id = r['id'] as String;
            final off = (r['dr'] as num).toInt() - (r['cr'] as num).toInt();
            if (off == 0) continue;
            _repairEntry(id, 'Difference booked to Suspense', () {
              _insertRow('journal_lines', {
                'id': newUuid(),
                'voucher_id': id,
                'account_id': _systemAccountId(SystemAccountCodes.suspense),
                'debit_paise': off < 0 ? -off : 0,
                'credit_paise': off > 0 ? off : 0,
                'narration': 'Difference found by the health check',
              });
            });
            done.add('${r['name']}');
          }
        }
        if (kinds.contains(HealthKind.entryTotals)) {
          for (final r in _wrongTotals()) {
            final net = (r['lines'] as num).toInt();
            _repairEntry(r['id'] as String, 'Amount corrected to what is posted', () {
              _updateRow('vouchers', r['id'] as String, {
                'debit_paise': net > 0 ? net : 0,
                'credit_paise': net < 0 ? -net : 0,
                'amount_paise': net.abs(),
              });
            });
            done.add('${r['name']}');
          }
        }
        if (kinds.contains(HealthKind.openings)) {
          for (final o in _wrongOpenings()) {
            _updateRow(o.table, o.id, {'opening_balance_paise': o.posted});
            if (o.table == 'parties') _syncPartyOpeningDate(o.id);
            done.add('the opening balance of ${o.name}');
          }
        }
        if (kinds.contains(HealthKind.billsPaid)) {
          done.addAll(_wrongBills());
          for (final r in db.select('SELECT DISTINCT party_id FROM invoices;')) {
            _touchedParties.add(r['party_id'] as String);
          }
        }
        if (done.isNotEmpty) {
          recordAuditEvent(
            eventType: 'REPAIRED',
            summary: 'The health check repaired ${done.take(5).join(', ')}${done.length > 5 ? ' and ${done.length - 5} more' : ''}',
          );
        }
      });

  /// Changes an entry as a new version of it, so that its history shows what was there.
  void _repairEntry(String id, String reason, void Function() change) {
    final before = LedgerEntry.fromRow(_requireRow('vouchers', id, 'entry'));
    _assertDateNotLocked(before.entryDate);
    _ensureBaselineVoucherVersion(before);
    change();
    _touchVoucherParties(id);
    _updateRow('vouchers', id, {'version': before.version + 1, 'updated_at': clock().toIso8601String()});
    _recordVoucherVersion(id, before.version + 1, reason);
  }
}
