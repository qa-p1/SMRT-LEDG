part of 'ledger_controller.dart';

/// Accounting beyond the khata, banks and approvals. These cover the whole business, so a profile
/// that is limited to some parties cannot use them.
extension BooksActions on LedgerController {
  static const _see = Access(balances: true, profit: true, wholeBusiness: true);
  static const _add = Access(create: true, balances: true, profit: true, wholeBusiness: true);
  static const _change = Access(edit: true, balances: true, profit: true, wholeBusiness: true);
  static const _remove = Access(delete: true, balances: true, profit: true, wholeBusiness: true);

  /// Whether the profile in use may see assets, loans and bank statements at all.
  /// Together they show what the whole business earns and owns, so the right to see profit is needed too.
  bool get canUseBooks =>
      activeProfile != null &&
      activePermissions.canViewBalances &&
      activePermissions.canViewProfit &&
      !activePermissions.isLimited;

  /// Null for a profile that may not see this, so a page left open shows nothing after a change of profile.
  LedgerDatabase? get _books => canUseBooks ? _reader(_see) : null;

  // Entries with several lines ------------------------------------------------

  Future<String> saveOwnLines({
    String? id,
    required VoucherType type,
    required DateTime date,
    required List<EntryLine> lines,
    String narration = '',
    String referenceNo = '',
    PaymentMode mode = PaymentMode.cash,
    String tags = '',
    String? idempotencyKey,
  }) =>
      _commitMutation(
        (_) => Access(create: id == null, edit: id != null, balances: true, profit: true, wholeBusiness: true, voucherType: type, voucherId: id),
        (db) {
          _assertNeedNotAsk(type, lines.fold(Money.zero, (t, l) => t + l.debit));
          return db.saveOwnLines(
            id: id,
            type: type,
            date: date,
            lines: lines,
            narration: narration,
            referenceNo: referenceNo,
            mode: mode,
            branchId: db.branchForNewEntry(_activeBranchId),
            tags: tags,
            idempotencyKey: idempotencyKey,
          );
        },
      );

  List<EntryLine> getEntryLines(String voucherId) => _readerFor(voucherId)?.getEntryLines(voucherId) ?? const [];

  // Cost centres, tags, categories, accounts ------------------------------------

  List<CostCentre> get costCentres => _reader(const Access())?.getCostCentres() ?? const [];
  List<CostCentre> get archivedCostCentres =>
      [for (final c in _reader(const Access())?.getCostCentres(includeArchived: true) ?? const <CostCentre>[]) if (c.isArchived) c];
  List<String> get tags => _reader(const Access())?.getTags() ?? const [];

  Future<String> saveCostCentre({String? id, required String name}) =>
      _commitMutation(LedgerController._settings, (db) => db.saveCostCentre(id: id, name: name));

  Future<void> archiveCostCentre(String id, {bool archived = true}) =>
      _commitMutation(LedgerController._settings, (db) => db.archiveCostCentre(id, archived: archived));

  Future<void> setEntryMarks(String voucherId, {String? costCentreId, String tags = ''}) => _commitMutation(
        (_) => Access(edit: true, voucherId: voucherId),
        (db) => db.setEntryMarks(voucherId, costCentreId: costCentreId, tags: tags),
      );

  List<EntryCategory> categories({bool includeArchived = false}) =>
      _reader(const Access())?.getCategories(includeArchived: includeArchived) ?? const [];

  /// The names to choose from for an expense or an income: the person's own first.
  List<String> categoryNames({required bool isIncome}) => [
        for (final c in categories()) if (c.isIncome == isIncome) c.fullName,
        ...kExpenseCategories,
      ];

  Future<String> saveCategory(EntryCategory c) => _commitMutation(LedgerController._settings, (db) => db.saveCategory(c));

  Future<void> archiveCategory(String id, {bool archived = true}) =>
      _commitMutation(LedgerController._settings, (db) => db.archiveCategory(id, archived: archived));

  List<LedgerAccount> get archivedAccounts =>
      [for (final a in _books?.getChartOfAccounts(includeArchived: true) ?? const <LedgerAccount>[]) if (a.isArchived) a];

  Future<void> archiveAccount(String id, {bool archived = true}) =>
      _commitMutation(LedgerController._settings, (db) => db.archiveAccount(id, archived: archived));

  Future<void> addPartner(String name) => _commitMutation(LedgerController._settings, (db) => db.addPartner(name));

  String nextAccountCode(AccountGroup group) => _reader(const Access())!.nextAccountCode(group);

  // Fixed assets ----------------------------------------------------------------

