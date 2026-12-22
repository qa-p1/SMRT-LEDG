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
  static String query(String select, String parties) => '''
    WITH line AS (
      SELECT
        j.party_id, v.id AS voucher_id, v.voucher_no, v.voucher_type, v.entry_date, v.entry_seq,
        v.invoice_id, v.due_date, SUM(j.debit_paise - j.credit_paise) AS net
      FROM journal_lines j
      INNER JOIN vouchers v ON v.id = j.voucher_id
      WHERE $parties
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
          query('SELECT * FROM item ORDER BY entry_date, entry_seq', 'j.party_id = ?'),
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
  List<({DateTime due, bool owedToUs, Money unpaid})> getDueAmounts() {
    final days = <(DateTime, bool), int>{};
    for (final p in totals.parties) {
      for (final d in p.dues) {
        final key = (d.day, p.owesUs);
        days[key] = (days[key] ?? 0) + d.paise;
      }
    }
    return [
      for (final MapEntry(key: (due, ours), :value) in days.entries) (due: due, owedToUs: ours, unpaid: Money.paise(value)),
    ]..sort((a, b) => a.due.compareTo(b.due));
  }

  /// Per party: the oldest due date among unpaid items, how much is past its due date, and the
  /// unpaid amount by age in days past due (not yet due, 1–30, 31–60, 61–90, over 90).
  Map<String, OpenItemTotals> getOpenItemTotals() {
    final now = DateTime.now(), today = DateTime.utc(now.year, now.month, now.day);
    int age(DateTime d) => today.difference(DateTime.utc(d.year, d.month, d.day)).inDays;
    return {
      for (final p in totals.parties)
        if (p.dues.isNotEmpty)
          p.party.id: () {
            final byAge = List.filled(5, 0);
            for (final d in p.dues) {
              final days = age(d.day);
              byAge[days <= 0 ? 0 : days <= 30 ? 1 : days <= 60 ? 2 : days <= 90 ? 3 : 4] += d.paise;
            }
            final oldest = p.dues.first.day, late = age(oldest);
            return OpenItemTotals(
              oldestDueDate: oldest,
              maxDaysOverdue: late < 0 ? 0 : late,
              byAge: [for (final a in byAge) Money.paise(a)],
            );
          }(),
    };
  }

  /// How many parties have something to collect on each of the next [days] days, starting today: a
  /// bill that falls due, or a follow-up set for that day. Parties marked "do not remind" are left
  /// out. This feeds the reminders on the phone, so it holds numbers and no names.
  Map<DateTime, int> getDueCounts({int days = 7}) {
    final now = DateTime.now();
    final from = DateTime(now.year, now.month, now.day), until = DateTime(now.year, now.month, now.day + days);
    final who = <DateTime, Set<String>>{};
    void add(DateTime day, String party) {
      if (!day.isBefore(from) && day.isBefore(until)) (who[day] ??= {}).add(party);
    }

    final asked = <String>{};
    for (final p in totals.parties) {
      if (!p.owesUs || p.party.doNotRemind || p.party.isArchived) continue;
      asked.add(p.party.id);
      for (final d in p.dues) {
        add(d.day, p.party.id);
      }
    }
    for (final r in db.select(
      "SELECT DISTINCT party_id, substr(follow_up_date, 1, 10) AS day FROM party_followups WHERE COALESCE(follow_up_date, '') != '';",
    )) {
      if (asked.contains(r['party_id'])) add(DateTime.parse(r['day'] as String), r['party_id'] as String);
    }
    return {for (final d in who.keys.toList()..sort()) d: who[d]!.length};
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
