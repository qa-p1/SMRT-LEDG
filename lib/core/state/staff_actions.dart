part of 'ledger_controller.dart';

/// Staff and their pay. It shows what the business pays people, so it needs the right to see profit.
extension StaffActions on LedgerController {
  List<Staff> get staff => _books?.getStaff() ?? const [];
  List<Staff> get archivedStaff => [for (final s in _books?.getStaff(includeArchived: true) ?? const <Staff>[]) if (s.isArchived) s];
  Money get staffDues => _books?.staffDues ?? Money.zero;

  Map<String, Map<int, ({AttendanceMark mark, int extraMinutes})>> attendance(DateTime month) => _books?.getAttendance(month) ?? const {};
  List<Payslip> payslips({DateTime? month, String? staffId}) => _books?.getPayslips(month: month, staffId: staffId) ?? const [];
  Payslip? draftPayslip(String staffId, DateTime month, {SlipExtras extras = const SlipExtras()}) =>
      _books?.draftPayslip(staffId, month, extras: extras);
  List<StaffRow> staffRows(String staffId) => _books?.getStaffRows(staffId) ?? const [];
  List<PayRates> get payRates => _books?.getPayRates() ?? PayRates.law;

  Future<void> savePayRates(PayRates r) => _commitMutation(LedgerController._settings, (db) => db.savePayRates(r));

  Future<String> saveStaff(Staff s, {DateTime? payFrom}) =>
      _commitMutation((_) => s.id.isEmpty ? BooksActions._add : BooksActions._change, (db) => db.saveStaff(s, payFrom: payFrom));

  Future<void> archiveStaff(String id, {bool archived = true}) =>
      _commitMutation((_) => BooksActions._change, (db) => db.archiveStaff(id, archived: archived));

  Future<void> markAttendance(Map<String, AttendanceMark?> marks, DateTime day, {int? extraMinutes}) =>
      _commitMutation((_) => BooksActions._add, (db) => db.markAttendance(marks, day, extraMinutes: extraMinutes));

  Future<void> makePayslips(Map<String, SlipExtras> people, DateTime month) => _commitMutation(
        (_) => BooksActions._add,
        (db) => db.runInTransaction(() {
          for (final MapEntry(key: id, value: extras) in people.entries) {
            db.makePayslip(id, month, extras: extras);
          }
        }),
      );

  Future<void> takeBackPayslip(String id) => _commitMutation((_) => BooksActions._remove, (db) => db.takeBackPayslip(id));

  Future<String> payStaff(String staffId, {required DateTime date, required Money amount, required String moneyAccountId, PaymentMode mode = PaymentMode.cash, String note = '', String? idempotencyKey}) =>
      _commitMutation(
        (_) => BooksActions._add,
        (db) => db.payStaff(staffId, date: date, amount: amount, moneyAccountId: moneyAccountId, mode: mode, note: note, idempotencyKey: idempotencyKey),
      );

  Future<String> payStaffDues({required DateTime date, required Money amount, required String moneyAccountId, String referenceNo = '', String? idempotencyKey}) =>
      _commitMutation(
        (_) => BooksActions._add,
        (db) => db.payStaffDues(date: date, amount: amount, moneyAccountId: moneyAccountId, referenceNo: referenceNo, idempotencyKey: idempotencyKey),
      );
}
