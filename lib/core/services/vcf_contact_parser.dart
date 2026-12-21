import 'dart:convert';

/// Offline RFC 6350 / vCard 3.0 & 4.0 parser for importing contacts (`.vcf`) into SMRT Ledger Parties
/// across iOS, Android, macOS, Windows, Linux, and Web with zero cloud dependency (§4 Phase 2).
class ParsedContact {
  final String name;
  final String primaryPhone;
  final String secondaryPhones;
  final String email;
  final String address;
  final String city;
  final String notes;

  const ParsedContact({
    required this.name,
    this.primaryPhone = '',
    this.secondaryPhones = '',
    this.email = '',
    this.address = '',
    this.city = '',
    this.notes = '',
  });
}

class VcfContactParser {
  static List<ParsedContact> parse(String vcfContent) {
    final lines = vcfContent.replaceAll('\r\n', '\n').replaceAll('\r', '\n').split('\n');
    final unfolded = <String>[];
    var softBreak = false;
    for (final line in lines) {
      if (softBreak) {
        unfolded.last = unfolded.last.substring(0, unfolded.last.length - 1) + line;
      } else if (unfolded.isNotEmpty && (line.startsWith(' ') || line.startsWith('\t'))) {
        unfolded.last += line.substring(1);
      } else {
        unfolded.add(line);
      }
      // vCard 2.1 (still written by many Android phones) continues such a line after a trailing "=".
      softBreak = line.endsWith('=') && _isQuotedPrintable(unfolded.last.split(':').first);
    }

    final normalized = unfolded.join('\n');
    final cards = normalized.split(RegExp(r'END:VCARD', caseSensitive: false));
    final result = <ParsedContact>[];

    for (final rawCard in cards) {
      if (!rawCard.toUpperCase().contains('BEGIN:VCARD')) continue;
      final lines = rawCard.split('\n');

      String fn = '';
      String nFallback = '';
      String org = '';
      final phones = <String>[];
      String email = '';
      String address = '';
      String city = '';
      String note = '';

      for (final rawLine in lines) {
        final line = rawLine.trim();
        final colonIdx = line.indexOf(':');
        if (colonIdx <= 0) continue;
        final keyPart = line.substring(0, colonIdx).toUpperCase();
        var raw = line.substring(colonIdx + 1).trim();
        if (_isQuotedPrintable(keyPart)) raw = _decodeQuotedPrintable(raw);
        final value = _unescape(raw);
        if (value.isEmpty) continue;

        // Apple writes "item1.TEL" for a number with its own label.
        final baseKey = keyPart.split(';').first.split('.').last;
        if (baseKey == 'FN') {
          fn = value;
        } else if (baseKey == 'N' && nFallback.isEmpty) {
          final parts = _fields(raw).where((p) => p.isNotEmpty).toList();
          if (parts.length >= 2) {
            nFallback = '${parts[1]} ${parts[0]}'.trim();
          } else if (parts.isNotEmpty) {
            nFallback = parts.first.trim();
          }
        } else if (baseKey == 'ORG') {
          org = _fields(raw).first;
        } else if (baseKey == 'TEL') {
          final clean = value.replaceAll(RegExp(r'[^0-9+]'), '');
          if (clean.isNotEmpty && !phones.contains(clean)) {
            phones.add(clean);
          }
        } else if (baseKey == 'EMAIL' && email.isEmpty) {
          email = value;
        } else if (baseKey == 'ADR' && address.isEmpty) {
          // ADR: POBox;Extended;Street;City;Region;Postal;Country
          final parts = _fields(raw);
          final street = parts.length > 2 ? parts[2] : '';
          city = parts.length > 3 ? parts[3] : '';
          final region = parts.length > 4 ? parts[4] : '';
          address = [street, city, region].where((s) => s.isNotEmpty).join(', ');
        } else if (baseKey == 'NOTE' && note.isEmpty) {
          note = value;
        }
      }

      final displayName = fn.isNotEmpty
          ? fn
          : (nFallback.isNotEmpty ? nFallback : org);
      if (displayName.isEmpty) continue;

      result.add(
        ParsedContact(
          name: displayName,
          primaryPhone: phones.isNotEmpty ? phones.first : '',
          secondaryPhones: phones.length > 1 ? phones.skip(1).join(', ') : '',
          email: email,
          address: address,
          city: city,
          notes: org.isNotEmpty && org != displayName
              ? [org, note].where((s) => s.isNotEmpty).join(' · ')
              : note,
        ),
      );
    }
    return result;
  }

  static bool _isQuotedPrintable(String key) => key.toUpperCase().contains('QUOTED-PRINTABLE');

  static String _decodeQuotedPrintable(String s) {
    final bytes = <int>[];
    for (var i = 0; i < s.length; i++) {
      final hex = s[i] == '=' && i + 3 <= s.length
          ? int.tryParse(s.substring(i + 1, i + 3), radix: 16)
          : null;
      if (hex == null) {
        bytes.addAll(utf8.encode(s[i]));
      } else {
        bytes.add(hex);
        i += 2;
      }
    }
    return utf8.decode(bytes, allowMalformed: true);
  }

  /// Splits at the semicolons that separate fields, not at escaped ones inside a field.
  static List<String> _fields(String raw) =>
      raw.split(RegExp(r'(?<!\\);')).map((f) => _unescape(f).trim()).toList();

  static String _unescape(String s) => s
      .replaceAll(r'\n', ' ')
      .replaceAll(r'\N', ' ')
      .replaceAll(r'\,', ',')
      .replaceAll(r'\;', ';')
      .replaceAll(r'\\', '\\');
}
