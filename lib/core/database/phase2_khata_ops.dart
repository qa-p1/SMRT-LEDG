import 'dart:math';

import '../constants/accounting_constants.dart';
import '../models/money.dart';
import '../models/open_item.dart';
import '../models/party.dart';
import '../models/vault_entities.dart';
import '../services/vcf_contact_parser.dart';
import '../utils/date_helpers.dart';
import '../utils/phone.dart';
import 'access_control.dart';
import 'ledger_database.dart';
import 'open_items.dart';

/// Phase 2 Modular Database Operations on [LedgerDatabase]:
/// - Optional Branches / Locations
/// - Encrypted-at-rest Entry Attachments (bill photos, voice notes)
/// - Entry Templates & Recurring Khata rules
/// - Party Follow-ups (Call/Visit logs, Promise-to-Pay) & "Collect Today" route queue
/// - Party Payment Behaviour Score (on-time % & average delay days)
/// - Split Payment Modes (multi-leg balanced journal vouchers)
/// - Explicit Overdue Interest Calculator & Posting + Bad-Debt Write-Off
/// - Offline vCard (`.vcf`) Contact Import
extension Phase2KhataOps on LedgerDatabase {
  // ---------------------------------------------------------------------------
  // 2. Branches / Locations Inside a Single File (§4 Phase 2)
  // ---------------------------------------------------------------------------

  List<BranchRecord> getBranches({bool includeArchived = false}) {
    final where = includeArchived ? '' : 'WHERE is_archived = 0';
    final rows = db.select(
      'SELECT * FROM branches $where ORDER BY is_default DESC, name ASC;',
    );
    return rows.map(BranchRecord.fromRow).toList();
  }

  String saveBranch({
    String? id,
    required String name,
    String code = '',
    String address = '',
    String stateCode = '',
    bool isDefault = false,
  }) {
    authorize(const Access(settings: true));
    return runInTransaction(() {
      final now = DateTime.now().toIso8601String();
      if (isDefault) {
        db.execute('UPDATE branches SET is_default = 0;');
      }
      if (id == null) {
        final newId = newUuid();
        db.execute(
          '''
          INSERT INTO branches (id, name, code, address, state_code, is_default, is_archived, created_at)
          VALUES (?, ?, ?, ?, ?, ?, 0, ?);
          ''',
          [
            newId,
            name.trim(),
            code.trim().toUpperCase(),
            address.trim(),
            stateCode.trim(),
            isDefault ? 1 : 0,
            now,
          ],
        );
        recordAuditEvent(
          eventType: 'BRANCH_ADDED',
          summary: 'Added branch: ${name.trim()}',
          entityType: 'branch',
          entityId: newId,
        );
        return newId;
      } else {
        db.execute(
          '''
          UPDATE branches SET name = ?, code = ?, address = ?, state_code = ?, is_default = ?
          WHERE id = ?;
          ''',
          [
            name.trim(),
            code.trim().toUpperCase(),
            address.trim(),
            stateCode.trim(),
            isDefault ? 1 : 0,
            id,
          ],
        );
        recordAuditEvent(
          eventType: 'BRANCH_UPDATED',
          summary: 'Updated branch: ${name.trim()}',
          entityType: 'branch',
          entityId: id,
        );
        return id;
      }
    });
  }

  void archiveBranch(String branchId, {bool archived = true}) {
    authorize(const Access(settings: true));
    runInTransaction(() {
      final rows = db.select('SELECT name FROM branches WHERE id = ?;', [branchId]);
      if (rows.isEmpty) throw const FinancialIntegrityException('That branch no longer exists.');
      db.execute(
        'UPDATE branches SET is_archived = ? WHERE id = ?;',
        [archived ? 1 : 0, branchId],
      );
      recordAuditEvent(
        eventType: archived ? 'BRANCH_ARCHIVED' : 'BRANCH_UNARCHIVED',
        summary: '${archived ? "Archived" : "Brought back"} branch ${rows.first['name']}',
        entityType: 'branch',
        entityId: branchId,
      );
    });
  }

