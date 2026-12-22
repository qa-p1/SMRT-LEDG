part of 'ledger_database.dart';

/// Staff, their attendance and their pay (§4 Phase 7).
///
/// What is owed to each person comes from the entries marked "staff:<id>" on one account, "Salary owed
/// to staff": a payslip adds to it, a payment takes from it, and an advance makes it go below zero.
extension PayrollBooks on LedgerDatabase {
  static String _mark(String staffId) => 'staff:$staffId';

  static const _slipLive = "EXISTS (SELECT 1 FROM vouchers v WHERE v.id = p.voucher_id AND v.deleted_at IS NULL AND v.status != 'cancelled')";

  List<PayRates> getPayRates() {
    final own = getSetting('pay_rates');
    return [
      ...PayRates.law,
      if (own != null)
        for (final j in jsonDecode(own) as List) PayRates.fromJson((j as Map).cast()),
    ]..sort((a, b) => a.from.compareTo(b.from));
  }

  /// Adds rates that hold from [r]'s day on, or replaces the person's own of that day.
  void savePayRates(PayRates r) {
    final own = getSetting('pay_rates');
    final list = [
      if (own != null)
        for (final j in jsonDecode(own) as List)
          if (PayRates.fromJson((j as Map).cast()) case final x when x.from != r.from) x,
      r,
    ];
    setSetting('pay_rates', jsonEncode([for (final x in list) x.toJson()]));
  }

  List<Staff> getStaff({bool includeArchived = false}) => [
        for (final r in db.select(
          '''
          SELECT s.*,
            (SELECT plan_json FROM staff_pay p WHERE p.staff_id = s.id ORDER BY from_day DESC LIMIT 1) AS plan,
            (SELECT COALESCE(SUM(j.credit_paise - j.debit_paise), 0) FROM vouchers v INNER JOIN journal_lines j ON j.voucher_id = v.id
              WHERE v.made_for = 'staff:' || s.id AND j.account_id = ?1 AND v.deleted_at IS NULL AND v.status != 'cancelled') AS owed
          FROM staff s ${includeArchived ? '' : 'WHERE s.is_archived = 0'} ORDER BY s.name COLLATE NOCASE;
          ''',
          [_systemAccountId(SystemAccountCodes.salaryPayable)],
        ))
          Staff(
            id: r['id'] as String,
            name: r['name'] as String,
            phone: r['phone'] as String,
            job: r['job'] as String,
            joinedOn: DateTime.parse(r['joined_on'] as String),
            leftOn: DateTime.tryParse(r['left_on'] as String? ?? ''),
            weeklyOff: r['weekly_off'] as int,
            payTo: r['pay_to'] as String,
            pfNo: r['pf_no'] as String,
            esiNo: r['esi_no'] as String,
            note: r['note'] as String,
            isArchived: r['is_archived'] == 1,
            plan: PayPlan.decode(r['plan'] as String? ?? '{}'),
            owed: Money.paise((r['owed'] as num).toInt()),
          ),
      ];

  Staff _staff(String id) => getStaff(includeArchived: true).firstWhere(
        (s) => s.id == id,
        orElse: () => throw const FinancialIntegrityException('This person is not in the file any more.'),
      );

