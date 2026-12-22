import 'dart:math';
import 'dart:typed_data';

import 'package:sqlite3/common.dart';
import 'package:sqlite3/sqlite3.dart';

import 'sqlite_engine.dart';

const String _kTransferVfsName = 'smrt_mem_transfer_vfs';
_TransferFiles? _transferVfs;
int _transferCounter = 0;

_TransferFiles _ensureTransferVfs() {
  final existing = _transferVfs;
  if (existing != null) return existing;
  final vfs = _TransferFiles(name: _kTransferVfsName);
  sqlite3.registerVirtualFileSystem(vfs, makeDefault: false);
  return _transferVfs = vfs;
}

/// Files in memory for copying a database in and out. A copy goes page by page, and a large book has
/// 40,000 pages, so each file is one block of the size it will have.
final class _TransferFiles extends BaseVirtualFileSystem {
  _TransferFiles({required super.name});

  final Map<String, _TransferFile> files = {};

  @override
  int xAccess(String path, int flags) => files.containsKey(path) ? 1 : 0;

  @override
  void xDelete(String path, int syncDir) => files.remove(path);

  @override
  String xFullPathName(String path) => path;

  @override
  XOpenResult xOpen(Sqlite3Filename path, int flags) {
    final name = path.path ?? '/temporary_${++_transferCounter}';
    return (outFlags: 0, file: files[name] ??= _TransferFile(Uint8List(0), 0));
  }

  @override
  void xSleep(Duration duration) {}
}

class _TransferFile extends BaseVfsFile {
  Uint8List bytes;
  int length;
  _TransferFile(this.bytes, this.length);

  int _lock = SqlFileLockingLevels.SQLITE_LOCK_NONE;

  void _reserve(int size) {
    if (size <= bytes.length) return;
    bytes = Uint8List(size > 2 * bytes.length ? size : 2 * bytes.length)..setRange(0, length, bytes);
  }

  void wipe() => bytes.fillRange(0, length, 0);

  @override
  int readInto(Uint8List buffer, int offset) {
    final count = min(buffer.length, length - offset);
    if (count <= 0) return 0;
    buffer.setRange(0, count, bytes, offset);
    return count;
  }

  @override
  void xWrite(Uint8List buffer, int fileOffset) {
    final end = fileOffset + buffer.length;
    _reserve(end);
    bytes.setRange(fileOffset, end, buffer);
    if (end > length) length = end;
  }

  @override
  void xTruncate(int size) {
    _reserve(size);
    if (size < length) bytes.fillRange(size, length, 0);
    length = size;
  }

  @override
  int xFileSize() => length;
  @override
  int xCheckReservedLock() => _lock >= SqlFileLockingLevels.SQLITE_LOCK_RESERVED ? 1 : 0;
  @override
  void xLock(int mode) => _lock = mode;
  @override
  void xUnlock(int mode) => _lock = mode;
  @override
  void xClose() {}
  @override
  void xSync(int flags) {}
}

void _wipeTransferPath(_TransferFiles vfs, String path) {
  final names = vfs.files.keys.where((k) => k == path || k.startsWith('$path-')).toList();
  for (final n in names) {
    vfs.files.remove(n)!.wipe();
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
      int number(String pragma) => _nativeDb.select('PRAGMA $pragma;').first.columnAt(0) as int;
      final file = vfs.files[path] = _TransferFile(Uint8List(number('page_count') * number('page_size')), 0);
      dstDb = sqlite3.open(path, vfs: _kTransferVfsName);
      // A half-made copy is thrown away, so SQLite need not be able to undo it.
      dstDb.execute('PRAGMA journal_mode = OFF;');
      _nativeDb.backup(dstDb);
      dstDb.close();
      dstDb = null;
      if (file.length == 0) throw StateError('The copy of the book is empty.');
      vfs.files.remove(path);
      return Uint8List.sublistView(file.bytes, 0, file.length);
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
  db.execute('PRAGMA temp_store = MEMORY;');
  return _IoSqliteSession(db);
}

Future<SmrtSqliteSession> openSqliteSessionFromBytes(
  Uint8List sqliteBytes,
) async {
  final vfs = _ensureTransferVfs();
  final path = '/import_${++_transferCounter}.db';
  // The bytes themselves, which are wiped below: nobody needs them after this.
  vfs.files[path] = _TransferFile(sqliteBytes, sqliteBytes.length);

  Database? srcDb;
  try {
    srcDb = sqlite3.open(path, vfs: _kTransferVfsName);
    final liveDb = sqlite3.copyIntoMemory(srcDb);
    srcDb.close();
    srcDb = null;

    liveDb.execute('PRAGMA foreign_keys = ON;');
    liveDb.execute('PRAGMA secure_delete = ON;');
    liveDb.execute('PRAGMA temp_store = MEMORY;');
    return _IoSqliteSession(liveDb);
  } finally {
    try {
      srcDb?.close();
    } catch (_) {}
    _wipeTransferPath(vfs, path);
  }
}
