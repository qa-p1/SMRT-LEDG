import 'dart:typed_data';

import 'package:sqlite3/wasm.dart';
import 'package:typed_data/typed_buffers.dart';

import 'sqlite_engine.dart';

WasmSqlite3? _cachedWasm;
int _webVfsCounter = 0;

Future<WasmSqlite3> _getWasmSqlite() async {
  _cachedWasm ??= await WasmSqlite3.loadFromUrl(Uri.parse('sqlite3.wasm'));
  return _cachedWasm!;
}

class _WebSqliteSession implements SmrtSqliteSession {
  final WasmSqlite3 _wasm;
  final InMemoryFileSystem _vfs;
  final String _dbPath;
  @override
  final CommonDatabase db;
  bool _disposed = false;

  _WebSqliteSession(this._wasm, this._vfs, this._dbPath, this.db);

  @override
  Uint8List exportSqliteBytes() {
    if (_disposed) {
      throw StateError('SQLite session is already closed.');
    }
    final buffer = _vfs.fileData[_dbPath];
    if (buffer == null || buffer.isEmpty) {
      throw StateError('In-memory Web SQLite buffer is empty.');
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
      _wasm.unregisterVirtualFileSystem(_vfs);
    } catch (_) {}
  }
}

Future<SmrtSqliteSession> openEmptySqliteSession() async {
  final wasm = await _getWasmSqlite();
  final vfsName = 'smrt_web_vfs_${++_webVfsCounter}';
  final vfs = InMemoryFileSystem(name: vfsName);
  wasm.registerVirtualFileSystem(vfs, makeDefault: false);
  const path = '/smrt_vault.db';
  final db = wasm.open(path, vfs: vfsName);
  db.execute('PRAGMA journal_mode = MEMORY;');
  db.execute('PRAGMA temp_store = MEMORY;');
  db.execute('PRAGMA foreign_keys = ON;');
  return _WebSqliteSession(wasm, vfs, path, db);
}

Future<SmrtSqliteSession> openSqliteSessionFromBytes(
  Uint8List sqliteBytes,
) async {
  final wasm = await _getWasmSqlite();
  final vfsName = 'smrt_web_vfs_${++_webVfsCounter}';
  final vfs = InMemoryFileSystem(name: vfsName);
  const path = '/smrt_vault.db';
  final buffer = Uint8Buffer(sqliteBytes.length);
  buffer.setRange(0, sqliteBytes.length, sqliteBytes);
  vfs.fileData[path] = buffer;
  wasm.registerVirtualFileSystem(vfs, makeDefault: false);
  final db = wasm.open(path, vfs: vfsName);
  db.execute('PRAGMA journal_mode = MEMORY;');
  db.execute('PRAGMA temp_store = MEMORY;');
  db.execute('PRAGMA foreign_keys = ON;');
  return _WebSqliteSession(wasm, vfs, path, db);
}
