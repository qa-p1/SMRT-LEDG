import 'dart:ui';

import '../l10n/tr.dart';

/// How the app looks on this device: for people who read better with larger or darker text.
class AppLook {
  /// On top of the text size of the phone or computer.
  final double textScale;
  final bool highContrast;

  /// The code of the language, or empty for the language of the device.
  final String language;
  const AppLook({this.textScale = 1, this.highContrast = false, this.language = ''});

  AppLanguage get shownLanguage =>
      AppLanguage.of(language) ?? AppLanguage.of(PlatformDispatcher.instance.locale.languageCode) ?? AppLanguage.english;

  static const textScales = [(1.0, 'Normal'), (1.15, 'Large'), (1.3, 'Larger'), (1.5, 'Largest')];

  AppLook copyWith({double? textScale, bool? highContrast, String? language}) => AppLook(
        textScale: textScale ?? this.textScale,
        highContrast: highContrast ?? this.highContrast,
        language: language ?? this.language,
      );
}
