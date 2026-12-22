import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smrt_ledger/core/crypto/smrt_vault_codec.dart';
import 'package:smrt_ledger/core/models/app_look.dart';
import 'package:smrt_ledger/core/models/app_part.dart';
import 'package:smrt_ledger/core/state/ledger_controller.dart';
import 'package:smrt_ledger/core/utils/date_helpers.dart';
import 'package:smrt_ledger/main.dart';
import 'package:smrt_ledger/ui/theme/app_theme.dart';

import 'support/app_harness.dart';

void main() {
  double contrast(Color a, Color b) {
    final (x, y) = (a.computeLuminance(), b.computeLuminance());
    return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05);
  }

  test('text can be read on everything it stands on', () {
    void check(SmrtColors c, double least) {
      final papers = {'canvas': c.canvas, 'surface': c.surface, 'elevated': c.surfaceElevated};
      final inks = {
        'primary': c.inkPrimary, 'secondary': c.inkSecondary, 'muted': c.inkMuted, 'brand': c.brand,
        'brass': c.brass, 'credit': c.credit, 'debit': c.debit, 'warning': c.warning, //
      };
      for (final MapEntry(key: ink, value: color) in inks.entries) {
        for (final MapEntry(key: paper, value: back) in papers.entries) {
          expect(contrast(color, back), greaterThanOrEqualTo(least), reason: '$ink on $paper');
        }
      }
      for (final (name, ink, back) in [
        ('button', c.brandOn, c.brand), ('brand', c.brand, c.brandSoft), ('brass', c.brass, c.brassSoft),
        ('credit', c.credit, c.creditSoft), ('debit', c.debit, c.debitSoft), ('warning', c.warning, c.warningSoft), //
      ]) {
        expect(contrast(ink, back), greaterThanOrEqualTo(4.5), reason: name);
      }
    }

    check(SmrtColors.light, 4.5);
    check(SmrtColors.dark, 4.5);
    check(SmrtColors.light.withHighContrast, 7);
    check(SmrtColors.dark.withHighContrast, 7);
  });

  testWidgets('everything that can be tapped has a name and is large enough', (tester) async {
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final handle = tester.ensureSemantics();
    useTempDocuments();
    final ctrl = LedgerController();
    addTearDown(() => ctrl.lockVault(silent: true));
    await tester.runAsync(() async {
      await ctrl.createSampleDemoVault(kdfParams: Argon2Params.testFast);
      await ctrl.setShown(AppPart.staff, true);
    });
    await tester.pumpWidget(SmrtLedgerApp(controller: ctrl));
    await tester.pumpAndSettle();
    final problems = <String>{};
    Future<void> check(String where) async {
      void look(SemanticsNode node) {
        node.visitChildren((n) {
          look(n);
          return true;
        });
        final d = node.getSemanticsData();
        if (node.isMergedIntoParent || node.isInvisible || d.flagsCollection.isHidden || !d.hasAction(SemanticsAction.tap)) return;
        if (d.flagsCollection.isTextField || d.flagsCollection.isLink) return;
        final size = MatrixUtils.transformRect(d.transform ?? Matrix4.identity(), d.rect).size;
        final name = [d.label, d.tooltip, d.value].firstWhere((t) => t.isNotEmpty, orElse: () => '');
        if (name.isEmpty) problems.add('$where: no name at ${d.rect}');
        // What is cut off at the edge of a list is larger once it is scrolled into view.
        final clip = node.parentPaintClipRect;
        final r = node.rect;
        final isCut = clip != null && (r.top <= clip.top || r.bottom >= clip.bottom || r.left <= clip.left || r.right >= clip.right);
        if (!isCut && (size.height < 47.9 || size.width < 47.9)) problems.add('$where: "${name.replaceAll('\n', ' / ')}" is only ${size.width.round()} x ${size.height.round()}');
      }

      look(tester.binding.renderViews.first.owner!.semanticsOwner!.rootSemanticsNode!);
    }

    await check('Overview');
    for (final tab in ['Parties', 'Bills', 'Cashbook', 'More']) {
      await tester.tap(find.text(tab).last);
      await tester.pumpAndSettle();
      await check(tab);
    }
    for (final page in ['Items and stock', 'Settings', 'Reports']) {
      await tester.tap(find.text('More').last);
      await tester.pumpAndSettle();
      for (var i = 0; i < 10 && find.text(page).evaluate().isEmpty; i++) {
        await tester.drag(find.byType(Scrollable).last, const Offset(0, -300));
        await tester.pumpAndSettle();
      }
      await tester.ensureVisible(find.text(page).last);
      await tester.pumpAndSettle();
      await tester.tap(find.text(page).last);
      await tester.pumpAndSettle();
      await check(page);
    }
    expect(problems.join('\n'), isEmpty);
    await tester.runAsync(ctrl.saveNow);
    handle.dispose();
  });

  test('the date format of the file is used everywhere, and the look is kept on this device', () async {
    useTempDocuments();
    final ctrl = await openTestApp();
    addTearDown(() => DateHelpers.use('dd MMM yyyy'));
    final day = DateTime(2026, 4, 5, 15, 30);
    await ctrl.updateBusinessProfile(ctrl.profile.copyWith(dateFormat: 'dd/MM/yyyy'));
    expect(DateHelpers.shortDate.format(day), '05/04/2026');
    expect(DateHelpers.dateTime.format(day), '05/04/2026, 03:30 PM');
    expect(DateHelpers.isoDate.format(day), '2026-04-05');
    DateHelpers.use('nonsense');
    expect(DateHelpers.shortDate.format(day), '05 Apr 2026');

    await ctrl.setLook(const AppLook(textScale: 1.3, highContrast: true, language: 'hi'));
    final again = LedgerController();
    await again.initialize();
    expect((again.look.textScale, again.look.highContrast, again.look.language), (1.3, true, 'hi'));
  });
}
