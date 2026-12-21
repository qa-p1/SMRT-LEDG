import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:smrt_ledger/core/device/due_reminders.dart';
import 'package:smrt_ledger/core/device/phone_contacts.dart';
import 'package:smrt_ledger/core/device/photos.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Photos', () {
    test('a large photo is stored as a small JPEG in the same shape', () async {
      final photo = img.Image(width: 3000, height: 1500);
      img.fill(photo, color: img.ColorRgb8(200, 30, 30));
      final small = img.decodeJpg(await Photos.asJpeg(img.encodePng(photo)))!;
      expect((small.width, small.height), (1600, 800));
      expect(small.getPixel(10, 10).r, closeTo(200, 6));
    });

    test('see-through parts become white in a JPEG and stay see-through in a logo', () async {
      final clear = img.encodePng(img.Image(width: 40, height: 40, numChannels: 4));
      expect(img.decodeJpg(await Photos.asJpeg(clear))!.getPixel(5, 5).r, greaterThan(250));
      expect(img.decodePng(await Photos.asPng(clear))!.getPixel(5, 5).a, 0);
    });

    test('a file that is not a picture is refused with a clear message', () {
      expect(
        Photos.asJpeg(Uint8List.fromList([1, 2, 3])),
        throwsA(isA<FormatException>()),
      );
    });
  });

  test('chosen phone contacts become parties, with a shop name when there is no person', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('com.smrtledger/phone_tools'),
      (call) async => [
        {
          'name': 'Asha Rao',
          'organization': 'Rao Dairy',
          'phones': ['+91 98200 12345', '022 2444 0000'],
          'email': 'asha@example.com',
          'address': '1 MG Road, Pune',
          'city': 'Pune',
        },
        {'name': '', 'organization': 'Gupta Stores', 'phones': ['9000000001']},
        {'name': '', 'phones': ['9000000002']},
      ],
    );
    final contacts = (await PhoneContacts.pick())!;
    expect(contacts.map((c) => c.name), ['Asha Rao', 'Gupta Stores']);
    expect(contacts.first.primaryPhone, '+919820012345');
    expect(contacts.first.secondaryPhones, '02224440000');
    expect((contacts.first.notes, contacts.last.notes), ('Rao Dairy', ''));
  });

  group('Due reminders', () {
    final now = DateTime(2026, 12, 21, 11);

    test('are set for 10 in the morning, and not for a time that has passed', () {
      final plan = DueReminders.plan('shop', {
        DateTime(2026, 12, 21): 2,
        DateTime(2026, 12, 22): 1,
        DateTime(2026, 12, 25): 3,
      }, now);
      expect(plan.map((r) => r.at), [DateTime(2026, 12, 22, 10), DateTime(2026, 12, 25, 10)]);
      expect(plan.first.text, 'A payment is due today. Open the app to see it.');
      expect(plan.last.text, '3 payments are due today. Open the app to see them.');
    });

    test('of two files never use the same number', () {
      final days = {for (var i = 1; i <= DueReminders.daysAhead; i++) DateTime(2026, 12, 21 + i): 1};
      final ids = [
        for (final file in ['a.smrtledg', 'b.smrtledg'])
          for (final r in DueReminders.plan(file, days, now)) r.id,
      ];
      expect(ids.toSet().length, 2 * DueReminders.daysAhead);
      expect(ids.every((id) => id >= 0 && id < 0x7FFFFFFF), isTrue, reason: 'Android uses 32 bits');
    });
  });
}
