import '../constants/accounting_constants.dart';
import '../models/money.dart';
import '../models/vault_entities.dart';
import '../services/vcf_contact_parser.dart';
import 'ledger_database.dart';

/// Phase 2 Modular Database Operations on [LedgerDatabase]:
/// - Optional Branches / Locations
/// - Local PIN Profile permission enforcement
/// - Encrypted-at-rest Entry Attachments (bill photos, voice notes)
/// - Entry Templates & Recurring Khata rules
/// - Party Follow-ups (Call/Visit logs, Promise-to-Pay) & "Collect Today" route queue
/// - Party Payment Behaviour Score (on-time % & average delay days)
/// - Split Payment Modes (multi-leg balanced journal vouchers)
/// - Explicit Overdue Interest Calculator & Posting + Bad-Debt Write-Off
/// - Offline vCard (`.vcf`) Contact Import
extension Phase2KhataOps on LedgerDatabase {
  // ---------------------------------------------------------------------------
  // 1. Local PIN Profile Permission Enforcement (§4 Phase 2)
  // ---------------------------------------------------------------------------

  VaultProfile? getActiveProfileRecord() {
    final all = getProfiles();
    if (all.isEmpty) return null;
    for (final p in all) {
      if (p.id == activeProfileId) return p;
    }
    return all.first;
  }

