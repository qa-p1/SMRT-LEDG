import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:smrt_ledger/core/constants/accounting_constants.dart';
import 'package:smrt_ledger/core/crypto/smrt_vault_codec.dart';
import 'package:smrt_ledger/core/models/money.dart';
import 'package:smrt_ledger/core/state/ledger_controller.dart';
import 'package:smrt_ledger/main.dart';
import 'package:smrt_ledger/ui/sheets/quick_entry_sheet.dart';
import 'package:smrt_ledger/ui/sheets/shared_file_sheet.dart';
import 'package:smrt_ledger/ui/widgets/attachments.dart';

import 'support/app_harness.dart';

void main() {
  final pdf = Uint8List.fromList(latin1.encode('%PDF-1.4 a bill'));

  test('photos and PDFs are known by what is in them', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final photo = await attachmentOf('x.bin', img.encodePng(img.Image(width: 30, height: 20)));
    expect((photo!.type, photo.mimeType), ('photo', 'image/jpeg'));
    expect(photo.bytes.sublist(0, 2), [0xff, 0xd8]);
    expect((await attachmentOf('Bill 12.pdf', pdf))!.fileName, 'Bill 12.pdf');
    expect(await attachmentOf('book.smrtledg', Uint8List.fromList(latin1.encode('SMRTLEDG....'))), isNull);
    expect(await attachmentOf('empty', Uint8List(0)), isNull);
    await expectLater(attachmentOf('big.pdf', Uint8List(6 << 20)..setAll(0, pdf)), throwsFormatException);
  });

  /// A phone that hands over [shared] once, and [task] once.
  void phone({Uint8List? shared, String? task}) {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(const MethodChannel('com.smrtledger/portable_file'), (call) async {
      final bytes = shared;
      if (call.method != 'takeOpenedFile' || bytes == null) return null;
      shared = null;
      return {'handle': 'content://mail/1', 'stableId': 'content://mail/1', 'fileName': 'Rent.pdf', 'canWrite': false, 'bytes': bytes};
    });
    messenger.setMockMethodCallHandler(const MethodChannel('com.smrtledger/launch'), (_) async {
      final now = task;
      task = null;
      return now;
    });
  }

  testWidgets('a shared PDF waits until the file is open, and goes to an entry', (tester) async {
    phone(shared: pdf);
    useTempDocuments();
    final ctrl = LedgerController();
    await tester.pumpWidget(SmrtLedgerApp(controller: ctrl));
    await tester.pumpAndSettle();
    expect(find.byType(SharedFileSheet), findsNothing);
    late String entry;
    final open = (await tester.runAsync(() async {
      await ctrl.createNewVault(businessName: 'Rao', password: kTestPassword, stateCode: '27', gstEnabled: false, openingCash: const Money.rupees(900), kdfParams: Argon2Params.testFast);
      entry = await ctrl.addLedgerEntry(voucherType: VoucherType.cashOut, amount: const Money.rupees(100), narration: 'rent of the shop');
      return true;
    }))!;
    expect(open, isTrue);
    await tester.pumpAndSettle();
    expect(find.byType(SharedFileSheet), findsOneWidget);
    expect(find.text('Rent.pdf'), findsOneWidget);
    await tester.tap(find.text('rent of the shop').last);
    await pumpUntil(tester, () => find.byType(SharedFileSheet).evaluate().isEmpty);
    expect(ctrl.getAttachmentsForVoucher(entry).single.fileName, 'Rent.pdf');
    await tester.runAsync(() => ctrl.lockVault(silent: true));
    await tester.pumpAndSettle();
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('a shortcut opens its form, once', (tester) async {
    phone(task: 'got');
    useTempDocuments();
    final ctrl = (await tester.runAsync(openTestApp))!;
    await tester.pumpWidget(SmrtLedgerApp(controller: ctrl));
    await tester.pumpAndSettle();
    expect(tester.widget<QuickEntrySheet>(find.byType(QuickEntrySheet)).initialType, VoucherType.youGot);
    Navigator.of(tester.element(find.byType(QuickEntrySheet))).pop();
    await tester.pumpAndSettle();
    expect(find.byType(QuickEntrySheet), findsNothing);
    debugDefaultTargetPlatformOverride = null;
  });
}