  /// Saves a person. Their pay in [Staff.plan] holds from [payFrom] on; earlier payslips stay as made.
  String saveStaff(Staff s, {DateTime? payFrom}) => _runInTransaction(() {
        if (s.name.trim().isEmpty) throw const FinancialIntegrityException('Enter the name.');
        if (s.leftOn?.isBefore(s.joinedOn) ?? false) throw const FinancialIntegrityException('The last day is before the first.');
        if (!s.plan.basic.isPositive) throw const FinancialIntegrityException('Enter the basic pay.');
        final now = clock().toIso8601String();
        final fields = <String, Object?>{
          'name': s.name.trim(), 'phone': s.phone.trim(), 'job': s.job.trim(), 'joined_on': _dayText(s.joinedOn),
          'left_on': s.leftOn == null ? null : _dayText(s.leftOn!), 'weekly_off': s.weeklyOff, 'pay_to': s.payTo.trim(),
          'pf_no': s.pfNo.trim(), 'esi_no': s.esiNo.trim(), 'note': s.note.trim(), 'updated_at': now, //
        };
        final id = s.id.isEmpty ? newUuid() : s.id;
        final before = s.id.isEmpty ? null : _staff(id);
        before == null ? _insertRow('staff', {'id': id, ...fields, 'created_at': now}) : _updateRow('staff', id, fields);
        if (before == null || before.plan.encode() != s.plan.encode()) {
          final from = before == null ? s.joinedOn : payFrom ?? DateTime(clock().year, clock().month);
          db.execute(
            'INSERT INTO staff_pay (staff_id, from_day, plan_json) VALUES (?, ?, ?) ON CONFLICT(staff_id, from_day) DO UPDATE SET plan_json = excluded.plan_json;',
            [id, _dayText(from), s.plan.encode()],
          );
          // A change that holds from earlier takes the place of the ones after it.
          db.execute('DELETE FROM staff_pay WHERE staff_id = ? AND from_day > ?;', [id, _dayText(from)]);
        }
        _recordRowVersion('staff', 'staff', id, before == null ? 'Added' : 'Changed');
        recordAuditEvent(
          eventType: before == null ? 'STAFF_ADDED' : 'STAFF_CHANGED',
          summary: '${before == null ? 'Added' : 'Changed'} ${s.name.trim()} in staff, ${s.plan.total.format()} a ${s.plan.isDaily ? 'day' : 'month'}',
          entityType: 'staff',
          entityId: id,
        );
        return id;
      });

  void archiveStaff(String id, {bool archived = true}) => _runInTransaction(() {
        final s = _staff(id);
        if (archived && !s.owed.isZero) {
          throw FinancialIntegrityException(
            s.owed.isPositive ? '${s.name} is still owed ${s.owed.format()}. Pay it first.' : '${s.name} still has ${(-s.owed).format()} of advance to settle.',
          );
        }
        _updateRow('staff', id, {'is_archived': archived ? 1 : 0, 'updated_at': clock().toIso8601String()});
        recordAuditEvent(eventType: 'STAFF_ARCHIVED', summary: '${archived ? 'Archived' : 'Brought back'} ${s.name}', entityType: 'staff', entityId: id);
      });

  /// The pay that held on the last day of [month].
  PayPlan payPlanFor(String staffId, DateTime month) {
    final last = _dayText(DateTime(month.year, month.month + 1, 0));
    final rows = db.select(
      // The pay from before the end of the month, the latest first; if there is none, the first pay there was.
      'SELECT plan_json FROM staff_pay WHERE staff_id = ?1 ORDER BY from_day > ?2, CASE WHEN from_day > ?2 THEN from_day END, from_day DESC LIMIT 1;',
      [staffId, last],
    );
    return PayPlan.decode(rows.firstOrNull?['plan_json'] as String? ?? '{}');
  }

  // Attendance ----------------------------------------------------------------

  /// Marks of [month] by person and day.
  Map<String, Map<int, ({AttendanceMark mark, int extraMinutes})>> getAttendance(DateTime month) {
    final out = <String, Map<int, ({AttendanceMark mark, int extraMinutes})>>{};
    for (final r in db.select("SELECT * FROM attendance WHERE substr(day, 1, 7) = ?;", [monthKey(month)])) {
      (out[r['staff_id'] as String] ??= {})[int.parse((r['day'] as String).substring(8, 10))] =
          (mark: AttendanceMark.fromLetter(r['mark'] as String)!, extraMinutes: r['extra_minutes'] as int);
    }
    return out;
  }

  /// [mark] null takes the mark away.
  void markAttendance(Map<String, AttendanceMark?> marks, DateTime day, {int? extraMinutes}) => _runInTransaction(() {
        for (final MapEntry(key: id, value: mark) in marks.entries) {
          final done = db.select('SELECT 1 FROM payslips p WHERE p.staff_id = ? AND p.month = ? AND $_slipLive;', [id, monthKey(day)]);
          if (done.isNotEmpty) {
            throw FinancialIntegrityException(
              '${_staff(id).name} already has a payslip for this month. Take it back first, then change the attendance.',
            );
          }
          if (mark == null) {
            db.execute('DELETE FROM attendance WHERE staff_id = ? AND day = ?;', [id, _dayText(day)]);
          } else {
            db.execute(
              '''
              INSERT INTO attendance (staff_id, day, mark, extra_minutes) VALUES (?1, ?2, ?3, COALESCE(?4, 0))
              ON CONFLICT(staff_id, day) DO UPDATE SET mark = ?3, extra_minutes = COALESCE(?4, extra_minutes);
              ''',
              [id, _dayText(day), mark.letter, extraMinutes],
            );
          }
        }
      });

