import '../constants/accounting_constants.dart';
import '../models/money.dart';
import '../models/open_item.dart';
import 'ledger_database.dart';

/// Leaves out a payment that a returned cheque undid, and the entry that undid it: together they are
/// nothing, and the bill the payment had settled is open again.
const kNotUndone = '''
  NOT EXISTS (
    SELECT 1 FROM vouchers undo
    WHERE undo.reverses_id = v.id AND undo.deleted_at IS NULL AND undo.status != 'cancelled'
  )
  AND (v.reverses_id IS NULL OR NOT EXISTS (
    SELECT 1 FROM vouchers undone
    WHERE undone.id = v.reverses_id AND undone.deleted_at IS NULL AND undone.status != 'cancelled'
  ))
''';

/// Works out which bills are still unpaid. Everything that talks about overdue money (Overview,
/// reminders, Collect Today, aging, interest) uses this, so they cannot disagree.
///
/// 1. A payment, return or discount named for a bill (`payment_links`) settles that bill first.
/// 2. All other payments, and anything left over from (1), settle the oldest items first.
///
/// For a party that owes us, "bills" are its debits and "payments" its credits; for a party we owe,
/// the other way round. The open items therefore always add up to the balance.
extension OpenItems on LedgerDatabase {
  static String _query(String select, {bool oneParty = false}) => '''
    WITH line AS (
      SELECT
        j.party_id, v.id AS voucher_id, v.voucher_no, v.voucher_type, v.entry_date, v.entry_seq,
        v.invoice_id, v.due_date, SUM(j.debit_paise - j.credit_paise) AS net
      FROM journal_lines j
      INNER JOIN vouchers v ON v.id = j.voucher_id
      WHERE ${oneParty ? 'j.party_id = ?' : 'j.party_id IS NOT NULL'}
        AND v.deleted_at IS NULL AND v.status != 'cancelled' AND $kNotUndone
      GROUP BY j.party_id, v.id
    ),
    side AS (
      SELECT party_id, CASE WHEN SUM(net) < 0 THEN -1 ELSE 1 END AS sign
      FROM line GROUP BY party_id HAVING SUM(net) != 0
    ),
    signed AS (
      SELECT line.*, line.net * side.sign AS amount FROM line INNER JOIN side USING (party_id)
    ),
    linked AS (
      SELECT s.party_id, l.invoice_id, SUM(l.amount_paise) AS paid
      FROM payment_links l INNER JOIN signed s ON s.voucher_id = l.voucher_id
      WHERE s.amount < 0
      GROUP BY s.party_id, l.invoice_id
    ),
    bill AS (
      SELECT s.*, s.amount - MIN(s.amount, COALESCE(l.paid, 0)) AS rest
      FROM signed s
      LEFT JOIN linked l ON l.party_id = s.party_id AND l.invoice_id = s.invoice_id
        AND s.voucher_type IN ('sale_invoice', 'purchase_bill', 'sale_debit_note')
      WHERE s.amount > 0
    ),
    pool AS (
      SELECT party_id, SUM(paid) AS paid FROM (
        SELECT party_id, -amount AS paid FROM signed WHERE amount < 0
        UNION ALL
        SELECT party_id, rest - amount FROM bill
      ) GROUP BY party_id
    ),
    queue AS (
      SELECT bill.*, COALESCE(pool.paid, 0) AS paid,
        SUM(rest) OVER (PARTITION BY bill.party_id ORDER BY entry_date, entry_seq) AS up_to
      FROM bill LEFT JOIN pool USING (party_id)
    ),
    item AS (
      SELECT queue.*, MIN(rest, up_to - queue.paid) AS unpaid,
        CASE WHEN COALESCE(due_date, '') != '' THEN substr(due_date, 1, 10)
          ELSE date(substr(entry_date, 1, 10), '+' || p.credit_days || ' days') END AS due
      FROM queue INNER JOIN parties p ON p.id = queue.party_id
      WHERE rest > 0 AND up_to > queue.paid
    )
    $select;
  ''';

