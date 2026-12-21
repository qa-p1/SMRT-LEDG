part of 'ledger_database.dart';

/// Bank statements next to the books (§4 Phase 5).
extension Banking on LedgerDatabase {
  static const _live = "v.deleted_at IS NULL AND v.status != 'cancelled'";

  /// Adds the lines of a statement. Lines that are there already, from a statement that overlaps, are
  /// left out: the same day, amount, text and balance, as many times as before.
  ({int added, int known}) importBankLines(String accountId, List<BankLine> lines) => _runInTransaction(() {
        if (!_isMoneyAccount(accountId)) throw const FinancialIntegrityException('Choose a bank account.');
        String keyOf(DateTime day, int amount, String text, String reference, int? balance) =>
            '${_dayText(day)}|$amount|${text.toLowerCase()}|${reference.toLowerCase()}|${balance ?? ''}';
        final there = <String, int>{};
        for (final r in db.select('SELECT * FROM bank_lines WHERE account_id = ?;', [accountId])) {
          final k = keyOf(DateTime.parse(r['day'] as String), r['amount_paise'] as int, r['description'] as String,
              r['reference'] as String, r['balance_paise'] as int?);
          there[k] = (there[k] ?? 0) + 1;
        }
        final batch = newUuid();
        var seq = (db.select('SELECT COALESCE(MAX(seq), 0) AS n FROM bank_lines;').first['n'] as num).toInt();
        var added = 0, known = 0;
        for (final l in lines) {
          final k = keyOf(l.day, l.amount.paise, l.description, l.reference, l.balance?.paise);
          if ((there[k] ?? 0) > 0) {
            there[k] = there[k]! - 1;
            known++;
            continue;
          }
          _insertRow('bank_lines', {
            'id': newUuid(),
            'seq': ++seq,
            'account_id': accountId,
            'batch_id': batch,
            'day': _dayText(l.day),
            'description': l.description,
            'reference': l.reference,
            'amount_paise': l.amount.paise,
            'balance_paise': l.balance?.paise,
            'created_at': clock().toIso8601String(),
          });
          added++;
        }
        if (added > 0) {
          recordAuditEvent(eventType: 'STATEMENT_IMPORTED', summary: 'Added $added lines of a bank statement');
        }
        return (added: added, known: known);
      });

  /// Takes the last imported statement out again, unless some of its lines are in use.
  void undoLastImport(String accountId) => _runInTransaction(() {
        final last = db.select('SELECT batch_id FROM bank_lines WHERE account_id = ? ORDER BY seq DESC LIMIT 1;', [accountId]);
        if (last.isEmpty) return;
        final batch = last.first['batch_id'];
        final used = db.select(
          'SELECT COUNT(*) AS n FROM bank_matches m INNER JOIN bank_lines l ON l.id = m.line_id WHERE l.batch_id = ?;',
          [batch],
        ).first['n'] as int;
        if (used > 0) {
          throw FinancialIntegrityException('$used of its lines are matched. Take those matches off first.');
        }
        db.execute('DELETE FROM bank_lines WHERE batch_id = ?;', [batch]);
        recordAuditEvent(eventType: 'STATEMENT_REMOVED', summary: 'Took the last bank statement out');
      });

  /// What each live entry moved on [accountId], in the order of the books.
  List<BankMatch> _movements(String accountId, {String where = '', List<Object?> args = const []}) => [
        for (final r in db.select(
          '''
          SELECT v.id, v.voucher_no, v.entry_date, v.reference_no, v.category, v.narration, p.name AS party,
            SUM(j.debit_paise - j.credit_paise) AS moved
          FROM journal_lines j INNER JOIN vouchers v ON v.id = j.voucher_id LEFT JOIN parties p ON p.id = v.party_id
          WHERE j.account_id = ? AND $_live AND v.voucher_type != 'opening' $where
          GROUP BY v.id HAVING moved != 0 ORDER BY v.entry_date, v.entry_seq;
          ''',
          [accountId, ...args],
        ))
          BankMatch(
            voucherId: r['id'] as String,
            voucherNo: r['voucher_no'] as String,
            day: DateTime.parse(r['entry_date'] as String),
            about: [r['party'], r['narration'], if (r['party'] == null && r['narration'] == '') r['category']]
                .whereType<String>()
                .where((t) => t.isNotEmpty)
                .join(' · '),
            reference: r['reference_no'] as String,
            amount: Money.paise(r['moved'] as int),
          ),
      ];

