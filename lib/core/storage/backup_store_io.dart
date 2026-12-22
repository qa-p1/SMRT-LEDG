import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../constants/accounting_constants.dart';
import 'backup_store.dart';
import 'vault_file_store_io.dart' show atomicWriteFile;

const bool supported = true;

// One folder per ledger file: `SMRT_Backups/<file id>/<UTC time>_<why>.smrtledg`.

Future<Directory> _root() async => Directory(p.join((await getApplicationSupportDirectory()).path, 'SMRT_Backups'));

String _two(int n) => n.toString().padLeft(2, '0');

Future<void> add(String key, Uint8List encrypted, {required String why, required DateTime at}) async {
  final dir = Directory(p.join((await _root()).path, key));
  await dir.create(recursive: true);
  final t = at.toUtc();
  final stamp = '${t.year}${_two(t.month)}${_two(t.day)}T${_two(t.hour)}${_two(t.minute)}${_two(t.second)}'
      '${t.millisecond.toString().padLeft(3, '0')}';
  await atomicWriteFile(p.join(dir.path, '${stamp}_$why.$kVaultFileExtension'), encrypted);
}

final _name = RegExp(r'^(\d{4})(\d\d)(\d\d)T(\d\d)(\d\d)(\d\d)(\d{3})_([a-z]+)\.' '$kVaultFileExtension' r'$');

Future<List<BackupFile>> list(String? key) async {
  final root = await _root();
  if (!await root.exists()) return const [];
  final dirs = key != null
      ? [Directory(p.join(root.path, key))]
      : root.listSync().whereType<Directory>().toList();
  final out = <BackupFile>[];
  for (final d in dirs) {
    if (!await d.exists()) continue;
    for (final f in d.listSync().whereType<File>()) {
      final m = _name.firstMatch(p.basename(f.path));
      if (m == null) continue;
      int n(int i) => int.parse(m[i]!);
      out.add(BackupFile(
        key: p.basename(d.path),
        name: m[0]!,
        at: DateTime.utc(n(1), n(2), n(3), n(4), n(5), n(6), n(7)).toLocal(),
        sizeBytes: await f.length(),
        why: m[8]!,
      ));
    }
  }
  return out..sort((a, b) => b.at.compareTo(a.at));
}

Future<File> _file(BackupFile b) async => File(p.join((await _root()).path, b.key, b.name));

Future<Uint8List> read(BackupFile b) async => (await _file(b)).readAsBytes();

Future<void> delete(BackupFile b) async {
  final f = await _file(b);
  if (await f.exists()) await f.delete();
  if (await f.parent.exists() && await f.parent.list().isEmpty) await f.parent.delete();
}
