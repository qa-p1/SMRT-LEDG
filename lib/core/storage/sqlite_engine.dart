import 'dart:typed_data';
import 'package:sqlite3/common.dart';

import 'sqlite_engine_io.dart'
    if (dart.library.js_interop) 'sqlite_engine_web.dart' as platform_engine;

/// Cross-platform in-memory SQLite 3 database container that never writes
/// unencrypted SQLite files to disk on iOS, Android, macOS, Windows, Linux, or Web.
abstract class SmrtSqliteSession {
  CommonDatabase get db;

  /// Snapshots the entire live SQLite 3 database binary directly from RAM.
  Uint8List exportSqliteBytes();

  /// Closes the SQLite handle and zeroes out the in-memory database buffer.
  void disposeAndWipe();
}

class SmrtSqliteEngine {
  static Future<SmrtSqliteSession> openEmpty() =>
      platform_engine.openEmptySqliteSession();

  static Future<SmrtSqliteSession> openFromBytes(Uint8List sqliteBytes) =>
      platform_engine.openSqliteSessionFromBytes(sqliteBytes);
}
