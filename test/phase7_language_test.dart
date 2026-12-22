import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/material.dart' show Material, MaterialApp;
import 'package:flutter_test/flutter_test.dart';
import 'package:smrt_ledger/core/crypto/smrt_vault_codec.dart';
import 'package:smrt_ledger/core/l10n/tr.dart';
import 'package:smrt_ledger/core/models/app_look.dart';
import 'package:smrt_ledger/core/models/money.dart';
import 'package:smrt_ledger/core/state/ledger_controller.dart';
import 'package:smrt_ledger/main.dart';
import 'package:smrt_ledger/ui/screens/vault_gate_screen.dart';
import 'package:smrt_ledger/ui/sheets/vault_security_sheets.dart';

import 'support/app_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final place = RegExp(r'\{\d\}');
  tearDown(() => Tr.use(AppLanguage.english));

  Map<String, String> read(AppLanguage l) =>
      (jsonDecode(File('assets/l10n/${l.code}.json').readAsStringSync()) as Map<String, dynamic>).cast();

  test('every translation has the same places for values as the English', () {
    for (final l in AppLanguage.values.where((l) => l != AppLanguage.english)) {
      for (final MapEntry(:key, :value) in read(l).entries) {
        Set<String> places(String s) => {for (final m in place.allMatches(s)) m[0]!};
        expect(places(value), places(key), reason: key);
        expect(value.trim(), isNotEmpty, reason: key);
      }
    }
  });

  test('a text with values finds its own translation', () async {
    await Tr.use(AppLanguage.hindi);
    final wrong = <String>[];
    for (final MapEntry(:key, :value) in read(AppLanguage.hindi).entries) {
      if (!place.hasMatch(key) || key.replaceAll(place, '').replaceAll(RegExp('[^A-Za-z]'), '').isEmpty) continue;
      // A value right after another one is often empty.
      final empty = {for (final m in RegExp(r'\}\{(\d)').allMatches(key)) m[1]!};
      String fill(String s) => s.replaceAllMapped(place, (m) => empty.contains(m[0]![1]) ? '' : '4${m[0]![1]}');
      if (tr(fill(key)) != fill(value)) wrong.add('$key\n  ${tr(fill(key))}\n  ${fill(value)}');
    }
    expect(wrong, isEmpty);
  });

  test('every fixed text on the pages is translated', () async {
    await Tr.use(AppLanguage.hindi);
    Tr.missing = {};
    addTearDown(() => Tr.missing = null);
    final shown = RegExp(
      r"(?:\bText\(\s*|\b(?:title|subtitle|label|labelText|hintText|helperText|tooltip|message|suffixText|actionLabel): (?:const Text\()?)'((?:[^'\\$]|\\')+)'(?=\s*[,)\]])",
    );
    final names = {'SMRT Ledger', 'Excel', 'WhatsApp', 'English', 'SMS'};
    for (final f in Directory('lib/ui').listSync(recursive: true).whereType<File>()) {
      for (final m in shown.allMatches(f.readAsStringSync())) {
        final text = m[1]!.replaceAll(r"\'", "'");
        if (RegExp('[a-z]{2}').hasMatch(text) && !text.contains('@') && !names.contains(text)) tr(text);
      }
    }
    expect(Tr.missing, isEmpty);
  });

  test('values, dates and parts are put together', () async {
    await Tr.use(AppLanguage.hindi);
    expect(tr('Parties'), 'पार्टियाँ');
    expect(tr('PARTIES'), 'पार्टियाँ');
    expect(tr('05 Apr 2026'), '05 अप्रैल 2026');
    expect(tr('05/04/2026'), '05/04/2026');
    expect(tr('Overdue by 12 days'), '12 दिन देर');
    expect(tr('Customer · Overdue by 12 days'), 'ग्राहक · 12 दिन देर');
    expect(tr('1 month-end entry to make'), '1 महीने के अंत की एंट्री बनानी है');
    expect(tr('05 Apr 2026 to 30 Apr 2026'), '05 अप्रैल 2026 से 30 अप्रैल 2026');
    expect(tr('From 5 parties'), '5 पार्टियों से');
    // What people typed stays as it is.
    for (final own in ['Ganesh Traders', 'Bread to Go', 'Marigold', 'May Fashion', 'INV/26-27/0001', '₹1,200.00', 'राम स्टोर्स']) {
      expect(tr(own), own);
    }
    await Tr.use(AppLanguage.english);
    expect(tr('Parties'), 'Parties');
  });

  test('numbers from a Hindi keyboard are understood', () {
    expect(Money.tryParse('१,२३४.५०'), const Money.paise(123450));
    expect(QtyMilli.tryParse('२.५'), const QtyMilli(2500));
    expect(RateBps.tryParse('१८%'), const RateBps(1800));
  });

  testWidgets('the language is chosen on the first page, and only what is shown changes', (tester) async {
    useTempDocuments();
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final ctrl = LedgerController();
    addTearDown(() => ctrl.lockVault(silent: true));
    await tester.pumpWidget(SmrtLedgerApp(controller: ctrl));
    await tester.pumpAndSettle();
    expect(find.text('New business'), findsOneWidget);
    await tester.ensureVisible(find.byType(LanguageButton));
    await tester.tap(find.byType(LanguageButton));
    await tester.pumpAndSettle();
    await tester.tap(find.text('हिन्दी'));
    await tester.pumpAndSettle();
    expect(find.text('नया बिज़नेस'), findsOneWidget);
    expect(find.text('New business'), findsNothing);
    expect(tester.widget<MaterialApp>(find.byType(MaterialApp)).locale, const Locale('hi'));

    await tester.runAsync(() => ctrl.createSampleDemoVault(kdfParams: Argon2Params.testFast));
    await tester.pumpAndSettle();
    expect(find.text('पार्टियाँ'), findsWidgets);
    // A party may be called anything, also a word of the app.
    await tester.runAsync(() => ctrl.saveParty(name: 'Cash'));
    await tester.tap(find.text('पार्टियाँ').last);
    await tester.pumpAndSettle();
    expect(find.text('Cash'), findsOneWidget);
    // The file and its history stay in English, so that everybody who opens it can read them.
    expect(ctrl.chartOfAccounts.map((a) => a.name), contains('Sales Account'));

    // Kept for the next start.
    final next = LedgerController();
    await tester.runAsync(next.initialize);
    expect(next.look.language, 'hi');
    // And back again, also what never changes by itself.
    await tester.runAsync(() => ctrl.setLook(const AppLook(language: 'en')));
    await tester.pumpAndSettle();
    expect(find.text('Parties'), findsWidgets);
    expect(find.text('पार्टियाँ'), findsNothing);
  });

  testWidgets('the recovery words are never translated', (tester) async {
    await tester.runAsync(() => Tr.use(AppLanguage.hindi));
    // All of these are words of the app too.
    const words = 'day bill party month late item account cash';
    await tester.pumpWidget(LedgerScope(
      controller: LedgerController(),
      child: const MaterialApp(home: Material(child: RecoveryKeyRevealSheet(recoveryPhrase: words, vaultName: 'Rao Traders'))),
    ));
    for (final (i, w) in words.split(' ').indexed) {
      expect(tr(w), isNot(w));
      expect(find.text('${i + 1}. $w'), findsOneWidget);
    }
  });
}
