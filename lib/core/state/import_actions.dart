part of 'ledger_controller.dart';

/// Bringing books in from another app, and taking them out for other programs (§4 Phase 6).
extension ImportActions on LedgerController {
  static Access _allowed(LedgerDatabase _) =>
      const Access(create: true, edit: true, delete: true, settings: true, balances: true, wholeBusiness: true);

  bool get canImport {
    if (!isUnlocked || _isReadOnlySession || _activeProfile == null) return false;
    try {
      _ledgerDb!.authorize(_allowed(_ledgerDb!));
      return true;
    } on PermissionDeniedException {
      return false;
    }
  }

  List<ImportBatch> get imports => _reader(_allowed(_ledgerDb!))?.getImports() ?? const [];

  DateTime? importedBefore(String fileHash) => _reader(_allowed(_ledgerDb!))?.importedBefore(fileHash);

  /// Ledgers that entries need and that neither the file nor this app has.
  Set<String> missingLedgers(ImportData data) => _reader(_allowed(_ledgerDb!))?.missingLedgers(data) ?? const {};

  /// Puts the file as it is aside, then imports.
  Future<ImportResult> importData(ImportData data, ImportChoices choices, {String fileName = '', String fileHash = ''}) async {
    _ledgerDb!.authorize(_allowed(_ledgerDb!));
    await _backUpFirst('import');
    return _commitMutation(_allowed, (db) => db.importData(data, choices, fileName: fileName, fileHash: fileHash));
  }

  Future<void> undoImport(String id) async {
    _ledgerDb!.authorize(_allowed(_ledgerDb!));
    await _backUpFirst('undo');
    await _commitMutation(_allowed, (db) => db.undoImport(id));
  }

  /// Everything in the file as CSV, JSON and pictures, in a ZIP with a password of its own.
  Future<String?> exportOpenZip(String password) async {
    if (password.length < 8) throw const FinancialIntegrityException('Use at least 8 characters.');
    // The whole file goes out, so it takes the person whose file it is.
    final db = _reader(const Access(owner: true, export: true))!;
    final now = DateTime.now();
    return _takeOut(
      'everything as open tables',
      fileName: '${_exportName}_open_${DateHelpers.isoDate.format(now)}.zip',
      bytes: OpenExport.zip(
        business: profile.businessName,
        at: now,
        tables: db.getAllTables(),
        readable: db.getReadableTables(),
        password: password,
      ),
    );
  }

  /// Masters and vouchers for "Import" in Tally, as two XML files in a ZIP.
  Future<String?> exportTally(DateTime from, DateTime to) async {
    final db = _reader(const Access(export: true, balances: true, profit: true, wholeBusiness: true))!;
    final t = db.getForTally(from, to);
    final name = profile.businessName;
    final zip = Archive()
      ..addFile(ArchiveFile.bytes('1 Masters.xml', TallyWriter.masters(name, t.ledgers, t.items)))
      ..addFile(ArchiveFile.bytes('2 Vouchers.xml', TallyWriter.vouchers(name, t.vouchers)))
      ..addFile(ArchiveFile.bytes('READ ME.txt', utf8.encode(_tallyReadMe(from, to))));
    return _takeOut(
      'the books for Tally',
      fileName: '${_exportName}_Tally_${DateHelpers.isoDate.format(from)}_${DateHelpers.isoDate.format(to)}.zip',
      bytes: Uint8List.fromList(ZipEncoder().encode(zip)),
    );
  }

  String _tallyReadMe(DateTime from, DateTime to) => '''
${profile.businessName}, ${DateHelpers.shortDate.format(from)} to ${DateHelpers.shortDate.format(to)}

1. Unpack this ZIP.
2. In TallyPrime make a new company whose books begin on ${DateHelpers.shortDate.format(from)}.
3. Import > Masters: choose "1 Masters.xml".
4. Import > Transactions: choose "2 Vouchers.xml".

What happened before ${DateHelpers.shortDate.format(from)} is in the opening balances.
Bills come over as sales and purchase vouchers with their totals and tax. Their goods and GST details
do not, so file GST returns from SMRT Ledger. Items come over with the stock of the first day.

Try it in a new company first, and compare the trial balance with the one in SMRT Ledger.
''';

  String get _exportName {
    final s = profile.businessName.replaceAll(RegExp(r'[^a-zA-Z0-9]+'), '_').replaceAll(RegExp(r'^_+|_+$'), '');
    return s.isEmpty ? 'Books' : s;
  }

  Future<String?> _takeOut(String what, {required String fileName, required Uint8List bytes}) async {
    final message = await VaultFileStore.exportOrShareBytes(
      fileName: fileName,
      bytes: bytes,
      mimeType: 'application/zip',
      subject: '${profile.businessName}: $what',
      preferSaveDialog: true,
    );
    if (message != null && !_isReadOnlySession) {
      _ledgerDb!.recordAuditEvent(eventType: 'EXPORTED', summary: 'Exported $what');
      await _save();
    }
    return message;
  }

  /// A backup before something large. When none can be made, the change goes ahead: it can be undone.
  Future<void> _backUpFirst(String why) async {
    try {
      await backUpNow(why: why);
    } catch (e) {
      _backupProblem = VaultFileStore.describeFileError(e);
    }
  }
}
