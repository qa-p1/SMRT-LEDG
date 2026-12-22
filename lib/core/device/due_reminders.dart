import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/timezone.dart' as tz;

import '../l10n/tr.dart';

/// One for the whole app.
final dueReminders = DueReminders();

/// A notification on the mornings when payments fall due. It is set on the phone itself.
///
/// The phone stores notifications unencrypted and shows them on the lock screen, so they never hold
/// a name, an amount or the business name.
class DueReminders {
  static const daysAhead = 14;
  static const _hour = 10;

  static bool get supported =>
      !kIsWeb &&
      const [TargetPlatform.iOS, TargetPlatform.android, TargetPlatform.macOS]
          .contains(defaultTargetPlatform);

  final _plugin = FlutterLocalNotificationsPlugin();
  bool _ready = false;

  static String _key(String fileId) => 'smrt_due_reminders:$fileId';

  Future<bool> isOn(String fileId) async =>
      supported && ((await SharedPreferences.getInstance()).getBool(_key(fileId)) ?? false);

  /// Asks for permission the first time. False when the user does not allow notifications.
  Future<bool> turnOn(String fileId) async {
    await _prepare();
    final allowed = await switch (defaultTargetPlatform) {
      TargetPlatform.android => _plugin
          .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
          ?.requestNotificationsPermission(),
      TargetPlatform.iOS => _plugin
          .resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>()
          ?.requestPermissions(alert: true, sound: true),
      _ => _plugin
          .resolvePlatformSpecificImplementation<MacOSFlutterLocalNotificationsPlugin>()
          ?.requestPermissions(alert: true, sound: true),
    };
    if (allowed != true) return false;
    await (await SharedPreferences.getInstance()).setBool(_key(fileId), true);
    return true;
  }

  Future<void> turnOff(String fileId) async {
    await (await SharedPreferences.getInstance()).remove(_key(fileId));
    if (supported) await _clear(fileId);
  }

  /// Replaces what is set for this file by [counts]: how many parties are due on which day.
  Future<void> update(String fileId, Map<DateTime, int> counts) async {
    if (!await isOn(fileId)) return;
    await _clear(fileId);
    final now = DateTime.now();
    for (final r in plan(fileId, counts, now)) {
      await _plugin.zonedSchedule(
        id: r.id,
        title: 'SMRT Ledger',
        body: r.text,
        scheduledDate: tz.TZDateTime.from(r.at, tz.UTC),
        // Does not need Android's exact-alarm permission. It may come a little later.
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails('due', tr('Payments due')),
          iOS: const DarwinNotificationDetails(),
          macOS: const DarwinNotificationDetails(),
        ),
      );
    }
  }

  @visibleForTesting
  static List<({int id, DateTime at, String text})> plan(
    String fileId,
    Map<DateTime, int> counts,
    DateTime now,
  ) =>
      [
        for (final MapEntry(key: day, value: count) in counts.entries)
          if (count > 0 && DateTime(day.year, day.month, day.day, _hour).isAfter(now))
            (
              id: _id(fileId, day),
              at: DateTime(day.year, day.month, day.day, _hour),
              text: count == 1
                  ? tr('A payment is due today. Open the app to see it.')
                  : tr('$count payments are due today. Open the app to see them.'),
            ),
      ];

  /// Each file has its own block of numbers, so that one file does not clear another's reminders.
  static int _id(String fileId, DateTime day) {
    var hash = 0;
    for (final unit in fileId.codeUnits) {
      hash = (hash * 31 + unit) & 0xFFFFFF;
    }
    return hash * 64 + DateTime.utc(day.year, day.month, day.day).millisecondsSinceEpoch ~/ 86400000 % 64;
  }

  Future<void> _clear(String fileId) async {
    await _prepare();
    final today = DateTime.now();
    for (var i = 0; i < 64; i++) {
      await _plugin.cancel(id: _id(fileId, DateTime(today.year, today.month, today.day + i)));
    }
  }

  Future<void> _prepare() async {
    if (_ready) return;
    // Permission is asked for when the user turns reminders on, not when the app starts.
    const darwin = DarwinInitializationSettings(
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: false,
    );
    await _plugin.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
        iOS: IOSInitializationSettings(
          requestAlertPermission: false,
          requestBadgePermission: false,
          requestSoundPermission: false,
        ),
        macOS: darwin,
      ),
    );
    _ready = true;
  }
}