  // ---------------------------------------------------------------------------
  // 3. Encrypted-at-Rest Bill Photos & Voice Note Attachments (§4 Phase 2)
  // ---------------------------------------------------------------------------

  String addEntryAttachment({
    required String voucherId,
    required String fileName,
    required String mimeType,
    required String attachmentType, // 'photo', 'voice', 'document'
    required String dataBase64,
    required int sizeBytes,
  }) {
    final id = newUuid();
    db.execute(
      '''
      INSERT INTO entry_attachments (
        id, voucher_id, file_name, mime_type, attachment_type,
        data_base64, size_bytes, created_at
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?);
      ''',
      [
        id,
        voucherId,
        fileName.trim(),
        mimeType.trim(),
        attachmentType,
        dataBase64,
        sizeBytes,
        DateTime.now().toIso8601String(),
      ],
    );
    recordAuditEvent(
      eventType: 'ATTACHMENT_ADDED',
      summary: 'Added $attachmentType ${fileName.trim()}',
      entityType: 'voucher',
      entityId: voucherId,
    );
    return id;
  }

  List<EntryAttachment> getAttachmentsForVoucher(String voucherId) {
    final rows = db.select(
      'SELECT * FROM entry_attachments WHERE voucher_id = ? AND deleted_at IS NULL ORDER BY created_at DESC;',
      [voucherId],
    );
    return rows.map(EntryAttachment.fromRow).toList();
  }

  /// The entry an attachment belongs to, or null when it does not exist.
  String? voucherIdOfAttachment(String attachmentId) => db
      .select('SELECT voucher_id FROM entry_attachments WHERE id = ?;', [attachmentId])
      .firstOrNull?['voucher_id'] as String?;

  /// Hides an attachment. It stays in the file until its entry is purged, because a bill photo is
  /// evidence for the entry. Refused while the entry's date is locked.
  void deleteEntryAttachment(String attachmentId) {
    runInTransaction(() {
      final rows = db.select(
        '''
        SELECT a.file_name, a.voucher_id, v.entry_date
        FROM entry_attachments a JOIN vouchers v ON v.id = a.voucher_id
        WHERE a.id = ? AND a.deleted_at IS NULL;
        ''',
        [attachmentId],
      );
      if (rows.isEmpty) return;
      final row = rows.first;
      assertDateNotLocked(DateTime.parse(row['entry_date'] as String));
      db.execute(
        'UPDATE entry_attachments SET deleted_at = ?, deleted_by = ? WHERE id = ?;',
        [DateTime.now().toIso8601String(), activeProfileName, attachmentId],
      );
      recordAuditEvent(
        eventType: 'ATTACHMENT_REMOVED',
        summary: 'Removed ${row['file_name']}',
        entityType: 'voucher',
        entityId: row['voucher_id'] as String,
      );
    });
  }

  // ---------------------------------------------------------------------------
  // 4. Entry Templates & Recurring Khata Rules (§4 Phase 2)
  // ---------------------------------------------------------------------------

  List<EntryTemplate> getEntryTemplates() {
    final rows = db.select('SELECT * FROM entry_templates ORDER BY name ASC;');
    return rows.map(EntryTemplate.fromRow).toList();
  }

  String saveEntryTemplate({
    String? id,
    required String name,
    required VoucherType voucherType,
    required Money amount,
    PaymentMode paymentMode = PaymentMode.cash,
    String category = 'General',
    String narration = '',
    QtyMilli? quantity,
    Money? unitRate,
    String unit = 'PCS',
  }) {
    if (name.trim().isEmpty) throw ArgumentError('Give the template a name.');
    return runInTransaction(() {
      final tid = id ?? newUuid();
      db.execute(
        '''
        INSERT INTO entry_templates (
          id, name, voucher_type, amount_paise, payment_mode, category,
          narration, qty_milli, rate_paise, unit, created_at
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT (id) DO UPDATE SET
          name = excluded.name, voucher_type = excluded.voucher_type,
          amount_paise = excluded.amount_paise, payment_mode = excluded.payment_mode,
          category = excluded.category, narration = excluded.narration,
          qty_milli = excluded.qty_milli, rate_paise = excluded.rate_paise, unit = excluded.unit;
        ''',
        [
          tid,
          name.trim(),
          voucherType.value,
          amount.paise,
          paymentMode.value,
          category.trim().isEmpty ? 'General' : category.trim(),
          narration.trim(),
          quantity?.milli,
          unitRate?.paise,
          unit.trim().isEmpty ? 'PCS' : unit.trim(),
          DateTime.now().toIso8601String(),
        ],
      );
      recordAuditEvent(
        eventType: 'TEMPLATE_SAVED',
        summary: 'Template "${name.trim()}": ${voucherType.label} ${amount.format()}',
        entityType: 'template',
        entityId: tid,
      );
      return tid;
    });
  }

