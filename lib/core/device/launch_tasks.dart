import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// What was tapped on the home screen of the phone: a shortcut of the app icon, or the widget.
enum LaunchTask { gave, got, expense, bill }

class LaunchTasks {
  static const _channel = MethodChannel('com.smrtledger/launch');

  static bool get _onPhone =>
      !kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS);

  static void onChosen(void Function() handler) {
    if (!_onPhone) return;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'taskChosen') handler();
    });
  }

  /// The task that waits, once.
  static Future<LaunchTask?> take() async {
    if (!_onPhone) return null;
    try {
      final name = await _channel.invokeMethod<String>('takeTask');
      return LaunchTask.values.where((t) => t.name == name).firstOrNull;
    } on MissingPluginException {
      return null;
    }
  }
}
