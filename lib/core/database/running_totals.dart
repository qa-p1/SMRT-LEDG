import 'package:sqlite3/common.dart';

import '../models/money.dart';
import '../models/party.dart';
import 'open_items.dart';

/// Balances that stay ready, so that a book with 100,000 entries is as quick as a new one.
///
/// Nothing here is saved: every figure comes from the entries. Temporary tables, which are not part
/// of the file, add up each account once and then follow every change to an entry. For parties they
/// only note who was touched, and those few are worked out again. SQLite undoes these notes together
/// with a change that fails.
///
/// After every test that opens a file, all of it is worked out afresh and compared.
class RunningTotals {
  final CommonDatabase db;
  RunningTotals(this.db);

  final Map<String, PartyFigures> _parties = {};

  static const _live = "v.deleted_at IS NULL AND v.status != 'cancelled'";

  /// Makes sure `temp.account_totals` is there. It has one row per account with entries.
  void prepare() {
    if (db.select("SELECT 1 FROM temp.sqlite_master WHERE name = 'account_totals';").isNotEmpty) return;
    String isLive(String row) => "($row.deleted_at IS NULL AND $row.status != 'cancelled')";
    String add(String line, String sign) => '''
      INSERT INTO account_totals SELECT $line.account_id, $sign $line.debit_paise, $sign $line.credit_paise
      FROM vouchers v WHERE v.id = $line.voucher_id AND $_live
      ON CONFLICT(account_id) DO UPDATE SET dr = dr + excluded.dr, cr = cr + excluded.cr;
    ''';
    String touch(String party) => 'INSERT OR IGNORE INTO touched_parties SELECT $party WHERE $party IS NOT NULL;';
    // A payment that was undone, or its reversal, changes what is unpaid on the other one too.
    String touchEntry(String v) => '''
      ${touch('$v.party_id')}
      INSERT OR IGNORE INTO touched_parties SELECT party_id FROM journal_lines
      WHERE voucher_id IN ($v.id, $v.reverses_id) AND party_id IS NOT NULL;
    ''';
    String touchLink(String l) => '''
      INSERT OR IGNORE INTO touched_parties SELECT party_id FROM journal_lines
      WHERE voucher_id = $l.voucher_id AND party_id IS NOT NULL;
    ''';
    db.execute('''
      CREATE TEMP TABLE account_totals (account_id TEXT PRIMARY KEY, dr INTEGER NOT NULL, cr INTEGER NOT NULL) WITHOUT ROWID;
      CREATE TEMP TABLE touched_parties (party_id TEXT PRIMARY KEY) WITHOUT ROWID;

      CREATE TEMP TRIGGER totals_line_new AFTER INSERT ON main.journal_lines BEGIN
        ${add('NEW', '')} ${touch('NEW.party_id')}
      END;
      CREATE TEMP TRIGGER totals_line_gone AFTER DELETE ON main.journal_lines BEGIN
        ${add('OLD', '-')} ${touch('OLD.party_id')}
      END;
      CREATE TEMP TRIGGER totals_line_changed AFTER UPDATE ON main.journal_lines BEGIN
        ${add('OLD', '-')} ${add('NEW', '')} ${touch('OLD.party_id')} ${touch('NEW.party_id')}
      END;
      CREATE TEMP TRIGGER totals_entry_live AFTER UPDATE ON main.vouchers WHEN ${isLive('OLD')} != ${isLive('NEW')} BEGIN
        INSERT INTO account_totals
        SELECT account_id, SUM(debit_paise) * (${isLive('NEW')} * 2 - 1), SUM(credit_paise) * (${isLive('NEW')} * 2 - 1)
        FROM journal_lines WHERE voucher_id = NEW.id GROUP BY account_id
        ON CONFLICT(account_id) DO UPDATE SET dr = dr + excluded.dr, cr = cr + excluded.cr;
      END;
      CREATE TEMP TRIGGER totals_entry_new AFTER INSERT ON main.vouchers BEGIN ${touchEntry('NEW')} END;
      CREATE TEMP TRIGGER totals_entry_gone AFTER DELETE ON main.vouchers BEGIN ${touchEntry('OLD')} END;
      CREATE TEMP TRIGGER totals_entry_changed AFTER UPDATE ON main.vouchers BEGIN
        ${touchEntry('OLD')} ${touchEntry('NEW')}
      END;
      CREATE TEMP TRIGGER totals_link_new AFTER INSERT ON main.payment_links BEGIN ${touchLink('NEW')} END;
      CREATE TEMP TRIGGER totals_link_gone AFTER DELETE ON main.payment_links BEGIN ${touchLink('OLD')} END;
      CREATE TEMP TRIGGER totals_link_changed AFTER UPDATE ON main.payment_links BEGIN
        ${touchLink('OLD')} ${touchLink('NEW')}
      END;
      CREATE TEMP TRIGGER totals_party_new AFTER INSERT ON main.parties BEGIN ${touch('NEW.id')} END;
      CREATE TEMP TRIGGER totals_party_gone AFTER DELETE ON main.parties BEGIN ${touch('OLD.id')} END;
      CREATE TEMP TRIGGER totals_party_changed AFTER UPDATE ON main.parties BEGIN ${touch('NEW.id')} END;

      INSERT INTO account_totals
      SELECT j.account_id, SUM(j.debit_paise), SUM(j.credit_paise)
      FROM journal_lines j INNER JOIN vouchers v ON v.id = j.voucher_id WHERE $_live GROUP BY j.account_id;
      INSERT INTO touched_parties SELECT id FROM parties;
    ''');
    _parties.clear();
  }