  void deleteEntryTemplate(String id) {
    final template = getEntryTemplates().where((t) => t.id == id).firstOrNull;
    if (template == null) return;
    runInTransaction(() {
      db.execute('DELETE FROM entry_templates WHERE id = ?;', [id]);
      recordAuditEvent(
        eventType: 'TEMPLATE_DELETED',
        summary: 'Template "${template.name}"',
        entityType: 'template',
        entityId: id,
      );
    });
  }

  List<RecurringKhataRule> getRecurringKhataRules({bool activeOnly = false}) {
    final where = activeOnly ? 'WHERE r.is_active = 1' : '';
    final rows = db.select('''
      SELECT r.*, p.name AS party_name
      FROM recurring_khata r
      LEFT JOIN parties p ON p.id = r.party_id
      $where
      ORDER BY r.next_run_date ASC;
    ''');
    return rows.map(RecurringKhataRule.fromRow).toList();
  }

  String saveRecurringKhataRule({
    String? id,
    required String title,
    String? partyId,
    required VoucherType voucherType,
    required Money amount,
    QtyMilli? quantity,
    Money? unitRate,
    String unit = 'PCS',
    String frequency = 'daily', // 'daily', 'weekly', 'monthly'
    required DateTime nextRunDate,
    DateTime? endDate,
    PaymentMode paymentMode = PaymentMode.credit,
    String? accountId,
    String narration = '',
    bool isActive = true,
  }) {
    if (title.trim().isEmpty) throw ArgumentError('Give the recurring entry a name.');
    if (!amount.isPositive) throw ArgumentError('Enter an amount greater than zero.');
    final next = _dateOnly(nextRunDate);
    if (endDate != null && endDate.isBefore(next)) {
      throw ArgumentError('The end date is before the next entry.');
    }
    return runInTransaction(() {
      final old = id == null
          ? null
          : db.select('SELECT * FROM recurring_khata WHERE id = ?;', [id]).firstOrNull;
      // A monthly rule for the 31st posts on Feb 28 but must go back to the 31st in March, so the
      // intended day is remembered. It only changes when the user picks another date.
      final sameDate = old != null && _dateOnly(DateTime.parse(old['next_run_date'] as String)) == next;
      final anchor = sameDate ? (old['anchor_day'] as int? ?? next.day) : next.day;
      final rid = (old?['id'] as String?) ?? id ?? newUuid();
      final values = {
        'title': title.trim(),
        'party_id': partyId,
        'voucher_type': voucherType.value,
        'amount_paise': amount.paise,
        'qty_milli': quantity?.milli,
        'rate_paise': unitRate?.paise,
        'unit': unit.trim().isEmpty ? 'PCS' : unit.trim(),
        'frequency': frequency,
        'next_run_date': next.toIso8601String(),
        'anchor_day': anchor,
        'end_date': endDate == null ? null : _dateOnly(endDate).toIso8601String(),
        'payment_mode': paymentMode.value,
        'account_id': accountId,
        'narration': narration.trim(),
        'is_active': isActive ? 1 : 0,
      };
      if (old == null) {
        final row = {'id': rid, ...values, 'created_at': DateTime.now().toIso8601String()};
        db.execute(
          'INSERT INTO recurring_khata (${row.keys.join(', ')}) VALUES (${List.filled(row.length, '?').join(', ')});',
          [...row.values],
        );
      } else {
        db.execute(
          'UPDATE recurring_khata SET ${values.keys.map((k) => '$k = ?').join(', ')} WHERE id = ?;',
          [...values.values, rid],
        );
      }
      recordAuditEvent(
        eventType: old == null ? 'RECURRING_CREATED' : 'RECURRING_EDITED',
        summary: 'Recurring entry "${title.trim()}": ${amount.format()} $frequency',
        entityType: 'recurring',
        entityId: rid,
        oldValues: old == null ? null : {for (final k in values.keys) k: old[k]},
        newValues: values,
      );
      return rid;
    });
  }

