import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../services/vcf_contact_parser.dart';

/// The phone's own contact picker. The app sees only the contacts that are chosen, so it needs no
/// permission to read the address book.
class PhoneContacts {
  static const _channel = MethodChannel('com.smrtledger/phone_tools');

  static bool get supported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.android);

  /// Null when the picker was closed without choosing. iPhone allows several at once, Android one.
  static Future<List<ParsedContact>?> pick() async {
    final chosen = await _channel.invokeListMethod<Map<Object?, Object?>>('pickContacts');
    return chosen?.map(_contact).where((c) => c.name.isNotEmpty).toList();
  }

  static ParsedContact _contact(Map<Object?, Object?> m) {
    String text(String key) => (m[key] as String? ?? '').trim();
    final phones = [
      for (final p in (m['phones'] as List? ?? const []))
        '$p'.replaceAll(RegExp(r'[^0-9+]'), ''),
    ]..removeWhere((p) => p.isEmpty);
    final person = text('name');
    final organization = text('organization');
    return ParsedContact(
      name: person.isNotEmpty ? person : organization,
      primaryPhone: phones.firstOrNull ?? '',
      secondaryPhones: phones.skip(1).toSet().join(', '),
      email: text('email'),
      address: text('address'),
      city: text('city'),
      notes: person.isNotEmpty ? organization : '',
    );
  }
}