  List<BankLine> getBankLines(String accountId, {DateTime? from, DateTime? to}) {
    final moved = {
      for (final m in _movements(accountId, where: 'AND v.id IN (SELECT voucher_id FROM bank_matches WHERE account_id = ?)', args: [accountId]))
        m.voucherId: m,
    };
    final matches = <String, List<BankMatch>>{};
    for (final r in db.select('SELECT * FROM bank_matches WHERE account_id = ?;', [accountId])) {
      final m = moved[r['voucher_id']];
      if (m != null) (matches[r['line_id'] as String] ??= []).add(m);
    }
    return [
      for (final r in db.select(
        'SELECT * FROM bank_lines WHERE account_id = ?1 AND (?2 IS NULL OR day >= ?2) AND (?3 IS NULL OR day <= ?3) ORDER BY day DESC, seq DESC;',
        [accountId, from == null ? null : _dayText(from), to == null ? null : _dayText(to)],
      ))
        BankLine(
          id: r['id'] as String,
          day: DateTime.parse(r['day'] as String),
          description: r['description'] as String,
          reference: r['reference'] as String,
          amount: Money.paise(r['amount_paise'] as int),
          balance: r['balance_paise'] == null ? null : Money.paise(r['balance_paise'] as int),
          isIgnored: r['is_ignored'] == 1,
          matches: matches[r['id']] ?? const [],
        ),
    ];
  }

  /// Entries on the account that no statement line stands for yet.
  List<BankMatch> getUnmatchedMovements(String accountId, {DateTime? to}) => _movements(
        accountId,
        where: 'AND v.id NOT IN (SELECT voucher_id FROM bank_matches WHERE account_id = ?)'
            '${to == null ? '' : ' AND v.entry_date < ?'}',
        args: [accountId, if (to != null) DateTime(to.year, to.month, to.day + 1).toIso8601String()],
      );

  static String _digitsAndLetters(String s) => s.toLowerCase().replaceAll(RegExp('[^a-z0-9]'), '');

  /// For each open line, the entry that fits, or what was done with lines like it before.
  ///
  /// An entry fits when the amount is the same and it is at most 7 days away; a cheque may take 3
  /// months. It is sure when its reference or the party's name is in the line, or when it is the only
  /// one that fits and this line the only one it fits.
  Map<String, BankSuggestion> suggestBankMatches(String accountId) {
    final lines = [for (final l in getBankLines(accountId)) if (!l.isMatched && !l.isIgnored) l];
    if (lines.isEmpty) return const {};
    final free = getUnmatchedMovements(accountId);
    final byAmount = <int, List<BankMatch>>{};
    for (final m in free) {
      (byAmount[m.amount.paise] ??= []).add(m);
    }
    final parties = {for (final p in getPartySummaries()) p.party.name: p.party.id};
    final rules = getBankRules();
    int gap(BankLine l, BankMatch m) =>
        DateTime.utc(l.day.year, l.day.month, l.day.day).difference(DateTime.utc(m.day.year, m.day.month, m.day.day)).inDays;
    final cheques = {
      for (final r in db.select("SELECT id FROM vouchers WHERE payment_mode = 'cheque';")) r['id'] as String,
    };

    final fits = <String, List<BankMatch>>{};
    final wantedBy = <String, int>{};
    for (final l in lines) {
      fits[l.id] = [
        for (final m in byAmount[l.amount.paise] ?? const <BankMatch>[])
          if (gap(l, m) case final d when d >= -7 && d <= (cheques.contains(m.voucherId) ? 92 : 7)) m,
      ];
      for (final m in fits[l.id]!) {
        wantedBy[m.voucherId] = (wantedBy[m.voucherId] ?? 0) + 1;
      }
    }

    bool named(BankLine l, BankMatch m) {
      final text = _digitsAndLetters('${l.description} ${l.reference}');
      final ref = _digitsAndLetters(m.reference);
      if (ref.length >= 5 && text.contains(ref)) return true;
      final who = _digitsAndLetters(m.about.split(' · ').first);
      return who.length >= 4 && text.contains(who);
    }

    final out = <String, BankSuggestion>{};
    final taken = <String>{};
    void settle(BankLine l, BankMatch m, {required bool sure}) {
      out[l.id] = BankSuggestion(l.id, entry: m, isSure: sure);
      taken.add(m.voucherId);
    }

    for (final l in lines) {
      final m = fits[l.id]!.where((m) => !taken.contains(m.voucherId) && named(l, m)).toList()
        ..sort((a, b) => gap(l, a).abs().compareTo(gap(l, b).abs()));
      if (m.isNotEmpty) settle(l, m.first, sure: true);
    }
    for (final l in lines) {
      if (out.containsKey(l.id)) continue;
      final left = fits[l.id]!.where((m) => !taken.contains(m.voucherId)).toList()
        ..sort((a, b) => gap(l, a).abs().compareTo(gap(l, b).abs()));
      if (left.isNotEmpty) {
        settle(l, left.first, sure: left.length == 1 && fits[l.id]!.length == 1 && wantedBy[left.first.voucherId] == 1);
        continue;
      }
      final text = l.description.toLowerCase();
      final rule = rules.where((r) => r.isDeposit == l.amount.isPositive && text.contains(r.words.toLowerCase())).firstOrNull;
      final plain = _digitsAndLetters(l.description);
      final party = rule?.partyId ??
          parties.entries
              .where((e) => _digitsAndLetters(e.key).length >= 4 && plain.contains(_digitsAndLetters(e.key)))
              .firstOrNull
              ?.value;
      out[l.id] = BankSuggestion(l.id, partyId: rule == null || rule.category.isEmpty ? party : null, category: rule?.category ?? _usualCategory(l));
    }
    return out;
  }