  void toggleRecurringKhataRule(String id, bool isActive) =>
      _changeRule(id, isActive ? 'RECURRING_RESUMED' : 'RECURRING_PAUSED', () {
        db.execute(
          'UPDATE recurring_khata SET is_active = ? WHERE id = ?;',
          [isActive ? 1 : 0, id],
        );
      });

  /// Removes the schedule only. Entries it has posted stay.
  void deleteRecurringKhataRule(String id) => _changeRule(id, 'RECURRING_DELETED', () {
        db.execute('DELETE FROM recurring_khata WHERE id = ?;', [id]);
      });

  void _changeRule(String id, String eventType, void Function() change) {
    final rule = getRecurringKhataRules().where((r) => r.id == id).firstOrNull;
    if (rule == null) return;
    runInTransaction(() {
      change();
      recordAuditEvent(
        eventType: eventType,
        summary: 'Recurring entry "${rule.title}"',
        entityType: 'recurring',
        entityId: id,
      );
    });
  }

  static DateTime _dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

  static DateTime _nextOccurrence(RecurringKhataRule r, DateTime date) {
    switch (r.frequency) {
      case 'daily':
        return DateTime(date.year, date.month, date.day + 1);
      case 'weekly':
        return DateTime(date.year, date.month, date.day + 7);
      default:
        final lastDay = DateTime(date.year, date.month + 2, 0).day;
        return DateTime(date.year, date.month + 1, min(r.anchorDay, lastDay));
    }
  }

  /// Posts every occurrence that is due by [asOfDate], including ones missed while the app was not
  /// opened. Each rule is posted completely or not at all, and each occurrence only once, however
  /// often this is called. Only rules that pass [where] are looked at.
  RecurringPostResult postDueRecurringKhataRules({
    DateTime? asOfDate,
    bool Function(RecurringKhataRule rule)? where,
  }) {
    final cutoff = _dateOnly(asOfDate ?? DateTime.now());
    final posted = <String>[];
    final failed = <({RecurringKhataRule rule, String reason})>[];

    for (final r in getRecurringKhataRules(activeOnly: true)) {
      if (where != null && !where(r)) continue;
      var next = _dateOnly(r.nextRunDate);
      if (next.isAfter(cutoff)) continue;
      final ids = <String>[];
      try {
        runInTransaction(() {
          bool ended() => r.endDate != null && next.isAfter(_dateOnly(r.endDate!));
          while (!next.isAfter(cutoff) && !ended()) {
            final key = 'recurring:${r.id}:${next.toIso8601String().substring(0, 10)}';
            final already = db.select('SELECT 1 FROM vouchers WHERE idempotency_key = ?;', [key]);
            if (already.isEmpty) {
              ids.add(addLedgerEntry(
                voucherType: r.voucherType,
                partyId: r.partyId,
                accountId: r.accountId,
                amount: r.amount,
                entryDate: next,
                quantity: r.quantity,
                unit: r.unit,
                unitRate: r.unitRate,
                paymentMode: r.paymentMode,
                category: 'Recurring Khata',
                narration: r.narration.isEmpty ? r.title : '${r.title} · ${r.narration}',
                idempotencyKey: key,
              ));
            }
            next = _nextOccurrence(r, next);
          }
          db.execute(
            'UPDATE recurring_khata SET next_run_date = ?, is_active = ? WHERE id = ?;',
            [next.toIso8601String(), ended() ? 0 : 1, r.id],
          );
        });
        posted.addAll(ids);
      } catch (e) {
        failed.add((rule: r, reason: '$e'));
      }
    }
    return RecurringPostResult(posted: posted, failed: failed);
  }

