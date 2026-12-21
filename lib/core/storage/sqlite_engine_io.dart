import 'dart:typed_data';

import 'package:sqlite3/common.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:typed_data/typed_buffers.dart';

import 'sqlite_engine.dart';

const String _kTransferVfsName = 'smrt_mem_transfer_vfs';
InMemoryFileSystem? _transferVfs;
int _transferCounter = 0;

InMemoryFileSystem _ensureTransferVfs() {
  final existing = _transferVfs;
  if (existing != null) return existing;
  final vfs = InMemoryFileSystem(name: _kTransferVfsName);
  sqlite3.registerVirtualFileSystem(vfs, makeDefault: false);
  _transferVfs = vfs;
  return vfs;
}

void _wipeTransferPath(InMemoryFileSystem vfs, String path) {
  final keys = vfs.fileData.keys
      .where((k) => k == path || k.startsWith('$path-'))
      .toList();
  for (final k in keys) {
    final buf = vfs.fileData.remove(k);
    if (buf != null && buf.isNotEmpty) {
      buf.fillRange(0, buf.length, 0);
    }
  }
}

/// Pure C-native `:memory:` SQLite session with zero plaintext disk I/O.
/// Uses a short-lived in-memory VFS transfer buffer ONLY during serialize/deserialize
/// and closes/wipes it synchronously on the mutator thread so no VFS handle ever
/// outlives a single call or triggers GC finalizer thread errors.
class _IoSqliteSession implements SmrtSqliteSession {
  final Database _nativeDb;
  @override
  CommonDatabase get db => _nativeDb;
  bool _disposed = false;

  _IoSqliteSession(this._nativeDb);

  @override
  Uint8List exportSqliteBytes() {
    if (_disposed) {
      throw StateError('SQLite session is already closed.');
    }
    final vfs = _ensureTransferVfs();
    final path = '/export_${++_transferCounter}.db';
    Database? dstDb;
    try {
      dstDb = sqlite3.open(path, vfs: _kTransferVfsName);
      // Synchronous C-level SQLite online backup from :memory: -> RAM VFS
      _nativeDb.backup(dstDb);
      dstDb.close();
      dstDb = null;

      final buffer = vfs.fileData[path];
      if (buffer == null || buffer.isEmpty) {
        throw StateError('Exported SQLite memory buffer is empty.');
      }
      return Uint8List.fromList(buffer);
    } finally {
      try {
        dstDb?.close();
      } catch (_) {}
      _wipeTransferPath(vfs, path);
    }
  }

  @override
  void disposeAndWipe() {
    if (_disposed) return;
    _disposed = true;
    try {
      _nativeDb.execute('PRAGMA secure_delete = ON;');
    } catch (_) {}
    try {
      _nativeDb.close();
    } catch (_) {}
  }
}

Future<SmrtSqliteSession> openEmptySqliteSession() async {
  final db = sqlite3.openInMemory();
  db.execute('PRAGMA foreign_keys = ON;');
  db.execute('PRAGMA secure_delete = ON;');
  return _IoSqliteSession(db);
}

Future<SmrtSqliteSession> openSqliteSessionFromBytes(
  Uint8List sqliteBytes,
) async {
  final vfs = _ensureTransferVfs();
  final path = '/import_${++_transferCounter}.db';
  final buffer = Uint8Buffer(sqliteBytes.length);
  buffer.setRange(0, sqliteBytes.length, sqliteBytes);
  vfs.fileData[path] = buffer;

  Database? srcDb;
  try {
    srcDb = sqlite3.open(path, vfs: _kTransferVfsName);
    final liveDb = sqlite3.copyIntoMemory(srcDb);
    srcDb.close();
    srcDb = null;

    liveDb.execute('PRAGMA foreign_keys = ON;');
    liveDb.execute('PRAGMA secure_delete = ON;');
    return _IoSqliteSession(liveDb);
  } finally {
    try {
      srcDb?.close();
    } catch (_) {}
    _wipeTransferPath(vfs, path);
  }
}
