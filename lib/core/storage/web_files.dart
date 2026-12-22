import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

/// What the browser keeps for this app: encrypted files, and permissions for files on the computer.
/// Local storage holds only 5 MB, so files are in IndexedDB.
class BrowserStore {
  static Future<web.IDBDatabase>? _opening;

  static Future<web.IDBDatabase> _open() => _opening ??= () async {
        final request = web.window.indexedDB.open('smrt_ledger', 1);
        request.onupgradeneeded = ((web.Event _) {
          (request.result! as web.IDBDatabase).createObjectStore('files');
        }).toJS;
        return (await _done(request))! as web.IDBDatabase;
      }();

  static Future<JSAny?> _done(web.IDBRequest request) {
    final done = Completer<JSAny?>();
    request.onsuccess = ((web.Event _) => done.complete(request.result)).toJS;
    request.onerror = ((web.Event _) => done.completeError(StateError(request.error?.message ?? 'The browser refused.'))).toJS;
    return done.future;
  }

  static Future<JSAny?> get(String key) async =>
      _done((await _open()).transaction('files'.toJS).objectStore('files').get(key.toJS));

  static Future<Uint8List?> bytes(String key) async => ((await get(key)) as JSUint8Array?)?.toDart;

  /// Finishes when it is on the disk, not only accepted.
  static Future<void> _change(void Function(web.IDBObjectStore) change) async {
    final t = (await _open()).transaction('files'.toJS, 'readwrite');
    final done = Completer<void>();
    t.oncomplete = ((web.Event _) => done.complete()).toJS;
    void failed(web.Event _) {
      if (done.isCompleted) return;
      done.completeError(StateError(
        t.error?.name == 'QuotaExceededError' ? 'The browser has no space left for this file.' : t.error?.message ?? 'The browser refused.',
      ));
    }

    t.onerror = failed.toJS;
    t.onabort = failed.toJS;
    change(t.objectStore('files'));
    await done.future;
  }

  static Future<void> put(String key, JSAny value) => _change((s) => s.put(value, key.toJS));
  static Future<void> remove(String key) => _change((s) => s.delete(key.toJS));

  /// Asks the browser not to clear these files when it needs space.
  static Future<void> keep() async {
    try {
      await web.window.navigator.storage.persist().toDart;
    } catch (_) {
      // An older browser. The app reminds people to download a copy anyway.
    }
  }
}

extension type _Handle(web.FileSystemFileHandle _) implements web.FileSystemFileHandle {
  external JSPromise<JSString> queryPermission(JSObject what);
  external JSPromise<JSString> requestPermission(JSObject what);
}

/// A file on the computer that this page may change, in browsers that offer it (Chrome and Edge).
class ComputerFile {
  final web.FileSystemFileHandle handle;
  const ComputerFile(this.handle);
  ComputerFile.of(JSAny kept) : handle = kept as web.FileSystemFileHandle;

  static bool get isSupported => web.window.has('showOpenFilePicker');

  /// Null when nothing was chosen.
  static Future<ComputerFile?> pick() async {
    try {
      final chosen = await web.window.callMethod<JSPromise<JSArray<web.FileSystemFileHandle>>>('showOpenFilePicker'.toJS).toDart;
      return ComputerFile(chosen.toDart.first);
    } catch (e) {
      if ('$e'.contains('AbortError')) return null;
      rethrow;
    }
  }

  static final _change = {'mode': 'readwrite'}.jsify()! as JSObject;

  /// Whether the page may change the file. It may have to ask, which a browser allows only right after a tap.
  Future<bool> mayChange() async {
    final h = _Handle(handle);
    if ((await h.queryPermission(_change).toDart).toDart == 'granted') return true;
    try {
      return (await h.requestPermission(_change).toDart).toDart == 'granted';
    } catch (_) {
      return false; // Too long after a tap.
    }
  }

  Future<Uint8List> read() async {
    final file = await handle.getFile().toDart;
    return (await file.arrayBuffer().toDart).toDart.asUint8List();
  }

  /// The browser writes beside the file and swaps it at the end, so a stop half way harms nothing.
  Future<void> write(Uint8List bytes) async {
    final out = await handle.createWritable().toDart;
    await out.write(bytes.toJS).toDart;
    await out.close().toDart;
  }

  Future<bool> isSame(ComputerFile other) async => (await handle.isSameEntry(other.handle).toDart).toDart;

  /// Files that the system hands to the installed app.
  static void onOpened(void Function(ComputerFile) handler) {
    if (!web.window.has('launchQueue')) return;
    web.window['launchQueue'].callMethod<JSAny?>(
      'setConsumer'.toJS,
      ((JSObject launch) {
        final files = (launch['files'] as JSArray<web.FileSystemFileHandle>?)?.toDart ?? const [];
        if (files.isNotEmpty) handler(ComputerFile(files.first));
      }).toJS,
    );
  }
}