  List<FixedAsset> get assets => _books?.getAssets() ?? const [];

  Future<String> saveAsset(FixedAsset a, {AssetSource source = AssetSource.paid, String? moneyAccountId, String? partyId}) =>
      _commitMutation(
        (_) => a.id.isEmpty ? _add : _change,
        (db) => db.saveAsset(a, source: source, moneyAccountId: moneyAccountId, partyId: partyId),
      );

  Future<int> postDepreciation(DateTime until, {String? assetId}) =>
      _commitMutation((_) => _add, (db) => db.postDepreciation(until, assetId: assetId));

  Money depreciationDue(FixedAsset a, DateTime until) =>
      (_books?.depreciationDue(a, until) ?? const []).fold(Money.zero, (t, d) => t + d.amount);

  Future<void> sellAsset(String id, {required DateTime on, required Money amount, String? moneyAccountId, String? partyId, bool onSaleBill = false}) =>
      _commitMutation(
        (_) => _add,
        (db) => db.sellAsset(id, on: on, amount: amount, moneyAccountId: moneyAccountId, partyId: partyId, onSaleBill: onSaleBill),
      );

  Future<void> undoAssetSale(String id) => _commitMutation((_) => _remove, (db) => db.undoAssetSale(id));

  // Loans -------------------------------------------------------------------------

  List<Loan> get loans => _books?.getLoans() ?? const [];

  Future<String> addLoan(Loan l, {bool isOpening = false, Money charges = Money.zero}) =>
      _commitMutation((_) => _add, (db) => db.addLoan(l, isOpening: isOpening, charges: charges));

  Future<String> payLoan(
    String loanId, {
    required DateTime date,
    required Money principal,
    required Money interest,
    Money penalty = Money.zero,
    required String moneyAccountId,
    String referenceNo = '',
    bool isExtra = false,
    String? idempotencyKey,
  }) =>
      _commitMutation(
        (_) => _add,
        (db) => db.payLoan(
          loanId,
          date: date,
          principal: principal,
          interest: interest,
          penalty: penalty,
          moneyAccountId: moneyAccountId,
          referenceNo: referenceNo,
          isExtra: isExtra,
          idempotencyKey: idempotencyKey,
        ),
      );

  Future<void> closeLoan(String id, {bool closed = true}) =>
      _commitMutation((_) => _change, (db) => db.closeLoan(id, closed: closed));

  // Month end ---------------------------------------------------------------------

  List<SpreadCost> get spreadCosts => _books?.getSpreadCosts() ?? const [];
  List<DueWork> get monthEndWork => canUseBooks ? _books?.getMonthEndWork() ?? const [] : const [];

  Future<int> postMonthEndWork() => _commitMutation((_) => _add, (db) => db.postMonthEndWork());

  Future<String> addSpreadCost(SpreadCost s, {DateTime? paidOn, String? moneyAccountId}) =>
      _commitMutation((_) => _add, (db) => db.addSpreadCost(s, paidOn: paidOn, moneyAccountId: moneyAccountId));

  Future<void> payAccrued(String id, {required DateTime date, required Money amount, required String moneyAccountId}) =>
      _commitMutation((_) => _add, (db) => db.payAccrued(id, date: date, amount: amount, moneyAccountId: moneyAccountId));

  Future<void> stopSpread(String id, {required DateTime on}) =>
      _commitMutation((_) => _change, (db) => db.stopSpread(id, on: on));

  /// Removed assets ("asset"), loans ("loan") or spread costs ("spread").
  List<({String madeFor, String name})> getRemoved(String kind) => _books?.getRemoved(kind) ?? const [];

  Future<void> setMadeForRemoved(String madeFor, {required bool removed}) =>
      _commitMutation((_) => _remove, (db) => db.setMadeForRemoved(madeFor, removed: removed));

  // Approvals -----------------------------------------------------------------------

  static const _askAboveKey = 'expense_ask_above_paise';

  /// Staff who may not approve have to ask for expenses above this. Null: they need not ask.
  Money? get askAbove {
    final v = int.tryParse(_reader(const Access())?.getSetting(_askAboveKey) ?? '');
    return v == null ? null : Money.paise(v);
  }

  Future<void> setAskAbove(Money? limit) => _commitMutation(LedgerController._settings, (db) {
        db.setSetting(_askAboveKey, limit == null ? '' : '${limit.paise}');
        db.recordAuditEvent(
          eventType: 'APPROVALS_CHANGED',
          summary: limit == null
              ? 'Expenses no longer need approval'
              : 'Staff ask before entering an expense above ${limit.format()}',
        );
      });