  /// What [partyId] has not paid yet (or what we have not paid them), oldest first.
  List<OpenItem> getOpenItems(String partyId) => [
        for (final r in db.select(
          _query('SELECT * FROM item ORDER BY entry_date, entry_seq', oneParty: true),
          [partyId],
        ))
          OpenItem(
            partyId: partyId,
            voucherId: r['voucher_id'] as String,
            voucherNo: r['voucher_no'] as String,
            voucherType: VoucherType.fromValue(r['voucher_type'] as String?),
            entryDate: DateTime.parse(r['entry_date'] as String),
            dueDate: DateTime.parse(r['due'] as String),
            amount: Money.paise(r['amount'] as int),
            unpaid: Money.paise(r['unpaid'] as int),
          ),
      ];

  /// What falls due on each day, in ([owedToUs]) or out. Late amounts are on their own past day.
  List<({DateTime due, bool owedToUs, Money unpaid})> getDueAmounts() => [
        for (final r in db.select(
          _query('SELECT due, net > 0 AS ours, SUM(unpaid) AS n FROM item GROUP BY due, net > 0 ORDER BY due'),
        ))
          (due: DateTime.parse(r['due'] as String), owedToUs: r['ours'] == 1, unpaid: Money.paise(r['n'] as int)),
      ];

  /// Per party: the oldest due date among unpaid items, how much is past its due date, and the
  /// unpaid amount by age in days past due (not yet due, 1–30, 31–60, 61–90, over 90).
  Map<String, OpenItemTotals> getOpenItemTotals({String? partyId}) {
    final today = DateTime.now();
    final day = DateTime(today.year, today.month, today.day).toIso8601String().substring(0, 10);
    String bucket(String when) => 'SUM(CASE WHEN $when THEN unpaid ELSE 0 END)';
    return {
      for (final r in db.select(
        _query(
          '''
          SELECT party_id, MIN(due) AS due,
            MAX(0, CAST(julianday('$day') - julianday(MIN(due)) AS INTEGER)) AS days,
            ${bucket('age <= 0')} AS b0,
            ${bucket('age BETWEEN 1 AND 30')} AS b1,
            ${bucket('age BETWEEN 31 AND 60')} AS b2,
            ${bucket('age BETWEEN 61 AND 90')} AS b3,
            ${bucket('age > 90')} AS b4
          FROM (
            SELECT party_id, due, unpaid,
              CAST(julianday('$day') - julianday(due) AS INTEGER) AS age
            FROM item
          ) GROUP BY party_id
          ''',
          oneParty: partyId != null,
        ),
        [?partyId],
      ))
        r['party_id'] as String: OpenItemTotals(
          oldestDueDate: DateTime.parse(r['due'] as String),
          maxDaysOverdue: r['days'] as int,
          byAge: [for (var i = 0; i < 5; i++) Money.paise(r['b$i'] as int)],
        ),
    };
  }

  /// How many parties have something to collect on each of the next [days] days, starting today: a
  /// bill that falls due, or a follow-up set for that day. Parties marked "do not remind" are left
  /// out. This feeds the reminders on the phone, so it holds numbers and no names.
  Map<DateTime, int> getDueCounts({int days = 7}) {
    final now = DateTime.now();
    String day(int offset) =>
        DateTime(now.year, now.month, now.day + offset).toIso8601String().substring(0, 10);
    return {
      for (final r in db.select(
        _query('''
          SELECT day, COUNT(DISTINCT party_id) AS n FROM (
            SELECT party_id, due AS day FROM item WHERE net > 0
            UNION ALL
            SELECT f.party_id, substr(f.follow_up_date, 1, 10) FROM party_followups f
            INNER JOIN side ON side.party_id = f.party_id AND side.sign = 1
            WHERE COALESCE(f.follow_up_date, '') != ''
          )
          INNER JOIN parties p ON p.id = party_id
          WHERE p.do_not_remind = 0 AND p.is_archived = 0 AND day >= ? AND day < ?
          GROUP BY day ORDER BY day
        '''),
        [day(0), day(days)],
      ))
        DateTime.parse(r['day'] as String): r['n'] as int,
    };
  }
}

class OpenItemTotals {
  final DateTime oldestDueDate;
  final int maxDaysOverdue;

  /// Not yet due, 1–30, 31–60, 61–90 and over 90 days past due.
  final List<Money> byAge;

  const OpenItemTotals({
    required this.oldestDueDate,
    required this.maxDaysOverdue,
    required this.byAge,
  });

  Money get overdue => byAge.skip(1).fold(Money.zero, (t, m) => t + m);
}
