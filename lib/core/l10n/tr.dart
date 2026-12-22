import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// The languages of the app. English is in the code; every other one is a file in assets/l10n that
/// gives the translation of each English text.
enum AppLanguage {
  english('en', 'English'),
  hindi('hi', 'हिन्दी');

  final String code;

  /// Its name in the language itself.
  final String label;
  const AppLanguage(this.code, this.label);

  static AppLanguage? of(String code) => values.where((l) => l.code == code).firstOrNull;
}

/// Shows texts in the language of the app. Texts are translated only where they are shown, so what is
/// saved in the file, printed on bills and exported does not depend on the language of the person.
class Tr {
  static AppLanguage _language = AppLanguage.english;
  static AppLanguage get language => _language;

  /// Whole texts, by their English.
  static Map<String, String> _whole = const {};

  /// The same in small letters, for headings in capitals and words in the middle of a sentence.
  static Map<String, String> _small = const {};

  /// Texts with places for values, by their longest word.
  static Map<String, List<_Template>> _templates = const {};
  static final _done = <String, String>{};

  /// Texts without a translation, collected for the tests.
  @visibleForTesting
  static Set<String>? missing;

  static Future<void> use(AppLanguage language) async {
    if (language == _language) return;
    final json = language == AppLanguage.english
        ? const <String, dynamic>{}
        : jsonDecode(utf8.decode(Uint8List.sublistView(await rootBundle.load('assets/l10n/${language.code}.json')))) as Map<String, dynamic>;
    _whole = {for (final e in json.entries) if (!_place.hasMatch(e.key)) e.key: e.value as String};
    _small = {for (final e in _whole.entries.toList().reversed) e.key.toLowerCase(): e.value};
    _templates = {};
    for (final e in json.entries) {
      if (_Template.of(e.key, e.value as String) case final t?) (_templates[t.word] ??= []).add(t);
    }
    _done.clear();
    _language = language;
  }

  static final _place = RegExp(r'\{\d\}');
  static final _english = RegExp('[A-Za-z]');
  static final _word = RegExp('[A-Za-z]+');

  static String text(String english) {
    if (_language == AppLanguage.english || !_english.hasMatch(english)) return english;
    if (_done[english] case final known?) return known;
    if (_done.length > 5000) _done.clear();
    final found = _find(english);
    if (found == null) missing?.add(english);
    return _done[english] = found ?? english;
  }

  static String? _find(String s) {
    if (_whole[s] ?? _small[s.toLowerCase()] case final t?) return t;
    final dated = _dates(s);
    if (!_english.hasMatch(dated)) return dated;
    final t = _template(s);
    // "₹500 · due 5 Apr" is made of parts that each have a translation.
    for (final mark in const ['\n', ' · ']) {
      if ((t == null || !t.has(mark)) && s.contains(mark)) return s.split(mark).map(text).join(mark);
    }
    if (_inside(s, t?.letters ?? 0) case final t?) return t;
    if (t != null) return t.fill(s);
    // Two or more sentences put together.
    if (s.contains('. ')) {
      final parts = s.split(RegExp(r'(?<=\.) '));
      final done = parts.map(text).toList();
      if (!listEquals(parts, done)) return done.join(' ');
    }
    return dated == s ? null : dated;
  }

  /// "Name *" and "12 late": a known text of more than [letters] letters, with something around it.
  static String? _inside(String s, int letters) {
    final m = RegExp(r'^([^A-Za-z{}]*)(.*?)([\s*:.,…]*)$', dotAll: true).firstMatch(s)!;
    if (m[1]!.isEmpty && m[3]!.isEmpty || m[2]!.replaceAll(RegExp('[^A-Za-z]'), '').length <= letters) return null;
    final t = _whole[m[2]] ?? _small[m[2]!.toLowerCase()];
    return t == null ? null : '${m[1]}$t${m[3]}';
  }

  static ({int letters, bool Function(String) has, String Function(String) fill})? _template(String s) {
    _Template? best;
    for (final w in {for (final m in _word.allMatches(s)) m[0]!.toLowerCase()}) {
      for (final t in _templates[w] ?? const <_Template>[]) {
        if ((best == null || t.isCloserThan(best)) && t.fits(s)) best = t;
      }
    }
    final t = best;
    return t == null ? null : (letters: t.letters, has: t.english.contains, fill: t.fill);
  }

  static final _date = RegExp(
      r'(?<=\d )(Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)[a-z]*\b|\b(Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)[a-z]*(?= \d)');

  static String _dates(String s) => s.replaceAllMapped(_date, (m) => _whole[m[0]] ?? m[0]!);
}

/// [english] in the language of the app.
String tr(String english) => Tr.text(english);
String? trN(String? english) => english == null ? null : Tr.text(english);

class _Template {
  final String english, target, word;

  /// How many letters are fixed. The one with the most fits best.
  final int letters;
  final RegExp _pattern;
  final List<int> _order;
  _Template._(this.english, this.target, this.word, this.letters, this._pattern, this._order);

  static final _place = RegExp(r'\{(\d)\}');

  static _Template? of(String english, String target) {
    final places = _place.allMatches(english).toList();
    if (places.isEmpty) return null;
    final fixed = english.replaceAll(_place, '\u0000');
    // Words next to a value without a space can grow together with it, so they are no good for looking up.
    final words = RegExp(r'(?<![A-Za-z\u0000])[A-Za-z]+(?![A-Za-z\u0000])').allMatches(fixed).map((m) => m[0]!).toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    if (words.isEmpty) return null;
    final pattern = StringBuffer('^');
    var at = 0;
    for (final p in places) {
      final isNextToLast = at > 0 && p.start == at;
      pattern
        ..write(RegExp.escape(english.substring(at, p.start)))
        // Two values without anything between them: the second one is an addition such as ", by Asha".
        ..write(isNextToLast ? r'((?:(?:, |\. | \(| · | ).*)?)' : '(.*?)');
      at = p.end;
    }
    pattern
      ..write(RegExp.escape(english.substring(at)))
      ..write(r'$');
    return _Template._(english, target, words.first.toLowerCase(), fixed.replaceAll(RegExp('[^A-Za-z]'), '').length,
        RegExp(pattern.toString(), dotAll: true), [for (final p in places) int.parse(p[1]!)]);
  }

  bool isCloserThan(_Template other) =>
      letters > other.letters || letters == other.letters && _fixed > other._fixed;

  int get _fixed => english.length - 3 * _order.length;

  bool fits(String s) {
    final m = _pattern.firstMatch(s);
    if (m == null) return false;
    // A name such as "Bread to Go" must stay as it is, so "{0} to {1}" is only for numbers.
    return letters > 3 || !english.startsWith('{') || [for (var i = 1; i <= m.groupCount; i++) m[i]!].any((v) => v.contains(RegExp(r'\d')));
  }

  String fill(String s) {
    final m = _pattern.firstMatch(s)!;
    final values = {for (final (i, n) in _order.indexed) n: Tr.text(m[i + 1]!)};
    return target.replaceAllMapped(_place, (p) => values[int.parse(p[1]!)] ?? '');
  }
}