  bool get canApprove => activeProfile != null && (activeProfile!.isOwner || activePermissions.canApproveExpenses);

  /// True when the profile in use has to ask before this is booked.
  bool mustAsk(VoucherType type, Money amount) {
    final limit = askAbove;
    return type == VoucherType.cashOut && limit != null && amount > limit && !canApprove;
  }

  void _assertNeedNotAsk(VoucherType type, Money amount) {
    if (mustAsk(type, amount)) {
      throw PermissionDeniedException('Expenses above ${askAbove!.format()} need a yes first.');
    }
  }

  /// Everybody sees what they asked for; those who may approve see all.
  List<PendingExpense> pendingExpenses({bool onlyWaiting = true}) => [
        for (final p in _reader(const Access())?.getPendingExpenses(onlyWaiting: onlyWaiting) ?? const <PendingExpense>[])
          if (canApprove || p.askedById == activeProfile?.id) p,
      ];

  List<NewAttachment> pendingAttachments(String id) {
    if (!pendingExpenses(onlyWaiting: false).any((p) => p.id == id)) return const [];
    return _reader(const Access())!.pendingAttachments(id);
  }

  Future<String> askForExpense({
    required Money amount,
    required DateTime day,
    required String category,
    String narration = '',
    PaymentMode mode = PaymentMode.cash,
    String? accountId,
    String? partyId,
    String referenceNo = '',
    List<NewAttachment> attachments = const [],
  }) =>
      _commitMutation(
        (_) => Access(create: true, partyIds: [?partyId]),
        (db) => db.askForExpense(
          amount: amount,
          day: day,
          category: category,
          narration: narration,
          mode: mode,
          accountId: accountId,
          partyId: partyId,
          branchId: db.branchForNewEntry(_activeBranchId),
          referenceNo: referenceNo,
          attachments: attachments,
        ),
      );

  Future<void> answerExpense(String id, {required bool approve, String answer = ''}) => _commitMutation(
        (_) {
          if (!canApprove) throw PermissionDeniedException('"${activeProfile?.name}" may not approve expenses.');
          return const Access(create: true);
        },
        (db) => db.answerExpense(id, approve: approve, answer: answer),
      );

  // Small suppliers -------------------------------------------------------------------

  List<MsmeBill> get msmeBills => canUseBooks ? _books?.getMsmeBills() ?? const [] : const [];

  // Banks -------------------------------------------------------------------------------

  List<BankLine> bankLines(String accountId, {DateTime? from, DateTime? to}) =>
      _books?.getBankLines(accountId, from: from, to: to) ?? const [];
  Map<String, BankSuggestion> bankSuggestions(String accountId) => _books?.suggestBankMatches(accountId) ?? const {};
  List<BankMatch> unmatchedMovements(String accountId) => _books?.getUnmatchedMovements(accountId) ?? const [];
  BankPosition? bankPosition(String accountId, DateTime day) => _books?.getBankPosition(accountId, day);
  List<BankRule> get bankRules => _books?.getBankRules() ?? const [];

  Future<({int added, int known})> importBankLines(String accountId, List<BankLine> lines) =>
      _commitMutation((_) => _add, (db) => db.importBankLines(accountId, lines));
  Future<void> undoLastBankImport(String accountId) =>
      _commitMutation((_) => _remove, (db) => db.undoLastImport(accountId));
  Future<int> autoMatchBankLines(String accountId) =>
      _commitMutation((_) => _change, (db) => db.autoMatchBankLines(accountId));
  Future<void> matchBankLine(String lineId, List<String> voucherIds) =>
      _commitMutation((_) => _change, (db) => db.matchBankLine(lineId, voucherIds));
  Future<void> unmatchBankLine(String lineId) => _commitMutation((_) => _change, (db) => db.unmatchBankLine(lineId));
  Future<void> ignoreBankLine(String lineId, {bool ignored = true}) =>
      _commitMutation((_) => _change, (db) => db.ignoreBankLine(lineId, ignored: ignored));
  Future<void> deleteBankRule(String id) => _commitMutation((_) => _change, (db) => db.deleteBankRule(id));

  Future<String> entryFromBankLine(
    String lineId, {
    String? partyId,
    String category = '',
    String? otherAccountId,
    String narration = '',
    String remember = '',
  }) =>
      _commitMutation(
        (_) => _add,
        (db) => db.entryFromBankLine(
          lineId,
          partyId: partyId,
          category: category,
          otherAccountId: otherAccountId,
          narration: narration,
          remember: remember,
        ),
      );
}
