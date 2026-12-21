import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

import '../models/money.dart';

/// Writes and reads simple Excel files (.xlsx): tables of text, numbers and dates, without formulas.
class Xlsx {
  /// [sheets]: the name of each sheet and its rows, the first of which is the header. A cell can be a
  /// [String], [num], [Money] (in rupees), [DateTime] or null.
  static Uint8List write(Map<String, List<List<Object?>>> sheets) {
    final files = Archive();
    void add(String name, String content) {
      final bytes = utf8.encode('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n$content');
      files.addFile(ArchiveFile.bytes(name, bytes));
    }

    final names = _sheetNames(sheets.keys);
    const main = 'http://schemas.openxmlformats.org/spreadsheetml/2006/main';
    const rel = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships';
    const pack = 'http://schemas.openxmlformats.org/package/2006';
    add(
      '[Content_Types].xml',
      '<Types xmlns="$pack/content-types">'
          '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
          '<Default Extension="xml" ContentType="application/xml"/>'
          '<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>'
          '<Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>'
          '${[for (var i = 1; i <= names.length; i++) '<Override PartName="/xl/worksheets/sheet$i.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>'].join()}'
          '</Types>',
    );
    add(
      '_rels/.rels',
      '<Relationships xmlns="$pack/relationships">'
          '<Relationship Id="rId1" Type="$rel/officeDocument" Target="xl/workbook.xml"/></Relationships>',
    );
    add(
      'xl/workbook.xml',
      '<workbook xmlns="$main" xmlns:r="$rel"><sheets>'
          '${[for (final (i, n) in names.indexed) '<sheet name="${_esc(n)}" sheetId="${i + 1}" r:id="rId${i + 1}"/>'].join()}'
          '</sheets></workbook>',
    );
    add(
      'xl/_rels/workbook.xml.rels',
      '<Relationships xmlns="$pack/relationships">'
          '${[for (var i = 1; i <= names.length; i++) '<Relationship Id="rId$i" Type="$rel/worksheet" Target="worksheets/sheet$i.xml"/>'].join()}'
          '<Relationship Id="rId${names.length + 1}" Type="$rel/styles" Target="styles.xml"/></Relationships>',
    );
    // Cell styles: 0 plain, 1 header, 2 money, 3 date.
    add(
      'xl/styles.xml',
      '<styleSheet xmlns="$main"><numFmts count="1"><numFmt numFmtId="164" formatCode="dd\\-mm\\-yyyy"/></numFmts>'
          '<fonts count="2"><font><sz val="11"/><name val="Calibri"/></font><font><b/><sz val="11"/><name val="Calibri"/></font></fonts>'
          '<fills count="2"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill></fills>'
          '<borders count="1"><border/></borders><cellStyleXfs count="1"><xf/></cellStyleXfs>'
          '<cellXfs count="4"><xf numFmtId="0" fontId="0"/><xf numFmtId="0" fontId="1" applyFont="1"/>'
          '<xf numFmtId="4" fontId="0" applyNumberFormat="1"/><xf numFmtId="164" fontId="0" applyNumberFormat="1"/></cellXfs></styleSheet>',
    );
    for (final (i, rows) in sheets.values.indexed) {
      final columns = rows.fold(0, (n, r) => r.length > n ? r.length : n);
      final widths = [
        for (var c = 0; c < columns; c++)
          rows.take(200).fold(8, (w, r) {
            final n = c < r.length ? '${r[c] is DateTime ? 'dd-mm-yyyy' : r[c] ?? ''}'.length : 0;
            return n > w ? n : w;
          }).clamp(8, 48),
      ];
      final body = StringBuffer();
      for (final (y, row) in rows.indexed) {
        body.write('<row r="${y + 1}">');
        for (final (x, value) in row.indexed) {
          body.write(_cell('${columnName(x)}${y + 1}', value, header: y == 0));
        }
        body.write('</row>');
      }
      add(
        'xl/worksheets/sheet${i + 1}.xml',
        '<worksheet xmlns="$main"><sheetViews><sheetView workbookViewId="0">'
            '<pane ySplit="1" topLeftCell="A2" activePane="bottomLeft" state="frozen"/></sheetView></sheetViews>'
            '${widths.isEmpty ? '' : '<cols>${[for (final (c, w) in widths.indexed) '<col min="${c + 1}" max="${c + 1}" width="${w + 2}" customWidth="1"/>'].join()}</cols>'}'
            '<sheetData>$body</sheetData></worksheet>',
      );
    }
    return ZipEncoder().encodeBytes(files);
  }

  static List<String> _sheetNames(Iterable<String> wanted) {
    final used = <String>{};
    return [
      for (final w in wanted)
        () {
          var base = w.replaceAll(RegExp(r'[\[\]:*?/\\]'), ' ').trim();
          if (base.isEmpty) base = 'Sheet';
          if (base.length > 28) base = base.substring(0, 28);
          var name = base;
          for (var n = 2; !used.add(name.toLowerCase()); n++) {
            name = '$base $n';
          }
          return name;
        }(),
    ];
  }

  static String columnName(int index) {
    var n = index + 1;
    var name = '';
    while (n > 0) {
      name = String.fromCharCode(65 + (n - 1) % 26) + name;
      n = (n - 1) ~/ 26;
    }
    return name;
  }

  static String _cell(String ref, Object? v, {required bool header}) => switch (v) {
        null || '' => '',
        final Money m => '<c r="$ref" s="2"><v>${m.toInputString()}</v></c>',
        final num n => '<c r="$ref"><v>$n</v></c>',
        final DateTime d => '<c r="$ref" s="3"><v>${_serial(d)}</v></c>',
        // Inline text is never read as a formula, so a name such as "=cmd" is harmless.
        _ => '<c r="$ref" t="inlineStr"${header ? ' s="1"' : ''}><is><t xml:space="preserve">${_esc('$v')}</t></is></c>',
      };