  // ---------------------------------------------------------------------------
  // 5. Split Payment Mode Entry (e.g. Part Cash + Part UPI) (§4 Phase 2)
  // ---------------------------------------------------------------------------

  /// Posts a single balanced voucher splitting payment across 2+ accounts/modes
  /// (e.g. Dr Cash ₹400 + Dr Bank/UPI ₹600 = Cr Sundry Debtors ₹1,000).
  String addSplitPaymentEntry({
    required VoucherType voucherType, // youGot or youGave
    required String partyId,
    required List<SplitPaymentPart> parts,
    DateTime? entryDate,
    DateTime? dueDate,
    String? branchId,
    String category = 'Split Settlement',
    String narration = '',
    String? idempotencyKey,
  }) {
    final validParts = parts.where((p) => p.amount.isPositive).toList();
    if (validParts.isEmpty) {
      throw ArgumentError('At least one positive split payment part is required.');
    }

    final total = validParts.fold(Money.zero, (s, p) => s + p.amount);
    final summaryNote = validParts
        .map((p) => '${p.mode.label} ${p.amount.format()}')
        .join(' + ');

    return addLedgerEntry(
      voucherType: voucherType,
      partyId: partyId,
      accountId: validParts.first.accountId,
      amount: total,
      entryDate: entryDate,
      dueDate: dueDate,
      branchId: branchId,
      paymentMode: validParts.first.mode,
      referenceNo: validParts.map((p) => p.referenceNo).where((r) => r.isNotEmpty).join(', '),
      category: category,
      narration: narration.trim().isNotEmpty ? narration.trim() : 'Split payment: $summaryNote',
      idempotencyKey: idempotencyKey,
      splitParts: validParts,
    );
  }

  // ---------------------------------------------------------------------------
  // 6. Explicit Overdue Interest Calculation & Posting + Bad-Debt Write-Off
  // ---------------------------------------------------------------------------

  /// Interest on [principal] for [days] days, in whole paise. Compounding adds the interest to the
  /// principal after every full 30 days; the days left over are charged as simple interest.
  static Money interestOn(
    Money principal, {
    required int days,
    required RateBps annualRate,
    bool compoundMonthly = false,
  }) {
    if (!principal.isPositive || days <= 0 || annualRate.bps <= 0) return Money.zero;
    final rate = BigInt.from(annualRate.bps);
    int simple(int paise, int days) => Money.roundHalfUpBigInt(
          BigInt.from(paise) * rate * BigInt.from(days),
          BigInt.from(10000 * 365),
        );
    if (!compoundMonthly) return Money.paise(simple(principal.paise, days));
    var owed = principal.paise;
    for (var month = 0; month < days ~/ 30; month++) {
      owed += Money.roundHalfUpBigInt(BigInt.from(owed) * rate, BigInt.from(10000 * 12));
    }
    owed += simple(owed, days % 30);
    return Money.paise(owed) - principal;
  }

