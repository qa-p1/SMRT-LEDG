import 'dart:typed_data';

import 'package:sqlite3/common.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:typed_data/typed_buffers.dart';

import 'sqlite_engine.dart';

int _vfsCounter = 0;

class _IoSqliteSession implements SmrtSqliteSession {
  final InMemoryFileSystem _vfs;
  final String _dbPath;
  @override
  final CommonDatabase db;
  bool _disposed = false;

  _IoSqliteSession(this._vfs, this._dbPath, this.db);

  @override
  Uint8List exportSqliteBytes() {
    if (_disposed) {
      throw StateError('SQLite session is already closed.');
    }
    // Ensure journal is flushed cleanly into main DB file inside InMemoryFileSystem.
    db.execute('PRAGMA wal_checkpoint(TRUNCATE);');
    final buffer = _vfs.fileData[_dbPath];
    if (buffer == null || buffer.isEmpty) {
      throw StateError('In-memory SQLite database buffer is empty.');
    }
    return Uint8List.fromList(buffer);
  }

  @override
  void disposeAndWipe() {
    if (_disposed) return;
    _disposed = true;
    try {
      db.close();
    } catch (_) {}
    for (final buf in _vfs.fileData.values) {
      if (buf != null && buf.isNotEmpty) {
        buf.fillRange(0, buf.length, 0);
      }
    }
    _vfs.fileData.clear();
    try {
      sqlite3.unregisterVirtualFileSystem(_vfs);
    } catch (_) {}
  }
}

Future<SmrtSqliteSession> openEmptySqliteSession() async {
  final vfsName = 'smrt_mem_vfs_${++_vfsCounter}';
  final vfs = InMemoryFileSystem(name: vfsName);
  sqlite3.registerVirtualFileSystem(vfs, makeDefault: false);
  const path = '/smrt_vault.db';
  final db = sqlite3.open(path, vfs: vfsName);
  db.execute('PRAGMA journal_mode = MEMORY;');
  db.execute('PRAGMA foreign_keys = ON;');
  return _IoSqliteSession(vfs, path, db);
}

Future<SmrtSqliteSession> openSqliteSessionFromBytes(
  Uint8List sqliteBytes,
) async {
  final vfsName = 'smrt_mem_vfs_${++_vfsCounter}';
  final vfs = InMemoryFileSystem(name: vfsName);
  const path = '/smrt_vault.db';
  final buffer = Uint8Buffer(sqliteBytes.length);
  buffer.setRange(0, sqliteBytes.length, sqliteBytes);
  vfs.fileData[path] = buffer;
  sqlite3.registerVirtualFileSystem(vfs, makeDefault: false);
  final db = sqlite3.open(path, vfs: vfsName);
  db.execute('PRAGMA journal_mode = MEMORY;');
  db.execute('PRAGMA foreign_keys = ON;');
  return _IoSqliteSession(vfs, path, db);
}
