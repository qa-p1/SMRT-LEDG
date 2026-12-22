import 'dart:typed_data';

import 'backup_store_io.dart' if (dart.library.js_interop) 'backup_store_web.dart' as platform;

/// An encrypted copy of a file, made by the app and kept on this device.
class BackupFile {
  /// The file ID inside the ledger file. It stays the same when the file is moved or renamed.
  final String key;
  final String name;
  final DateTime at;
  final int sizeBytes;

  /// Why it was made: "daily", "saves", "import"…
  final String why;
  const BackupFile({required this.key, required this.name, required this.at, required this.sizeBytes, required this.why});
}

/// How often a copy is made, and how many stay.
class BackupRules {
  /// After this many saves. 0 leaves only the one before the first change of a day.
  final int everySaves;
  final int keep;
  const BackupRules({this.everySaves = 20, this.keep = 10});

  static const saveChoices = [0, 10, 20, 50];
  static const keepChoices = [5, 10, 20, 50];

  /// Those that are not needed any more: neither among the newest [keep], nor the last one of one of the
  /// latest seven days that have any. A busy day alone must not push out the days before it.
  List<BackupFile> tooMany(List<BackupFile> all) {
    final newest = [...all]..sort((a, b) => b.at.compareTo(a.at));
    final days = <String>{};
    final stay = <BackupFile>{...newest.take(keep)};
    for (final b in newest) {
      final day = '${b.at.year}-${b.at.month}-${b.at.day}';
      if (days.length < 7 && days.add(day)) stay.add(b);
    }
    return [for (final b in newest) if (!stay.contains(b)) b];
  }
}

/// Backups on this device. Each is a complete, encrypted ledger file with the password it had then.
class BackupStore {
  static bool get supported => platform.supported;

  static Future<void> add(String key, Uint8List encrypted, {required String why, required DateTime at}) =>
      platform.add(key, encrypted, why: why, at: at);

  /// The newest first. Without [key], those of every file.
  static Future<List<BackupFile>> list([String? key]) => platform.list(key);
  static Future<Uint8List> read(BackupFile b) => platform.read(b);
  static Future<void> delete(BackupFile b) => platform.delete(b);

  static Future<void> tidy(String key, BackupRules rules) async {
    for (final b in rules.tooMany(await list(key))) {
      await delete(b);
    }
  }
}