  static int _serial(DateTime d) =>
      DateTime.utc(d.year, d.month, d.day).difference(DateTime.utc(1899, 12, 30)).inDays;

  static String _esc(String s) => s
      .replaceAll(RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F]'), '')
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;');

  /// Reads the sheets of a file as text. Dates come out as `dd-MM-yyyy`, numbers as typed.
  /// Throws a [FormatException] when it is not a readable .xlsx file.
  static Map<String, List<List<String>>> read(Uint8List bytes) {
    try {
      final zip = ZipDecoder().decodeBytes(bytes);
      // A small file can be packed so that it unpacks to gigabytes.
      if (zip.files.fold(0, (t, f) => t + f.size) > 300 * 1024 * 1024) {
        throw const FormatException('This Excel file is too large.');
      }
      XmlDocument? part(String name) {
        final f = zip.findFile(name);
        return f == null ? null : XmlDocument.parse(utf8.decode(f.readBytes()!));
      }

      Iterable<XmlElement> all(XmlNode n, String tag) => n.descendantElements.where((e) => e.localName == tag);
      String? attr(XmlElement e, String name) =>
          e.attributes.where((a) => a.localName == name).firstOrNull?.value;

      final shared = [
        if (part('xl/sharedStrings.xml') case final doc?)
          for (final si in all(doc, 'si')) all(si, 't').map((t) => t.innerText).join(),
      ];
      final dateStyles = _dateStyles(part('xl/styles.xml'), all, attr);
      final targets = {
        for (final r in all(part('xl/_rels/workbook.xml.rels')!, 'Relationship'))
          attr(r, 'Id')!: attr(r, 'Target')!,
      };
      final out = <String, List<List<String>>>{};
      for (final sheet in all(part('xl/workbook.xml')!, 'sheet')) {
        // r:id, not sheetId.
        final id = sheet.attributes.firstWhere((a) => a.localName == 'id').value;
        final target = targets[id]!;
        final doc = part(target.startsWith('/') ? target.substring(1) : 'xl/$target');
        if (doc == null) continue;
        final rows = <List<String>>[];
        for (final row in all(doc, 'row')) {
          final at = int.tryParse(attr(row, 'r') ?? '') ?? rows.length + 1;
          if (at > 1000000) continue;
          while (rows.length < at - 1) {
            rows.add([]);
          }
          final cells = <String>[];
          for (final c in row.childElements.where((e) => e.localName == 'c')) {
            final ref = attr(c, 'r');
            final x = ref == null ? cells.length : _columnIndex(ref);
            if (x > 16384) continue;
            while (cells.length < x) {
              cells.add('');
            }
            cells.add(_value(c, attr(c, 't'), attr(c, 's'), shared, dateStyles, all));
          }
          rows.add(cells);
        }
        out[attr(sheet, 'name') ?? 'Sheet ${out.length + 1}'] = rows;
      }
      if (out.isEmpty) throw const FormatException('No sheets');
      return out;
    } on FormatException {
      rethrow;
    } catch (_) {
      throw const FormatException('This is not a readable Excel (.xlsx) file.');
    }
  }

  static int _columnIndex(String ref) {
    var n = 0;
    for (final c in ref.codeUnits) {
      if (c < 65 || c > 90) break;
      n = n * 26 + c - 64;
    }
    return n - 1;
  }

  static Set<int> _dateStyles(
    XmlDocument? styles,
    Iterable<XmlElement> Function(XmlNode, String) all,
    String? Function(XmlElement, String) attr,
  ) {
    if (styles == null) return const {};
    final custom = {
      for (final f in all(styles, 'numFmt')) attr(f, 'numFmtId'): attr(f, 'formatCode') ?? '',
    };
    final cellXfs = all(styles, 'cellXfs').firstOrNull;
    if (cellXfs == null) return const {};
    bool isDate(String? id) {
      final n = int.tryParse(id ?? '') ?? 0;
      if (n >= 14 && n <= 22) return true;
      final code = (custom[id] ?? '').replaceAll(RegExp(r'"[^"]*"|\[[^\]]*\]|\\.'), '').toLowerCase();
      return code.contains('y') || (code.contains('d') && code.contains('m'));
    }

    return {
      for (final (i, xf) in cellXfs.childElements.indexed)
        if (isDate(attr(xf, 'numFmtId'))) i,
    };
  }

  static String _value(
    XmlElement c,
    String? type,
    String? style,
    List<String> shared,
    Set<int> dateStyles,
    Iterable<XmlElement> Function(XmlNode, String) all,
  ) {
    if (type == 'inlineStr') return all(c, 't').map((t) => t.innerText).join();
    final raw = all(c, 'v').firstOrNull?.innerText ?? '';
    if (type == 's') return shared[int.parse(raw)];
    if (type == 'b') return raw == '1' ? 'TRUE' : 'FALSE';
    if (type == 'str' || type == 'e') return raw;
    final n = double.tryParse(raw);
    if (n == null) return raw;
    if (dateStyles.contains(int.tryParse(style ?? ''))) {
      final d = DateTime.utc(1899, 12, 30).add(Duration(days: n.floor()));
      return '${'${d.day}'.padLeft(2, '0')}-${'${d.month}'.padLeft(2, '0')}-${d.year}';
    }
    // 1180.1000000000001 is how Excel stores 1180.10.
    if (n == n.roundToDouble() && n.abs() < 1e15) return n.toStringAsFixed(0);
    return double.parse(n.toStringAsPrecision(15)).toString();
  }
}
