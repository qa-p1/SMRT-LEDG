import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smrt_ledger/core/constants/accounting_constants.dart';
import 'package:smrt_ledger/core/database/ledger_database.dart';
import 'package:smrt_ledger/core/models/import_data.dart';
import 'package:smrt_ledger/core/models/money.dart';
import 'package:smrt_ledger/core/services/csv.dart';
import 'package:smrt_ledger/core/services/tally_xml.dart';
import 'package:smrt_ledger/core/state/ledger_controller.dart';
import 'package:smrt_ledger/core/storage/sqlite_engine.dart';
import 'package:smrt_ledger/core/storage/vault_file_store.dart';
import 'package:smrt_ledger/main.dart';
import 'package:smrt_ledger/ui/screens/transfer_screen.dart';

import 'support/app_harness.dart';

void main() {
  setUp(useTempDocuments);

  /// What the app handed to the save dialog.
  Map<String, Uint8List> catchFiles() {
    final sent = <String, Uint8List>{};
    final real = VaultFileStore.exportHandler;
    addTearDown(() => VaultFileStore.exportHandler = real);
    VaultFileStore.exportHandler = ({required fileName, required Uint8List bytes, required mimeType, subject, text, preferSaveDialog = false}) async {
      sent[fileName] = bytes;
      return 'Saved $fileName';
    };
    return sent;
  }

  Future<LedgerController> demo() async {
    final ctrl = LedgerController();
    addTearDown(() => ctrl.lockVault(silent: true));
    await ctrl.createSampleDemoVault();
    return ctrl;
  }

  test('everything as open tables, in a ZIP that needs its password', () async {
    final sent = catchFiles();
    final ctrl = await demo();
    await expectLater(ctrl.exportOpenZip('short'), throwsA(isA<FinancialIntegrityException>()));
    await ctrl.exportOpenZip('open sesame 1');
    final bytes = sent.values.single;
    expect(sent.keys.single, matches(r'_open_\d{4}-\d\d-\d\d\.zip$'));
    final somebody = ctrl.parties.first.party.name;
    expect(utf8.decode(bytes, allowMalformed: true), isNot(contains(somebody)));

    final zip = ZipDecoder().decodeBytes(bytes, password: 'open sesame 1');
    String read(String name) => utf8.decode(zip.findFile(name)!.readBytes()!);
    expect(read('Parties.csv'), contains(somebody));
    expect(read('READ ME.txt'), contains('paise'));
    final all = (jsonDecode(read('all.json')) as Map)['tables'] as Map;
    expect((all['vouchers'] as List).length, greaterThan(ctrl.recentEntries.length - 1));
    expect((all['profiles'] as List).first as Map, isNot(contains('pin_hash')));
    expect(read('tables/profiles.csv'), isNot(contains('pin_salt')));

    // The entries table adds up to what the app says.
    final rows = Csv.read(utf8.encode(read('Parties.csv')));
    final get = rows.first.indexOf('They owe'), name = rows.first.indexOf('Name');
    final first = ctrl.parties.firstWhere((p) => p.netBalance.isPositive);
    expect(Money.parse(rows.firstWhere((r) => r[name] == first.party.name)[get]), first.netBalance);

    for (final wrong in ['open sesame 2', null]) {
      Object? got;
      try {
        got = ZipDecoder().decodeBytes(bytes, password: wrong).findFile('Parties.csv')?.readBytes();
      } catch (_) {}
      expect(got == null || !utf8.decode(got as List<int>, allowMalformed: true).contains(somebody), isTrue);
    }
  });

  test('to Tally and back: the same balances', () async {
    final sent = catchFiles();
    final ctrl = await demo();
    final now = DateTime.now();
    for (final from in [DateTime(2000), DateTime(now.year, now.month - 1)]) {
      sent.clear();
      await ctrl.exportTally(from, now);
      final zip = ZipDecoder().decodeBytes(sent.values.single);
      final d = TallyReader.read([for (final n in ['1 Masters.xml', '2 Vouchers.xml']) zip.findFile(n)!.readBytes()!]);
      expect(d.problems, isEmpty);

      final opening = d.parties.fold(Money.zero, (t, p) => t + p.opening) + d.accounts.fold(Money.zero, (t, a) => t + a.opening);
      final goods = d.items.fold(Money.zero, (t, i) => t + (i.stockValue ?? Money.zero));
      expect(opening, -goods, reason: 'Tally shows a difference in opening balances otherwise');

      final session = await SmrtSqliteEngine.openEmpty();
      addTearDown(session.disposeAndWipe);
      final db = LedgerDatabase(session.db)..initializeNewVault(businessName: 'Back', stateCode: '27', openingCashBalance: Money.zero);
      db.importData(d, ImportChoices(openingDate: from));
      expect(
        {for (final s in db.getPartySummaries()) s.party.name: s.netBalance},
        {for (final s in ctrl.parties) s.party.name: s.netBalance},
      );
      expect(
        {for (final a in db.getPaymentAccounts()) if (!a.currentBalance.isZero) a.name: a.currentBalance},
        {for (final a in ctrl.accounts) if (!a.currentBalance.isZero) a.name: a.currentBalance},
      );
      expect(db.getTrialBalance().isBalanced, isTrue);
    }
  });

  test('two parties with one name, and one called like a group of Tally, get names of their own', () {
    final used = <String>{};
    expect(
      [for (final n in ['Ramesh', 'ramesh', 'Sundry Debtors', ' A  B ', '']) TallyWriter.uniqueName(n, used)],
      ['Ramesh', 'ramesh (2)', 'Sundry Debtors (ledger)', 'A B', 'No name'],
    );
  });

  test('who may do it', () async {
    catchFiles();
    final ctrl = await openTestApp();
    await actAs(ctrl, ProfileRole.accountant);
    await expectLater(ctrl.exportOpenZip('long enough'), throwsA(isA<PermissionDeniedException>()));
    await actAsOwner(ctrl);
    await actAs(ctrl, ProfileRole.readOnly, name: 'Viewer');
    expect(ctrl.canImport, isFalse);
    await expectLater(
      ctrl.importData(const ImportData(source: 'a list', parties: [ImportParty('A')]), ImportChoices(openingDate: DateTime(2026))),
      throwsA(isA<PermissionDeniedException>()),
    );
  });

  testWidgets('a Khatabook report from file to undo', (tester) async {
    tester.view.physicalSize = const Size(390, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    late LedgerController ctrl;
    await tester.runAsync(() async => ctrl = await openTestApp());
    final real = TransferScreen.pick;
    addTearDown(() => TransferScreen.pick = real);
    ChosenFile csv(String s, [String name = 'khatabook.csv']) => ChosenFile(name, utf8.encode(s));
    TransferScreen.pick = () async => csv('%PDF-1.7', 'report.pdf');

    await tester.pumpWidget(SmrtLedgerApp(controller: ctrl));
    await tester.pumpAndSettle();
    await tester.tap(find.text('More'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Settings'));
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Import and export'));
    await tester.tap(find.text('Import and export'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choose a file'));
    await tester.pumpAndSettle();
    expect(find.textContaining('This is a PDF'), findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();

    TransferScreen.pick = () async => csv('Account Statement,,,,\nDate,Customer Name,Details,Debit(-),Credit(+)\n05/04/2026,Ramesh,Rice,500,\n06/04/2026,Ramesh,,,200\n07/04/2026,Sita,Dal,80,\nbad 1/1/1,Sita,Dal,80,\n');
    await tester.tap(find.text('Choose a file'));
    await tester.pumpAndSettle();
    expect(find.text('₹380.00'), findsOneWidget, reason: "you'll get");
    expect(find.textContaining('Line 6'), findsOneWidget);
    expect(find.text('Only who owes what'), findsOneWidget);
    await tester.tap(find.text('Gave and got are the wrong way round'));
    await tester.pumpAndSettle();
    expect(find.text('₹380.00 to give'), findsNothing);
    expect(find.text('₹300.00 to give'), findsOneWidget);
    await tester.tap(find.text('Gave and got are the wrong way round'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Import 2 parties, 3 entries'));
    await tester.pump(const Duration(milliseconds: 100));
    await pumpUntil(tester, () => find.text('Done').evaluate().isNotEmpty);
    await tester.pumpAndSettle();
    expect({for (final p in ctrl.parties) p.party.name: p.netBalance}, {'Ramesh': const Money.rupees(300), 'Sita': const Money.rupees(80)});
    expect(find.text('2 parties, 3 entries'), findsOneWidget);
    late List<String> why;
    await tester.runAsync(() async => why = [for (final b in await ctrl.getBackups()) b.why]);
    expect(why, ['import']);

    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(find.text('khatabook.csv'), findsOneWidget);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Undo it'));
    await tester.pump(const Duration(milliseconds: 100));
    await pumpUntil(tester, () => find.text('The import is undone.').evaluate().isNotEmpty);
    await tester.pumpAndSettle();
    expect(find.text('Undone'), findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
  });
}
