import 'dart:typed_data';

import 'backup_store.dart';

/// A browser gives a page too little room for copies. There the file is downloaded after changes.
const bool supported = false;

Future<void> add(String key, Uint8List encrypted, {required String why, required DateTime at}) async {}
Future<List<BackupFile>> list(String? key) async => const [];
Future<Uint8List> read(BackupFile b) async => throw UnsupportedError('No backups in the browser.');
Future<void> delete(BackupFile b) async {}