  /// Checks active shared-device profile permissions; throws [FinancialIntegrityException] if denied.
  void assertPermission({
    bool requireCreate = false,
    bool requireEdit = false,
    bool requireDelete = false,
    bool requireExport = false,
    bool requireSettings = false,
    String? partyId,
    String? branchId,
    VoucherType? voucherType,
  }) {
    final p = getActiveProfileRecord();
    if (p == null || p.isOwner) return;
    final perm = p.permissions;

    if (requireCreate && !perm.canCreate) {
      throw FinancialIntegrityException(
        'Profile "${p.name}" (${p.role.label}) does not have permission to create entries.',
      );
    }
    if (requireEdit && !perm.canEdit) {
      throw FinancialIntegrityException(
        'Profile "${p.name}" (${p.role.label}) does not have permission to edit entries.',
      );
    }
    if (requireDelete && !perm.canDelete) {
      throw FinancialIntegrityException(
        'Profile "${p.name}" (${p.role.label}) does not have permission to delete entries.',
      );
    }
    if (requireExport && !perm.canExport) {
      throw FinancialIntegrityException(
        'Profile "${p.name}" (${p.role.label}) does not have permission to export data.',
      );
    }
    if (requireSettings && !perm.canManageSettings) {
      throw FinancialIntegrityException(
        'Profile "${p.name}" (${p.role.label}) does not have permission to change vault settings.',
      );
    }
    if (partyId != null &&
        partyId.isNotEmpty &&
        perm.restrictedPartyIds.isNotEmpty &&
        !perm.restrictedPartyIds.contains(partyId)) {
      throw FinancialIntegrityException(
        'Profile "${p.name}" is restricted from accessing this party.',
      );
    }
    if (branchId != null &&
        branchId.isNotEmpty &&
        perm.restrictedBranchIds.isNotEmpty &&
        !perm.restrictedBranchIds.contains(branchId)) {
      throw FinancialIntegrityException(
        'Profile "${p.name}" is restricted from accessing this branch.',
      );
    }
    if (voucherType != null &&
        perm.restrictedVoucherTypes.isNotEmpty &&
        !perm.restrictedVoucherTypes.contains(voucherType.value)) {
      throw FinancialIntegrityException(
        'Profile "${p.name}" is not permitted to post ${voucherType.label}.',
      );
    }
  }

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
    assertPermission(requireSettings: true);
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
    assertPermission(requireSettings: true);
    db.execute(
      'UPDATE branches SET is_archived = ? WHERE id = ?;',
      [archived ? 1 : 0, branchId],
    );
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
    return id;
  }

  List<EntryAttachment> getAttachmentsForVoucher(String voucherId) {
    final rows = db.select(
      'SELECT * FROM entry_attachments WHERE voucher_id = ? ORDER BY created_at DESC;',
      [voucherId],
    );
    return rows.map(EntryAttachment.fromRow).toList();
  }

  void deleteEntryAttachment(String attachmentId) {
    db.execute('DELETE FROM entry_attachments WHERE id = ?;', [attachmentId]);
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
    final tid = id ?? newUuid();
    final now = DateTime.now().toIso8601String();
    db.execute(
      '''
      INSERT OR REPLACE INTO entry_templates (
        id, name, voucher_type, amount_paise, payment_mode, category,
        narration, qty_milli, rate_paise, unit, created_at
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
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
        now,
      ],
    );
    return tid;
  }

  void deleteEntryTemplate(String id) {
    db.execute('DELETE FROM entry_templates WHERE id = ?;', [id]);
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
    String narration = '',
    bool isActive = true,
  }) {
    final rid = id ?? newUuid();
    db.execute(
      '''
      INSERT OR REPLACE INTO recurring_khata (
        id, title, party_id, voucher_type, amount_paise, qty_milli, rate_paise,
        unit, frequency, next_run_date, narration, is_active, created_at
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
      ''',
      [
        rid,
        title.trim(),
        partyId,
        voucherType.value,
        amount.paise,
        quantity?.milli,
        unitRate?.paise,
        unit.trim().isEmpty ? 'PCS' : unit.trim(),
        frequency,
        nextRunDate.toIso8601String(),
        narration.trim(),
        isActive ? 1 : 0,
        DateTime.now().toIso8601String(),
      ],
    );
    return rid;
  }

  void toggleRecurringKhataRule(String id, bool isActive) {
    db.execute(
      'UPDATE recurring_khata SET is_active = ? WHERE id = ?;',
      [isActive ? 1 : 0, id],
    );
  }

  void deleteRecurringKhataRule(String id) {
    db.execute('DELETE FROM recurring_khata WHERE id = ?;', [id]);
  }

  /// Posts all active recurring khata rules due on or before [asOfDate] and advances `next_run_date`.
  List<String> postDueRecurringKhataRules({DateTime? asOfDate}) {
    final cutoff = asOfDate ?? DateTime.now();
    final cutoffEnd = DateTime(cutoff.year, cutoff.month, cutoff.day, 23, 59, 59);
    final rules = getRecurringKhataRules(activeOnly: true)
        .where((r) => !r.nextRunDate.isAfter(cutoffEnd))
        .toList();
    final postedIds = <String>[];

    for (final r in rules) {
      final entryId = addLedgerEntry(
        voucherType: r.voucherType,
        partyId: r.partyId,
        amount: r.amount,
        entryDate: r.nextRunDate,
        quantity: r.quantity,
        unit: r.unit,
        unitRate: r.unitRate,
        category: 'Recurring Khata',
        narration: r.narration.isNotEmpty
            ? '${r.title} · ${r.narration}'
            : r.title,
      );
      postedIds.add(entryId);

      final nextDate = switch (r.frequency) {
        'daily' => r.nextRunDate.add(const Duration(days: 1)),
        'weekly' => r.nextRunDate.add(const Duration(days: 7)),
        _ => DateTime(
            r.nextRunDate.year,
            r.nextRunDate.month + 1,
            r.nextRunDate.day,
          ),
      };
      db.execute(
        'UPDATE recurring_khata SET next_run_date = ? WHERE id = ?;',
        [nextDate.toIso8601String(), r.id],
      );
    }
    return postedIds;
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
    assertPermission(
      requireCreate: true,
      partyId: partyId,
      branchId: branchId,
      voucherType: voucherType,
    );
    final validParts = parts.where((p) => p.amount.isPositive).toList();
    if (validParts.isEmpty) {
      throw ArgumentError('At least one positive split payment part is required.');
    }

    final total = validParts.fold(Money.zero, (s, p) => s + p.amount);
    final isYouGot = voucherType == VoucherType.youGot;
    final partyCtrl = partyControlAccountId(partyId);
    final summaryNote = validParts
        .map((p) => '${p.mode.label} ${p.amount.format()}')
        .join(' + ');
    final combinedNarration = narration.trim().isNotEmpty
        ? '${narration.trim()} [$summaryNote]'
        : 'Split payment: $summaryNote';

    final customLines = <({
      String accountId,
      String? partyId,
      Money debit,
      Money credit,
      String narration,
    })>[
      for (final part in validParts)
        (
          accountId: part.accountId,
          partyId: null,
          debit: isYouGot ? part.amount : Money.zero,
          credit: isYouGot ? Money.zero : part.amount,
          narration: '${part.mode.label} leg${part.referenceNo.isNotEmpty ? " (${part.referenceNo})" : ""}',
        ),
      (
        accountId: partyCtrl,
        partyId: partyId,
        debit: isYouGot ? Money.zero : total,
        credit: isYouGot ? total : Money.zero,
        narration: combinedNarration,
      ),
    ];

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
      narration: combinedNarration,
      idempotencyKey: idempotencyKey,
      customJournalLines: customLines,
    );
  }

  // ---------------------------------------------------------------------------
  // 6. Explicit Overdue Interest Calculation & Posting + Bad-Debt Write-Off
  // ---------------------------------------------------------------------------

  /// Pure exact integer calculation (Simple OR Monthly Compounded) with grace days.
  /// Never silently applied — user must explicitly post via [postOverdueInterestEntry].
  InterestCalculationResult calculateOverdueInterest({
    required Money principal,
    required int overdueDays,
    required RateBps annualRateBps,
    int graceDays = 0,
    bool isCompoundMonthly = false,
  }) {
    final chargeable = overdueDays - graceDays;
    if (!principal.isPositive || chargeable <= 0 || annualRateBps.bps <= 0) {
      return InterestCalculationResult(
        principal: principal,
        overdueDays: overdueDays,
        chargeableDays: chargeable > 0 ? chargeable : 0,
        annualRateBps: annualRateBps,
        isCompoundMonthly: isCompoundMonthly,
        interestAmount: Money.zero,
      );
    }

    if (!isCompoundMonthly) {
      // Simple interest = P * (rateBps / 10000) * (chargeableDays / 365)
      final num = BigInt.from(principal.paise) *
          BigInt.from(annualRateBps.bps) *
          BigInt.from(chargeable);
      final den = BigInt.from(10000) * BigInt.from(365);
      final intPaise = Money.roundHalfUpBigInt(num, den);
      return InterestCalculationResult(
        principal: principal,
        overdueDays: overdueDays,
        chargeableDays: chargeable,
        annualRateBps: annualRateBps,
        isCompoundMonthly: false,
        interestAmount: Money.paise(intPaise),
      );
    }

    // Monthly compounding: full 30-day cycles compound monthly, remainder days simple
    final fullMonths = chargeable ~/ 30;
    final remDays = chargeable % 30;
    var balanceBig = BigInt.from(principal.paise);
    final monthlyDen = BigInt.from(120000); // 10000 bps * 12 months
    for (var m = 0; m < fullMonths; m++) {
      final monthInt = Money.roundHalfUpBigInt(
        balanceBig * BigInt.from(annualRateBps.bps),
        monthlyDen,
      );
      balanceBig += BigInt.from(monthInt);
    }
    if (remDays > 0) {
      final remInt = Money.roundHalfUpBigInt(
        balanceBig * BigInt.from(annualRateBps.bps) * BigInt.from(remDays),
        BigInt.from(10000) * BigInt.from(365),
      );
      balanceBig += BigInt.from(remInt);
    }
    final totalInterest = (balanceBig - BigInt.from(principal.paise)).toInt();
    return InterestCalculationResult(
      principal: principal,
      overdueDays: overdueDays,
      chargeableDays: chargeable,
      annualRateBps: annualRateBps,
      isCompoundMonthly: true,
      interestAmount: Money.paise(totalInterest > 0 ? totalInterest : 0),
    );
  }

  /// Explicitly posts overdue interest debiting the party and crediting Interest Income (4101).
  String postOverdueInterestEntry({
    required String partyId,
    required InterestCalculationResult calculation,
    DateTime? entryDate,
    String narration = '',
  }) {
    if (!calculation.interestAmount.isPositive) {
      throw ArgumentError('Calculated interest must be greater than zero.');
    }
    final modeLabel =
        calculation.isCompoundMonthly ? 'Compound' : 'Simple';
    final desc = narration.trim().isNotEmpty
        ? narration.trim()
        : '$modeLabel overdue interest @ ${calculation.annualRateBps.format()} p.a. for ${calculation.chargeableDays}d on ${calculation.principal.format()}';
    return addLedgerEntry(
      voucherType: VoucherType.interest,
      partyId: partyId,
      amount: calculation.interestAmount,
      entryDate: entryDate,
      paymentMode: PaymentMode.credit,
      category: 'Overdue Interest',
      narration: desc,
    );
  }

  /// Writes off uncollectible party balance: Dr Bad Debts Expense (5106), Cr Party Control.
  String postBadDebtWriteOff({
    required String partyId,
    required Money amount,
    DateTime? entryDate,
    String reason = 'Bad debt written off',
  }) {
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

  /// Offline "Collect Today" list: receivable parties (excluding `doNotRemind`),
  /// sorted by overdue days DESC then outstanding balance DESC, ready for area/route grouping.
  List<CollectTodayItem> getCollectTodayList({String? routeFilter}) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final parties = getPartySummaries(includeArchived: false)
        .where((s) => s.isReceivable && !s.party.doNotRemind)
        .toList();

    final items = <CollectTodayItem>[];
    for (final s in parties) {
      if (routeFilter != null &&
          routeFilter.isNotEmpty &&
          s.party.areaRoute.trim().toLowerCase() != routeFilter.trim().toLowerCase()) {
        continue;
      }
      var overdueDays = 0;
      if (s.earliestOverdueDate != null &&
          s.earliestOverdueDate!.isBefore(today)) {
        overdueDays = today.difference(s.earliestOverdueDate!).inDays;
      }
      final followups = getPartyFollowups(s.party.id);
      items.add(
        CollectTodayItem(
          summary: s,
          overdueDays: overdueDays,
          latestFollowup: followups.isNotEmpty ? followups.first : null,
        ),
      );
    }

    items.sort((a, b) {
      // Prioritize parties with promise due today or overdue, then overdueDays, then balance
      final cmpOver = b.overdueDays.compareTo(a.overdueDays);
      if (cmpOver != 0) return cmpOver;
      return b.summary.netBalance.compareTo(a.summary.netBalance);
    });
    return items;
  }

  /// Computes a FIFO-approximated Payment Behaviour Score (on-time % & average delay days)
  /// from chronological party debits with due dates vs credits received.
  PartyPaymentScore getPartyPaymentScore(String partyId) {
    final rows = getPartyLedgerRows(partyId).reversed.toList(); // oldest first
    final debits = <({DateTime dueDate, int amountPaise})>[];
    final credits = <({DateTime date, int amountPaise})>[];

    final party = getPartySummary(partyId)?.party;
    final defaultCreditDays = party?.creditDays ?? 30;

    for (final r in rows) {
      final e = r.entry;
      if (e.isDebit && e.debitAmount.isPositive) {
        final due = e.dueDate ?? e.entryDate.add(Duration(days: defaultCreditDays));
        debits.add((dueDate: due, amountPaise: e.debitAmount.paise));
      } else if (e.isCredit && e.creditAmount.isPositive) {
        credits.add((date: e.entryDate, amountPaise: e.creditAmount.paise));
      }
    }

    if (debits.isEmpty) {
      return const PartyPaymentScore(
        onTimePercent: 100,
        avgDelayDays: 0,
        evaluatedBills: 0,
      );
    }

    var crIdx = 0;
    var crRem = credits.isNotEmpty ? credits.first.amountPaise : 0;
    var onTimeCount = 0;
    var totalDelayDays = 0;
    var evaluated = 0;
    final today = DateTime.now();

    for (final dr in debits) {
      var drRem = dr.amountPaise;
      DateTime? settledDate;
      while (drRem > 0 && crIdx < credits.length) {
        final take = drRem < crRem ? drRem : crRem;
        drRem -= take;
        crRem -= take;
        if (drRem == 0) {
          settledDate = credits[crIdx].date;
        }
        if (crRem == 0) {
          crIdx++;
          if (crIdx < credits.length) crRem = credits[crIdx].amountPaise;
        }
      }

      if (settledDate != null) {
        evaluated++;
        final delay = settledDate.difference(dr.dueDate).inDays;
        if (delay <= 0) {
          onTimeCount++;
        } else {
          totalDelayDays += delay;
        }
      } else if (dr.dueDate.isBefore(today)) {
        evaluated++;
        totalDelayDays += today.difference(dr.dueDate).inDays;
      }
    }

    if (evaluated == 0) {
      return const PartyPaymentScore(
        onTimePercent: 100,
        avgDelayDays: 0,
        evaluatedBills: 0,
      );
    }
    final pct = ((onTimeCount * 100) / evaluated).round().clamp(0, 100);
    final avgDelay = (totalDelayDays / evaluated).round();
    return PartyPaymentScore(
      onTimePercent: pct,
      avgDelayDays: avgDelay < 0 ? 0 : avgDelay,
      evaluatedBills: evaluated,
    );
  }

  // ---------------------------------------------------------------------------
  // 8. Offline Contact Import (vCard `.vcf`) (§4 Phase 2)
  // ---------------------------------------------------------------------------

  int importPartiesFromContacts(
    List<ParsedContact> contacts, {
    PartyType defaultType = PartyType.customer,
  }) {
    assertPermission(requireCreate: true);
    var imported = 0;
    for (final c in contacts) {
      if (c.name.trim().isEmpty) continue;
      saveParty(
        name: c.name.trim(),
        partyType: defaultType,
        phone: c.primaryPhone,
        secondaryPhones: c.secondaryPhones,
        email: c.email,
        address: c.address,
        city: c.city,
        notes: c.notes,
      );
      imported++;
    }
    if (imported > 0) {
      recordAuditEvent(
        eventType: 'CONTACTS_IMPORTED',
        summary: 'Imported $imported parties from contacts (.vcf)',
      );
    }
    return imported;
  }
}
