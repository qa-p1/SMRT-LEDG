part of 'ledger_database.dart';

/// Finding anything by any part of it, and what the person marked as a favourite (§4 Phase 7).
extension Search on LedgerDatabase {
  /// One condition for each word of [text]: it must be in one of [fields], or be the amount in [amount].
  /// "4500" finds 4,500.00 to 4,500.99, because people remember the rupees. "4500.50" is exact.
  static ({String sql, List<Object?> args}) _words(String text, List<String> fields, String amount) {
    final args = <Object?>[];
    final all = [
      for (final word in text.toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty))
        () {
          final like = '%${word.replaceAllMapped(RegExp(r'[\\%_]'), (m) => '\\${m[0]}')}%';
          final any = [for (final f in fields) "LOWER(COALESCE($f, '')) LIKE ? ESCAPE '\\'"];
          args.addAll([for (final _ in fields) like]);
          final money = Money.tryParse(word);
          if (money != null && money.isPositive) {
            any.add('$amount BETWEEN ? AND ?');
            args.addAll([money.paise, money.paise + (word.contains('.') ? 0 : 99)]);
          }
          return '(${any.join(' OR ')})';
        }(),
    ];
    return (sql: all.isEmpty ? '0' : all.join(' AND '), args: args);
  }

  /// Entries by number, party, note, category, reference, tag or amount, newest first. The entry of a
  /// bill is left out, because the bill itself is found.
  List<LedgerEntry> searchEntries(String text, {int? limit}) {
    final w = _words(
      text,
      const ['v.voucher_no', 'v.narration', 'v.category', 'v.reference_no', 'v.tags', 'p.name'],
      'v.amount_paise',
    );
    return [
      for (final r in db.select(
        '''
        SELECT v.*, p.name AS party_name, a.name AS account_name, ta.name AS to_account_name,
          (SELECT COUNT(*) FROM entry_attachments ea WHERE ea.voucher_id = v.id AND ea.deleted_at IS NULL) AS attachment_count
        FROM vouchers v
        LEFT JOIN parties p ON p.id = v.party_id
        LEFT JOIN accounts a ON a.id = v.account_id
        LEFT JOIN accounts ta ON ta.id = v.to_account_id
        WHERE v.deleted_at IS NULL AND v.voucher_type != 'opening'
          AND (v.invoice_id IS NULL OR NOT EXISTS (SELECT 1 FROM invoices i WHERE i.ledger_entry_id = v.id))
          AND ${w.sql}
        ORDER BY v.entry_date DESC, v.entry_seq DESC ${limit == null ? '' : 'LIMIT $limit'};
        ''',
        w.args,
      ))
        LedgerEntry.fromRow(r),
    ];
  }

  /// Bills, quotes and orders by number, party, note, what is on them, tag or total, newest first.
  List<Invoice> searchBills(String text, {int? limit}) {
    final w = _words(
      text,
      const [
        'i.invoice_no', 'i.notes', 'i.tags', 'p.name',
        '(SELECT group_concat(it.item_name) FROM invoice_items it WHERE it.invoice_id = i.id)', //
      ],
      'i.grand_total_paise',
    );
    return [
      for (final r in db.select(
        '''
        SELECT i.*, p.name AS party_name, p.gstin AS party_gstin
        FROM invoices i LEFT JOIN parties p ON p.id = i.party_id
        WHERE i.deleted_at IS NULL AND ${w.sql}
        ORDER BY i.invoice_date DESC, i.created_at DESC ${limit == null ? '' : 'LIMIT $limit'};
        ''',
        w.args,
      ))
        Invoice.fromRow(r),
    ];
  }

  /// Parties whose own notes, the notes of a call or visit, or the person's own fields, hold every word of [text].
  Set<String> searchPartyNotes(String text) {
    final w = _words(
      text,
      const [
        'p.name', 'p.notes', '(SELECT group_concat(f.note) FROM party_followups f WHERE f.party_id = p.id)',
        '(SELECT group_concat(c.value) FROM custom_values c WHERE c.record_id = p.id)', //
      ],
      '0',
    );
    return {for (final r in db.select('SELECT p.id FROM parties p WHERE ${w.sql};', w.args)) r['id'] as String};
  }

  /// Favourites as "party:<id>", "item:<id>" or "report:<name>", oldest first.
  List<String> getFavourites() => [
        for (final r in db.select('SELECT kind, record_id FROM favourites ORDER BY created_at, rowid;')) '${r['kind']}:${r['record_id']}',
      ];

  void setFavourite(String key, bool isOn) {
    final at = key.indexOf(':');
    final where = [key.substring(0, at), key.substring(at + 1)];
    isOn
        ? db.execute('INSERT OR IGNORE INTO favourites (kind, record_id, created_at) VALUES (?, ?, ?);', [...where, clock().toIso8601String()])
        : db.execute('DELETE FROM favourites WHERE kind = ? AND record_id = ?;', where);
  }
}