  static String _usualCategory(BankLine l) {
    final t = l.description.toLowerCase();
    if (l.amount.isPositive) {
      return RegExp(r'\bint(erest)?\b.*(pd|paid|cr|capital)|interest').hasMatch(t) ? 'Bank interest' : '';
    }
    return RegExp(r'\bchgs?\b|charge|\bfee\b|sms alert|min(imum)? bal|\bamc\b').hasMatch(t) ? 'Bank Charges' : '';
  }

  /// Says that [lineId] stands for these entries. Their amounts must add up to the line.
  void matchBankLine(String lineId, List<String> voucherIds) => _runInTransaction(() {
        final line = _requireRow('bank_lines', lineId, 'line');
        final account = line['account_id'] as String;
        final marks = List.filled(voucherIds.length, '?').join(', ');
        final moved = voucherIds.isEmpty
            ? const <BankMatch>[]
            : _movements(account, where: 'AND v.id IN ($marks)', args: voucherIds);
        final sum = moved.fold(0, (t, m) => t + m.amount.paise);
        if (moved.length != voucherIds.toSet().length || sum != line['amount_paise']) {
          throw FinancialIntegrityException(
            'The entries add up to ${Money.paise(sum).abs().format()}, but the bank moved ${Money.paise(line['amount_paise'] as int).abs().format()}.',
          );
        }
        db.execute('DELETE FROM bank_matches WHERE line_id = ?;', [lineId]);
        for (final m in moved) {
          if (db.select('SELECT 1 FROM bank_matches WHERE voucher_id = ? AND account_id = ?;', [m.voucherId, account]).isNotEmpty) {
            throw FinancialIntegrityException('${m.voucherNo} is matched with another line already.');
          }
          _insertRow('bank_matches', {
            'line_id': lineId, 'voucher_id': m.voucherId, 'account_id': account, 'amount_paise': m.amount.paise, //
          });
        }
        _updateRow('bank_lines', lineId, {'is_ignored': 0});
      });

  void unmatchBankLine(String lineId) =>
      _runInTransaction(() => db.execute('DELETE FROM bank_matches WHERE line_id = ?;', [lineId]));

  void ignoreBankLine(String lineId, {bool ignored = true}) => _runInTransaction(() {
        if (ignored) db.execute('DELETE FROM bank_matches WHERE line_id = ?;', [lineId]);
        _updateRow('bank_lines', lineId, {'is_ignored': ignored ? 1 : 0});
      });

  /// Matches everything that is sure. Returns how many.
  int autoMatchBankLines(String accountId) => _runInTransaction(() {
        final sure = suggestBankMatches(accountId).values.where((s) => s.isSure && s.entry != null).toList();
        for (final s in sure) {
          matchBankLine(s.lineId, [s.entry!.voucherId]);
        }
        if (sure.isNotEmpty) recordAuditEvent(eventType: 'BANK_MATCHED', summary: 'Matched ${sure.length} bank lines');
        return sure.length;
      });