  /// Every party with its figures.
  Iterable<PartyFigures> get parties => _upToDate().values;

  PartyFigures? party(String id) => _upToDate()[id];

  Map<String, PartyFigures> _upToDate() {
    prepare();
    final touched = db.select('SELECT COUNT(*) FROM temp.touched_parties;').first.columnAt(0) as int;
    if (touched == 0) return _parties;
    final fresh = _read(all: touched > 200 && touched * 2 > _parties.length);
    // A change that is not finished may still be undone, so its figures are not kept.
    final keep = db.autocommit;
    final into = keep ? _parties : {..._parties};
    for (final r in db.select('SELECT party_id FROM temp.touched_parties;')) {
      into.remove(r.columnAt(0));
    }
    into.addAll(fresh);
    if (keep) db.execute('DELETE FROM temp.touched_parties;');
    return into;
  }

  /// Forgets everything, so that the next question is answered from the entries alone.
  void forget() {
    for (final r in db.select("SELECT name FROM temp.sqlite_master WHERE type = 'trigger' AND name LIKE 'totals_%';")) {
      db.execute('DROP TRIGGER temp.${r.columnAt(0)};');
    }
    db.execute('DROP TABLE IF EXISTS temp.account_totals; DROP TABLE IF EXISTS temp.touched_parties;');
    _parties.clear();
  }

  Map<String, PartyFigures> _read({required bool all}) {
    String only(String column) => all ? '$column IS NOT NULL' : '$column IN (SELECT party_id FROM temp.touched_parties)';
    final dues = <String, List<({DateTime day, int paise})>>{};
    for (final r in db.select(
      OpenItems.query('SELECT party_id, due, SUM(unpaid) AS n FROM item GROUP BY party_id, due ORDER BY due', only('j.party_id')),
    )) {
      final due = DateTime.parse(r['due'] as String);
      (dues[r['party_id'] as String] ??= []).add((day: due, paise: r['n'] as int));
    }
    return {
      for (final row in db.select('''
        SELECT p.*, p.rowid AS row_no, COALESCE(jl.dr, 0) AS dr, COALESCE(jl.cr, 0) AS cr,
          COALESCE(vc.entries, 0) AS entries, vc.last_entry
        FROM parties p
        LEFT JOIN (
          SELECT j.party_id, SUM(j.debit_paise) AS dr, SUM(j.credit_paise) AS cr
          FROM journal_lines j INNER JOIN vouchers v ON v.id = j.voucher_id
          WHERE ${only('j.party_id')} AND $_live GROUP BY j.party_id
        ) jl ON jl.party_id = p.id
        LEFT JOIN (
          SELECT v.party_id, COUNT(*) AS entries, MAX(v.entry_date) AS last_entry FROM vouchers v
          WHERE ${only('v.party_id')} AND $_live AND v.voucher_type != 'opening' GROUP BY v.party_id
        ) vc ON vc.party_id = p.id
        WHERE ${only('p.id')};
      '''))
        row['id'] as String: PartyFigures(
          party: Party.fromRow(row),
          debit: row['dr'] as int,
          credit: row['cr'] as int,
          entries: row['entries'] as int,
          lastEntry: row['last_entry'] as String?,
          rowNo: row['row_no'] as int,
          sortKey: (row['last_entry'] ?? row['updated_at']) as String,
          dues: dues[row['id']] ?? const [],
        ),
    };
  }
}

/// What one party's entries add up to.
class PartyFigures {
  final Party party;
  final int debit, credit, entries, rowNo;
  final String? lastEntry;
  final String sortKey;

  /// What is unpaid, by the day it falls due, oldest first.
  final List<({DateTime day, int paise})> dues;

  const PartyFigures({
    required this.party,
    required this.debit,
    required this.credit,
    required this.entries,
    required this.lastEntry,
    required this.rowNo,
    required this.sortKey,
    required this.dues,
  });

  bool get owesUs => debit > credit;

  PartySummary summary(DateTime today) {
    var overdue = 0;
    for (final d in dues) {
      if (!d.day.isBefore(today)) break;
      overdue += d.paise;
    }
    return PartySummary(
      party: party,
      totalDebit: Money.paise(debit),
      totalCredit: Money.paise(credit),
      netBalance: Money.paise(debit - credit),
      entryCount: entries,
      lastEntryDate: lastEntry == null ? null : DateTime.tryParse(lastEntry!),
      oldestUnpaidDueDate: dues.firstOrNull?.day,
      overdueAmount: Money.paise(overdue),
    );
  }
}
