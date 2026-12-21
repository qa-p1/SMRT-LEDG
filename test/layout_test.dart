import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smrt_ledger/core/crypto/recovery_key.dart';
import 'package:smrt_ledger/core/crypto/smrt_vault_codec.dart';
import 'package:smrt_ledger/core/models/money.dart';
import 'package:smrt_ledger/core/state/ledger_controller.dart';
import 'package:smrt_ledger/main.dart';
import 'package:smrt_ledger/ui/screens/app_shell.dart';
import 'package:smrt_ledger/ui/screens/party_detail_screen.dart';
import 'package:smrt_ledger/ui/sheets/entry_detail_sheet.dart';
import 'package:smrt_ledger/ui/sheets/invoice_builder_sheet.dart';
import 'package:smrt_ledger/ui/sheets/party_form_sheet.dart';
import 'package:smrt_ledger/ui/sheets/quick_entry_sheet.dart';
import 'package:smrt_ledger/ui/sheets/vault_security_sheets.dart';
import 'package:smrt_ledger/ui/widgets/common_widgets.dart';

import 'support/app_harness.dart';

/// Saves pictures of the screens when asked to:
/// `SMRT_SHOTS=/some/folder flutter test test/layout_test.dart --update-goldens`
Future<void> shot(WidgetTester tester, String name) async {
  final dir = Platform.environment['SMRT_SHOTS'];
  if (dir == null) return;
  await expectLater(find.byType(MaterialApp), matchesGoldenFile(Uri.file('$dir/$name.png')));
}

/// Every main screen, filled with the demo business, must fit without overflowing.
void main() {
  setUp(useTempDocuments);

  const sizes = {
    'small phone': Size(360, 640),
    'iPhone': Size(390, 844),
    'tablet': Size(820, 1180),
    'desktop': Size(1280, 800),
  };

  for (final MapEntry(key: name, value: size) in sizes.entries) {
    testWidgets('all screens fit on a $name', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final problems = <String>[];
      var screen = 'Start screen';
      final before = FlutterError.onError;
      FlutterError.onError = (details) {
        final where = RegExp(r'lib/ui/\S+').firstMatch('$details')?.group(0);
        problems.add('$screen: ${details.exceptionAsString().split('\n').first} $where');
      };
      addTearDown(() => FlutterError.onError = before);
      final ctrl = LedgerController();
      addTearDown(() => ctrl.lockVault(silent: true));

      await tester.pumpWidget(SmrtLedgerApp(controller: ctrl));
      await tester.pumpAndSettle();
      screen = 'Overview';
      await tester.runAsync(() async {
        await ctrl.createSampleDemoVault(kdfParams: Argon2Params.testFast);
        // Long names and large amounts are what break layouts.
        await ctrl.saveParty(
          name: 'Shree Venkateshwara Agro Commodities and Trading Company Private Limited',
          openingBalance: const Money.rupees(987654321),
        );
      });
      await tester.pumpAndSettle();
      await shot(tester, '$name-Overview');
      for (final tab in ['Parties', 'Cashbook', 'Reports', 'Vault']) {
        screen = tab;
        await tester.tap(find.text(tab).last);
        await tester.pumpAndSettle();
        await shot(tester, '$name-$tab');
      }

      final party = ctrl.parties.first;
      final sheets = <String, Widget>{
        'Quick entry': const QuickEntrySheet(),
        'Sale bill': const InvoiceBuilderSheet(),
        'New party': const PartyFormSheet(),
        'Party': PartyDetailScreen(partyId: party.party.id),
        'Entry': EntryDetailSheet(entry: ctrl.recentEntries.first),
        'Bank account': const PaymentAccountSheet(),
        'Reminder': PaymentReminderSheet(partySummary: party),
        'New vault': const CreateVaultSheet(),
        'Password': const ChangePasswordSheet(),
        'Recovery key': RecoveryKeyRevealSheet(
          recoveryPhrase: VaultRecoveryKey.generatePhrase(),
          vaultName: 'Rao Traders',
        ),
      };
      for (final MapEntry(key: label, value: sheet) in sheets.entries) {
        screen = label;
        final context = tester.element(find.byType(AppShell));
        unawaited(showSmrtSheet<void>(context: context, builder: (_) => sheet));
        await tester.pumpAndSettle();
        await shot(tester, '$name-$label');
        Navigator.of(context).pop();
        await tester.pumpAndSettle();
      }
      FlutterError.onError = before;
      expect(problems.toSet(), isEmpty);
    });
  }
}