  /// The interest [partyId] owes on each bill that is past its due date and [graceDays], up to
  /// [asOf]. Days for which interest was charged before are left out, and interest is never charged
  /// on an earlier interest entry. Nothing is posted: see [postPartyInterest].
  PartyInterest calculatePartyInterest(
    String partyId, {
    required RateBps annualRate,
    int graceDays = 0,
    bool compoundMonthly = false,
    DateTime? asOf,
  }) {
    final until = _dateOnly(asOf ?? DateTime.now());
    final last = db.select(
      '''
      SELECT MAX(entry_date) AS d FROM vouchers
      WHERE party_id = ? AND voucher_type = ? AND deleted_at IS NULL AND status != 'cancelled';
      ''',
      [partyId, VoucherType.interest.value],
    ).first['d'] as String?;
    final chargedUntil = last == null ? null : _dateOnly(DateTime.parse(last));

    final lines = <InterestLine>[];
    final owesUs = getPartySummary(partyId)?.isReceivable ?? false;
    for (final item in owesUs ? getOpenItems(partyId) : const <OpenItem>[]) {
      if (item.voucherType == VoucherType.interest) continue;
      final due = item.dueDate;
      var from = DateTime(due.year, due.month, due.day + graceDays);
      if (chargedUntil != null && chargedUntil.isAfter(from)) from = chargedUntil;
      final days = DateHelpers.daysBetween(from, until);
      final interest = interestOn(
        item.unpaid,
        days: days,
        annualRate: annualRate,
        compoundMonthly: compoundMonthly,
      );
      if (interest.isPositive) lines.add(InterestLine(item: item, days: days, interest: interest));
    }
    return PartyInterest(
      partyId: partyId,
      annualRate: annualRate,
      graceDays: graceDays,
      compoundMonthly: compoundMonthly,
      asOf: until,
      lines: lines,
    );
  }

  /// Adds the calculated interest to what the party owes. Refused when the account has changed since
  /// it was calculated, which also makes a second tap harmless.
  String postPartyInterest(PartyInterest interest) {
    final now = calculatePartyInterest(
      interest.partyId,
      annualRate: interest.annualRate,
      graceDays: interest.graceDays,
      compoundMonthly: interest.compoundMonthly,
      asOf: interest.asOf,
    );
    if (!interest.total.isPositive) {
      throw const FinancialIntegrityException('There is no interest to charge.');
    }
    if (now.total != interest.total) {
      throw const FinancialIntegrityException(
        'This account has changed since the interest was worked out. Check the new amount first.',
      );
    }
    final bills = interest.lines.length == 1 ? '1 unpaid entry' : '${interest.lines.length} unpaid entries';
    return addLedgerEntry(
      voucherType: VoucherType.interest,
      partyId: interest.partyId,
      amount: interest.total,
      entryDate: interest.asOf,
      paymentMode: PaymentMode.credit,
      category: 'Overdue Interest',
      narration: '${interest.compoundMonthly ? 'Compound' : 'Simple'} interest at '
          '${interest.annualRate.format()} a year on $bills up to '
          '${DateHelpers.shortDate.format(interest.asOf)}',
    );
  }

  /// Writes off uncollectible party balance: Dr Bad Debts Expense (5106), Cr Party Control.
  String postBadDebtWriteOff({
    required String partyId,
    required Money amount,
    DateTime? entryDate,
    String reason = 'Bad debt written off',
  }) {
    final owed = getPartySummary(partyId)?.netBalance ?? Money.zero;
    if (amount > owed) {
      throw FinancialIntegrityException(
        owed.isPositive
            ? 'They owe ${owed.format()}, so no more than that can be written off.'
            : 'They do not owe anything, so there is nothing to write off.',
      );
    }
    return addLedgerEntry(
      voucherType: VoucherType.badDebt,
      partyId: partyId,
      amount: amount,
      entryDate: entryDate,
      paymentMode: PaymentMode.credit,
      category: 'Bad Debt Write-Off',
      narration: reason.trim().isEmpty ? 'Bad debt written off' : reason.trim(),
    );
  }

  // ---------------------------------------------------------------------------
  // 7. Party Follow-ups, Promise-to-Pay, Collect Today & Payment Score (§4 Phase 2)
  // ---------------------------------------------------------------------------

  String addPartyFollowup({
    required String partyId,
    required String logType, // 'call', 'visit', 'whatsapp', 'promise'
    required String note,
    Money promiseAmount = Money.zero,
    DateTime? followUpDate,
  }) {
    final id = newUuid();
    final nowIso = DateTime.now().toIso8601String();
    db.execute(
      '''
      INSERT INTO party_followups (
        id, party_id, log_type, note, promise_amount_paise,
        follow_up_date, created_by_profile, created_at
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?);
      ''',
      [
        id,
        partyId,
        logType,
        note.trim(),
        promiseAmount.paise,
        followUpDate?.toIso8601String(),
        activeProfileName,
        nowIso,
      ],
    );
    recordAuditEvent(
      eventType: 'PARTY_FOLLOWUP',
      summary: 'Logged $logType follow-up: ${note.trim()}',
      entityType: 'party',
      entityId: partyId,
    );
    return id;
  }

