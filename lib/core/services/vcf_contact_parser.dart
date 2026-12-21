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
    final normalized = vcfContent
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n')
        // Unfold RFC folded lines (CRLF + space/tab)
        .replaceAll(RegExp(r'\n[ \t]'), '');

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
        final value = _unescape(line.substring(colonIdx + 1).trim());
        if (value.isEmpty) continue;

        final baseKey = keyPart.split(';').first;
        if (baseKey == 'FN') {
          fn = value;
        } else if (baseKey == 'N' && nFallback.isEmpty) {
          final parts = value.split(';').where((p) => p.trim().isNotEmpty).toList();
          if (parts.length >= 2) {
            nFallback = '${parts[1]} ${parts[0]}'.trim();
          } else if (parts.isNotEmpty) {
            nFallback = parts.first.trim();
          }
        } else if (baseKey == 'ORG') {
          org = value.split(';').first.trim();
        } else if (baseKey == 'TEL') {
          final clean = value.replaceAll(RegExp(r'[^0-9+]'), '');
          if (clean.isNotEmpty && !phones.contains(clean)) {
            phones.add(clean);
          }
        } else if (baseKey == 'EMAIL' && email.isEmpty) {
          email = value;
        } else if (baseKey == 'ADR' && address.isEmpty) {
          // ADR: POBox;Extended;Street;City;Region;Postal;Country
          final parts = value.split(';');
          final street = parts.length > 2 ? parts[2].trim() : '';
          city = parts.length > 3 ? parts[3].trim() : '';
          final region = parts.length > 4 ? parts[4].trim() : '';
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

  static String _unescape(String s) => s
      .replaceAll(r'\n', ' ')
      .replaceAll(r'\N', ' ')
      .replaceAll(r'\,', ',')
      .replaceAll(r'\;', ';')
      .replaceAll(r'\\', '\\');
}
