import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import 'csv.dart';

/// Everything in a file, in formats any program can read, inside a ZIP with a password (§4 Phase 6).
/// It is the way out: whoever has it does not need this app any more.
abstract final class OpenExport {
  /// Never leaves the app: they protect the profiles, and are of no use anywhere else.
  static const _secret = {'pin_hash', 'pin_salt'};

  /// Pictures are files of their own, not a page of letters in a table.
  static const _pictures = {'data_base64', 'photo_base64', 'image_base64', 'logo_base64', 'signature_base64'};

  /// [tables]: the rows of every table. [readable]: tables meant for people, by file name.
  static Uint8List zip({
    required String business,
    required DateTime at,
    required Map<String, List<Map<String, Object?>>> tables,
    required Map<String, List<List<Object?>>> readable,
    required String password,
  }) {
    final out = Archive();
    void add(String name, List<int> bytes) => out.addFile(ArchiveFile.bytes(name, bytes));

    final clean = <String, List<Map<String, Object?>>>{};
    for (final MapEntry(key: table, value: rows) in tables.entries) {
      clean[table] = [
        for (final (i, r) in rows.indexed)
          {
            for (final MapEntry(key: column, :value) in r.entries)
              if (!_secret.contains(column))
                column: _pictures.contains(column) && value is String && value.isNotEmpty
                    ? _picture(value, 'pictures/${table}_${r['id'] ?? i + 1}_$column', r['file_name'] as String?, add)
                    : value,
          },
      ];
    }
    for (final MapEntry(key: name, value: rows) in readable.entries) {
      add('$name.csv', Csv.write(rows));
    }
    for (final MapEntry(key: table, value: rows) in clean.entries) {
      if (rows.isEmpty) continue;
      add('tables/$table.csv', Csv.write([rows.first.keys.toList(), for (final r in rows) r.values.toList()]));
    }
    add('all.json', utf8.encode(const JsonEncoder.withIndent(' ').convert({'business': business, 'exported_at': at.toIso8601String(), 'tables': clean})));
    add('READ ME.txt', utf8.encode(_readMe(business, at)));
    return Uint8List.fromList(ZipEncoder(password: password).encode(out));
  }

  static String _picture(String base64, String name, String? fileName, void Function(String, List<int>) add) {
    final Uint8List bytes;
    try {
      bytes = base64Decode(base64.split(',').last);
    } on FormatException {
      return base64;
    }
    final isPdf = bytes.length > 4 && bytes[0] == 0x25 && bytes[1] == 0x50;
    final isPng = bytes.length > 4 && bytes[0] == 0x89 && bytes[1] == 0x50;
    final own = RegExp(r'\.([a-zA-Z0-9]{2,5})$').firstMatch(fileName ?? '')?[1]?.toLowerCase();
    final path = '$name.${isPdf ? 'pdf' : (isPng ? 'png' : own ?? 'jpg')}';
    add(path, bytes);
    return path;
  }

  static String _readMe(String business, DateTime at) => '''
$business
Exported from SMRT Ledger on ${at.day}-${at.month}-${at.year}

Parties.csv, Entries.csv, Bills.csv, Items.csv and Accounts.csv open in Excel or any spreadsheet.
They hold what most people need. Amounts are in rupees.

The folder "tables" holds everything exactly as the app stores it, one file for each kind of record.
all.json holds the same in one file, for programmers.

In those tables
- a column that ends in _paise is an amount in paise: 12345 is 123.45 rupees
- a column that ends in _milli is a quantity in thousandths: 1500 is 1.5
- a column that ends in _bps is a rate in hundredths of a percent: 1800 is 18%
- vouchers are the entries, and journal_lines are the debit and credit lines of each
- deleted_at is set on what is in the Recycle Bin
- a column with a path such as pictures/... names a file in this ZIP

PINs of profiles are not in here.

The names of the files in this ZIP can be seen without the password. What is in them cannot.
''';
}