  List<PartyFollowup> getPartyFollowups(String partyId) {
    final rows = db.select(
      'SELECT * FROM party_followups WHERE party_id = ? ORDER BY created_at DESC;',
      [partyId],
    );
    return rows.map(PartyFollowup.fromRow).toList();
  }

  /// Everyone who owes us and may be reminded: first those who promised to pay (or were to be
  /// contacted) by today, then the longest overdue, then the largest balance.
  List<CollectTodayItem> getCollectTodayList({String? routeFilter}) {
    final latest = <String, PartyFollowup>{};
    final scheduled = <String, PartyFollowup>{};
    for (final r in db.select('SELECT * FROM party_followups ORDER BY created_at DESC;')) {
      final f = PartyFollowup.fromRow(r);
      latest.putIfAbsent(f.partyId, () => f);
      if (f.followUpDate != null) scheduled.putIfAbsent(f.partyId, () => f);
    }
    // Money that came in after a promise was noted settles the promise.
    final lastPayment = {
      for (final r in db.select('''
        SELECT j.party_id, MAX(v.created_at) AS at
        FROM journal_lines j INNER JOIN vouchers v ON v.id = j.voucher_id
        WHERE j.party_id IS NOT NULL AND j.credit_paise > 0
          AND v.deleted_at IS NULL AND v.status != 'cancelled'
        GROUP BY j.party_id;
      '''))
        r['party_id'] as String: DateTime.parse(r['at'] as String),
    };

    final route = routeFilter?.trim().toLowerCase() ?? '';
    final items = [
      for (final s in getPartySummaries())
        if (s.isReceivable &&
            !s.party.doNotRemind &&
            (route.isEmpty || s.party.areaRoute.trim().toLowerCase() == route))
          CollectTodayItem(
            summary: s,
            overdueDays: DateHelpers.daysOverdue(s.oldestUnpaidDueDate),
            latestFollowup: latest[s.party.id],
            scheduled: switch (scheduled[s.party.id]) {
              final f? when !(lastPayment[s.party.id]?.isAfter(f.createdAt) ?? false) => f,
              _ => null,
            },
          ),
    ];
    items.sort((a, b) {
      if (a.isScheduledNow != b.isScheduledNow) return a.isScheduledNow ? -1 : 1;
      final byDays = b.overdueDays.compareTo(a.overdueDays);
      return byDays != 0 ? byDays : b.summary.netBalance.compareTo(a.summary.netBalance);
    });
    return items;
  }