  // Payslips ------------------------------------------------------------------

  List<Payslip> getPayslips({DateTime? month, String? staffId}) => [
        for (final r in db.select(
          '''
          SELECT p.*, s.name AS staff_name FROM payslips p INNER JOIN staff s ON s.id = p.staff_id
          WHERE $_slipLive AND (?1 IS NULL OR p.month = ?1) AND (?2 IS NULL OR p.staff_id = ?2)
          ORDER BY p.month DESC, s.name COLLATE NOCASE;
          ''',
          [month == null ? null : monthKey(month), staffId],
        ))
          Payslip.fromRow(r),
      ];

  Payslip draftPayslip(String staffId, DateTime month, {SlipExtras extras = const SlipExtras()}) {
    final marks = getAttendance(month)[staffId] ?? const <int, ({AttendanceMark mark, int extraMinutes})>{};
    return Payroll.workOut(
      _staff(staffId),
      payPlanFor(staffId, month),
      month,
      marks: {for (final MapEntry(:key, :value) in marks.entries) key: value.mark},
      extraMinutes: marks.values.fold(0, (t, m) => t + m.extraMinutes),
      extras: extras,
      rates: getPayRates(),
      today: clock(),
    );
  }

  /// Posts what someone earned in [month] and what is kept back from it.
  String makePayslip(String staffId, DateTime month, {SlipExtras extras = const SlipExtras()}) => _runInTransaction(() {
        final s = _staff(staffId);
        if (getPayslips(month: month, staffId: staffId).isNotEmpty) {
          throw FinancialIntegrityException('${s.name} already has a payslip for this month.');
        }
        final now = clock(), last = DateTime(month.year, month.month + 1, 0);
        if (DateTime(month.year, month.month).isAfter(now)) throw const FinancialIntegrityException('This month has not begun yet.');
        final slip = draftPayslip(staffId, month, extras: extras);
        if (!slip.gross.isPositive) throw FinancialIntegrityException('${s.name} has nothing to be paid for in this month.');
        if (slip.net.isNegative) throw FinancialIntegrityException('More is kept back from ${s.name} than was earned.');
        final tds = slip.of('tds');
        final dues = slip.deductions - tds - _otherKept(slip) + slip.employerShare;
        EntryLine credit(String code, Money m, [String note = '']) => EntryLine(accountId: _systemAccountId(code), credit: m, note: note);
        final id = saveOwnLines(
          type: VoucherType.journal,
          date: last.isAfter(now) ? now : last,
          category: 'Staff Salary & Wages',
          narration: 'Salary of ${s.name} for ${DateHelpers.monthYear.format(month)}',
          madeFor: _mark(staffId),
          lines: [
            EntryLine(accountId: _systemAccountId(SystemAccountCodes.salariesAndWages), debit: slip.gross - _otherKept(slip)),
            EntryLine(accountId: _systemAccountId(SystemAccountCodes.staffSocialSecurity), debit: slip.employerShare),
            credit(SystemAccountCodes.salaryPayable, slip.net),
            credit(SystemAccountCodes.staffDuesPayable, dues),
            credit(SystemAccountCodes.tdsPayable, tds),
          ],
        );
        _insertRow('payslips', {
          'id': newUuid(), 'staff_id': staffId, 'month': monthKey(month), 'voucher_id': id, 'slip_json': slip.encode(), 'created_at': now.toIso8601String(), //
        });
        return id;
      });

  /// Kept back for the business itself, such as for breakage: that much less salary was paid.
  static Money _otherKept(Payslip s) => s.of('');

