import 'dart:convert';
import 'dart:typed_data';

import 'xlsx.dart';

/// Reading and writing CSV files.
class Csv {
  /// One cell. A text that a spreadsheet would run as a formula ("=HYPERLINK(…)", typed by somebody as
  /// a name) gets a ' in front, so it stays text.
  static String cell(Object? value) {
    var s = '${value ?? ''}';
    if (s.isNotEmpty && '=+-@\t\r'.contains(s[0]) && num.tryParse(s) == null) s = "'$s";
    return s.contains(RegExp('[,"\n\r;]')) ? '"${s.replaceAll('"', '""')}"' : s;
  }

  static Uint8List write(List<List<Object?>> rows) => Uint8List.fromList([
        // Excel only reads the file as UTF-8, and shows ₹ and Hindi right, with this mark.
        0xEF, 0xBB, 0xBF,
        ...utf8.encode(rows.map((r) => r.map(cell).join(',')).join('\r\n')),
      ]);

  static List<List<String>> read(Uint8List bytes) {
    final hasMark = bytes.length > 2 && bytes[0] == 0xEF && bytes[1] == 0xBB && bytes[2] == 0xBF;
    var text = utf8.decode(hasMark ? bytes.sublist(3) : bytes, allowMalformed: true);
    if (text.contains('\uFFFD')) text = latin1.decode(bytes);
    final firstLine = text.split('\n').first;
    int count(String c) => c.allMatches(firstLine).length;
    final separator = [',', ';', '\t', '|'].reduce((a, b) => count(b) > count(a) ? b : a);

    final rows = <List<String>>[];
    var row = <String>[];
    final cell = StringBuffer();
    var quoted = false;
    void endCell() {
      row.add(cell.toString().trim());
      cell.clear();
    }

    void endRow() {
      endCell();
      if (row.any((c) => c.isNotEmpty)) rows.add(row);
      row = [];
    }

    for (var i = 0; i < text.length; i++) {
      final ch = text[i];
      if (quoted) {
        if (ch != '"') {
          cell.write(ch);
        } else if (i + 1 < text.length && text[i + 1] == '"') {
          cell.write('"');
          i++;
        } else {
          quoted = false;
        }
      } else if (ch == '"' && cell.toString().trim().isEmpty) {
        cell.clear();
        quoted = true;
      } else if (ch == separator) {
        endCell();
      } else if (ch == '\n') {
        endRow();
      } else if (ch != '\r') {
        cell.write(ch);
      }
    }
    endRow();
    return rows;
  }

  /// The rows of a CSV or Excel file, from its first sheet with anything on it.
  static List<List<String>> readAny(Uint8List bytes) {
    if (bytes.length > 1 && bytes[0] == 0x50 && bytes[1] == 0x4B) {
      final sheets = Xlsx.read(bytes).values.map((s) => [for (final r in s) if (r.any((c) => c.trim().isNotEmpty)) r]);
      return sheets.where((s) => s.isNotEmpty).firstOrNull ?? const [];
    }
    if (bytes.length > 3 && bytes[0] == 0xD0 && bytes[1] == 0xCF) {
      throw const FormatException('This is an old Excel file (.xls). Open it in Excel and save it as .xlsx or .csv.');
    }
    return read(bytes);
  }
}