  /// How reliably a party pays: which share of its bills was paid by the due date, and how many
  /// days late they were on average. Payments are matched to bills as in `open_items.dart`. A bill
  /// that is unpaid but not due yet says nothing either way and is left out.
  PartyPaymentScore getPartyPaymentScore(String partyId) {
    final creditDays = getPartySummary(partyId)?.party.creditDays ?? 0;
    final bills = <_ScoredBill>[];
    final payments = <_Payment>[];
    for (final r in db.select(
      '''
      SELECT v.entry_date, v.due_date, v.invoice_id, v.voucher_type,
        SUM(j.debit_paise - j.credit_paise) AS net
      FROM journal_lines j INNER JOIN vouchers v ON v.id = j.voucher_id
      WHERE j.party_id = ? AND v.deleted_at IS NULL AND v.status != 'cancelled'
      GROUP BY v.id ORDER BY v.entry_date, v.entry_seq;
      ''',
      [partyId],
    )) {
      final date = DateTime.parse(r['entry_date'] as String);
      final due = DateTime.tryParse((r['due_date'] as String?) ?? '') ??
          DateTime(date.year, date.month, date.day + creditDays);
      final net = r['net'] as int;
      final invoiceId = r['invoice_id'] as String?;
      if (net > 0) bills.add(_ScoredBill(due, net, invoiceId));
      if (net < 0) payments.add(_Payment(date, -net, invoiceId));
    }

    void settle(_ScoredBill bill, _Payment payment) {
      final paid = min(bill.unpaid, payment.left);
      if (paid == 0) return;
      bill.unpaid -= paid;
      payment.left -= paid;
      if (bill.lastPaid == null || payment.date.isAfter(bill.lastPaid!)) {
        bill.lastPaid = payment.date;
      }
    }

    for (final p in payments.where((p) => p.invoiceId != null)) {
      bills.where((b) => b.invoiceId == p.invoiceId).forEach((b) => settle(b, p));
    }
    for (final b in bills) {
      payments.forEach((p) => settle(b, p));
    }

    final today = DateTime.now();
    final delays = [
      for (final b in bills)
        if (b.unpaid == 0 || DateHelpers.daysOverdue(b.due) > 0)
          DateHelpers.daysBetween(b.due, b.unpaid == 0 ? b.lastPaid! : today),
    ];
    if (delays.isEmpty) {
      return const PartyPaymentScore(onTimePercent: 100, avgDelayDays: 0, evaluatedBills: 0);
    }
    return PartyPaymentScore(
      onTimePercent: (delays.where((d) => d <= 0).length * 100 / delays.length).round(),
      avgDelayDays: (delays.fold(0, (t, d) => t + max(0, d)) / delays.length).round(),
      evaluatedBills: delays.length,
    );
  }

  // ---------------------------------------------------------------------------
  // 8. Offline Contact Import (vCard `.vcf`) (§4 Phase 2)
  // ---------------------------------------------------------------------------

  /// Parties that have [phone] as any of their numbers, however either was typed.
  List<Party> findPartiesByPhone(String phone, {String? exceptPartyId}) {
    final wanted = phoneKeys(phone);
    if (wanted.isEmpty) return const [];
    return [
      for (final r in db.select('SELECT * FROM parties WHERE merged_into_id IS NULL ORDER BY name;'))
        if (r['id'] != exceptPartyId &&
            phoneKeys('${r['phone']},${r['secondary_phones']}').any(wanted.contains))
          Party.fromRow(r),
    ];
  }

  /// Adds [contacts] as parties. One whose number (or, without a number, whose name) is already here
  /// is skipped, so importing the same contacts again adds nothing.
  ({int imported, int skipped}) importPartiesFromContacts(
    List<ParsedContact> contacts, {
    PartyType defaultType = PartyType.customer,
  }) {
    final phones = <String>{};
    final names = <String>{};
    for (final r in db.select('SELECT name, phone, secondary_phones FROM parties;')) {
      phones.addAll(phoneKeys('${r['phone']},${r['secondary_phones']}'));
      names.add((r['name'] as String).trim().toLowerCase());
    }
    return runInTransaction(() {
      var imported = 0;
      for (final c in contacts) {
        final name = c.name.trim();
        final keys = phoneKeys('${c.primaryPhone},${c.secondaryPhones}');
        if (name.isEmpty ||
            (keys.isEmpty ? names.contains(name.toLowerCase()) : keys.any(phones.contains))) {
          continue;
        }
        saveParty(
          name: name,
          partyType: defaultType,
          phone: c.primaryPhone,
          secondaryPhones: c.secondaryPhones,
          email: c.email,
          address: c.address,
          city: c.city,
          notes: c.notes,
        );
        phones.addAll(keys);
        names.add(name.toLowerCase());
        imported++;
      }
      if (imported > 0) {
        recordAuditEvent(
          eventType: 'CONTACTS_IMPORTED',
          summary: 'Imported $imported ${imported == 1 ? 'party' : 'parties'} from contacts',
        );
      }
      return (imported: imported, skipped: contacts.length - imported);
    });
  }
}

class _ScoredBill {
  final DateTime due;
  int unpaid;
  final String? invoiceId;
  DateTime? lastPaid;
  _ScoredBill(this.due, this.unpaid, this.invoiceId);
}

class _Payment {
  final DateTime date;
  int left;
  final String? invoiceId;
  _Payment(this.date, this.left, this.invoiceId);
}