  /// Makes the entry for a line and matches it: money of or to a party, moved to another account of
  /// ours, or an expense or income. With [remember], lines with the same words get the same answer.
  String entryFromBankLine(
    String lineId, {
    String? partyId,
    String category = '',
    String? otherAccountId,
    String narration = '',
    String remember = '',
  }) =>
      _runInTransaction(() {
        final r = _requireRow('bank_lines', lineId, 'line');
        final account = r['account_id'] as String;
        final amount = Money.paise(r['amount_paise'] as int);
        final into = amount.isPositive;
        final text = narration.trim().isEmpty ? r['description'] as String : narration.trim();
        final day = DateTime.parse(r['day'] as String);
        final mode = RegExp('upi', caseSensitive: false).hasMatch(r['description'] as String)
            ? PaymentMode.upi
            : PaymentMode.bankTransfer;
        final String id;
        if (otherAccountId != null) {
          if (otherAccountId == account) throw const FinancialIntegrityException('Choose another account.');
          id = addLedgerEntry(
            voucherType: VoucherType.contra, amount: amount.abs(), entryDate: day,
            accountId: into ? otherAccountId : account, toAccountId: into ? account : otherAccountId,
            paymentMode: mode, referenceNo: r['reference'] as String, narration: text, //
          );
        } else {
          final interest = category == 'Bank interest' && into;
          id = interest
              ? saveOwnLines(
                  type: VoucherType.cashIn, date: day, category: category, narration: text, mode: mode,
                  lines: [
                    EntryLine(accountId: account, debit: amount),
                    EntryLine(accountId: _systemAccountId(SystemAccountCodes.interestIncome), credit: amount),
                  ], //
                )
              : addLedgerEntry(
                  voucherType: partyId != null
                      ? (into ? VoucherType.youGot : VoucherType.youGave)
                      : (into ? VoucherType.cashIn : VoucherType.cashOut),
                  amount: amount.abs(), entryDate: day, partyId: partyId, accountId: account,
                  category: category, paymentMode: mode, referenceNo: r['reference'] as String, narration: text, //
                );
        }
        matchBankLine(lineId, [id]);
        if (remember.trim().length >= 3 && otherAccountId == null) {
          db.execute('DELETE FROM bank_rules WHERE LOWER(words) = LOWER(?) AND is_deposit = ?;', [remember.trim(), into ? 1 : 0]);
          _insertRow('bank_rules', {
            'id': newUuid(), 'words': remember.trim(), 'is_deposit': into ? 1 : 0, 'party_id': partyId,
            'category': partyId == null ? category : '', 'created_at': clock().toIso8601String(), //
          });
        }
        return id;
      });

  List<BankRule> getBankRules() => [
        for (final r in db.select('SELECT * FROM bank_rules ORDER BY length(words) DESC, words COLLATE NOCASE;'))
          BankRule(
            id: r['id'] as String,
            words: r['words'] as String,
            isDeposit: r['is_deposit'] == 1,
            partyId: r['party_id'] as String?,
            category: r['category'] as String,
          ),
      ];

  void deleteBankRule(String id) => _runInTransaction(() => db.execute('DELETE FROM bank_rules WHERE id = ?;', [id]));

  /// An entry that was changed, cancelled or deleted no longer stands for the line it was matched with.
  void _dropWrongMatches(String voucherId) {
    for (final m in db.select('SELECT * FROM bank_matches WHERE voucher_id = ?;', [voucherId])) {
      final now = _movements(m['account_id'] as String, where: 'AND v.id = ?', args: [voucherId]).firstOrNull;
      if (now?.amount.paise == m['amount_paise']) continue;
      db.execute('DELETE FROM bank_matches WHERE line_id = ?;', [m['line_id']]);
    }
  }

  /// Books and bank on one day (a bank reconciliation statement).
  BankPosition getBankPosition(String accountId, DateTime day) {
    final until = _dayText(day);
    final next = DateTime(day.year, day.month, day.day + 1).toIso8601String();
    // An entry of last month whose line is on next month's statement was not at the bank on [day].
    final open = _movements(
      accountId,
      where: '''AND v.entry_date < ? AND v.id NOT IN (
        SELECT m.voucher_id FROM bank_matches m INNER JOIN bank_lines l ON l.id = m.line_id
        WHERE m.account_id = ? AND l.day <= ?
      ) AND v.entry_date >= COALESCE((SELECT MIN(day) FROM bank_lines WHERE account_id = ?), '')''',
      args: [next, accountId, until, accountId],
    );
    final notInBooks = (db.select(
      '''
      SELECT COALESCE(SUM(l.amount_paise), 0) AS n FROM bank_lines l
      WHERE l.account_id = ? AND l.day <= ? AND l.is_ignored = 0 AND NOT EXISTS (
        SELECT 1 FROM bank_matches m INNER JOIN vouchers v ON v.id = m.voucher_id
        WHERE m.line_id = l.id AND v.entry_date < ?
      );
      ''',
      [accountId, until, next],
    ).first['n'] as num)
        .toInt();
    final last = db.select(
      'SELECT balance_paise FROM bank_lines WHERE account_id = ? AND day <= ? AND balance_paise IS NOT NULL ORDER BY day DESC, seq DESC LIMIT 1;',
      [accountId, until],
    ).firstOrNull;
    Money sum(bool Function(Money) test) => open.where((m) => test(m.amount)).fold(Money.zero, (t, m) => t + m.amount.abs());
    return BankPosition(
      day: day,
      books: _balanceOf(accountId, until: day),
      moneyInNotAtBank: sum((m) => m.isPositive),
      moneyOutNotAtBank: sum((m) => m.isNegative),
      notInBooks: Money.paise(notInBooks),
      bank: last == null ? null : Money.paise(last['balance_paise'] as int),
    );
  }
}