  /// The entry goes to the Recycle Bin and the month can be made again.
  void takeBackPayslip(String slipId) => _runInTransaction(() {
        final p = getPayslips().where((p) => p.id == slipId).firstOrNull;
        if (p != null) deleteLedgerEntry(p.voucherId, reason: 'Payslip taken back');
      });

  /// Called before an entry comes back from the Recycle Bin.
  void _assertSlipIsFree(String voucherId) {
    final twice = db.select(
      'SELECT s.name FROM payslips old INNER JOIN payslips p ON p.staff_id = old.staff_id AND p.month = old.month AND p.id != old.id '
      'INNER JOIN staff s ON s.id = p.staff_id WHERE old.voucher_id = ? AND $_slipLive;',
      [voucherId],
    );
    if (twice.isNotEmpty) {
      throw FinancialIntegrityException('${twice.first['name']} has another payslip for that month by now. Take that one back first.');
    }
  }

  // Payments ------------------------------------------------------------------

  /// Pays salary, or an advance on it: more than is owed is an advance.
  String payStaff(String staffId, {required DateTime date, required Money amount, required String moneyAccountId, PaymentMode mode = PaymentMode.cash, String note = '', String? idempotencyKey}) {
    if (!amount.isPositive) throw const FinancialIntegrityException('Enter the amount.');
    final s = _staff(staffId);
    return saveOwnLines(
      type: VoucherType.cashOut,
      date: date,
      category: 'Staff Salary & Wages',
      narration: note.trim().isEmpty ? 'Paid to ${s.name}' : '${s.name}: ${note.trim()}',
      mode: mode,
      madeFor: _mark(staffId),
      idempotencyKey: idempotencyKey,
      lines: [
        EntryLine(accountId: _systemAccountId(SystemAccountCodes.salaryPayable), debit: amount),
        EntryLine(accountId: _chosenMoneyAccount(moneyAccountId), credit: amount),
      ],
    );
  }

  /// PF, ESI and professional tax that are kept back and not paid over yet.
  Money get staffDues => -_balanceOf(_systemAccountId(SystemAccountCodes.staffDuesPayable));

  String payStaffDues({required DateTime date, required Money amount, required String moneyAccountId, String referenceNo = '', String? idempotencyKey}) {
    if (!amount.isPositive) throw const FinancialIntegrityException('Enter the amount.');
    if (amount > staffDues) throw FinancialIntegrityException('Only ${staffDues.format()} is due.');
    return saveOwnLines(
      type: VoucherType.cashOut,
      date: date,
      category: 'Taxes & Compliance',
      narration: 'PF, ESI and professional tax',
      referenceNo: referenceNo,
      mode: PaymentMode.bankTransfer,
      madeFor: 'staffdues',
      idempotencyKey: idempotencyKey,
      lines: [
        EntryLine(accountId: _systemAccountId(SystemAccountCodes.staffDuesPayable), debit: amount),
        EntryLine(accountId: _chosenMoneyAccount(moneyAccountId), credit: amount),
      ],
    );
  }

  /// Everything earned by and paid to someone, oldest first.
  List<StaffRow> getStaffRows(String staffId) {
    var owed = 0;
    return [
      for (final r in db.select(
        '''
        SELECT v.id, v.entry_date, v.narration, p.id AS slip, SUM(j.credit_paise) AS cr, SUM(j.debit_paise) AS dr
        FROM vouchers v INNER JOIN journal_lines j ON j.voucher_id = v.id AND j.account_id = ?
        LEFT JOIN payslips p ON p.voucher_id = v.id
        WHERE v.made_for = ? AND v.deleted_at IS NULL AND v.status != 'cancelled'
        GROUP BY v.id ORDER BY v.entry_date, v.entry_seq;
        ''',
        [_systemAccountId(SystemAccountCodes.salaryPayable), _mark(staffId)],
      ))
        StaffRow(
          voucherId: r['id'] as String,
          day: DateTime.parse(r['entry_date'] as String),
          title: r['narration'] as String,
          earned: Money.paise((r['cr'] as num).toInt()),
          paid: Money.paise((r['dr'] as num).toInt()),
          owed: Money.paise(owed += ((r['cr'] as num) - (r['dr'] as num)).toInt()),
          slipId: r['slip'] as String?,
        ),
    ];
  }
}
