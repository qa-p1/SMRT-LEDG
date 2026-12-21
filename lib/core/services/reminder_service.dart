import '../models/business_profile.dart';
import '../models/party.dart';
import '../utils/date_helpers.dart';

enum ReminderLanguage {
  english('English'),
  hindi('हिन्दी'),
  hinglish('Hinglish');

  final String label;
  const ReminderLanguage(this.label);
}

class ReminderService {
  /// Builds an offline NPCI UPI deep link (`upi://pay?pa=...&pn=...&am=...&tn=...`).
  static String? buildUpiDeepLink({
    required BusinessProfile business,
    required PartySummary partySummary,
  }) {
    final vpa = business.upiId.trim();
    if (vpa.isEmpty || !partySummary.isReceivable) return null;
    final amountStr = partySummary.netBalance.abs().toInputString();
    final pn = Uri.encodeComponent(business.businessName);
    final tn = Uri.encodeComponent(
      'Ledger payment from ${partySummary.party.name}',
    );
    return 'upi://pay?pa=${Uri.encodeComponent(vpa)}&pn=$pn&am=$amountStr&cu=INR&tn=$tn';
  }

  /// Normalizes an Indian or international phone number for `wa.me/<digits>` intent.
  static String normalizePhoneForWhatsApp(String phone) {
    final digits = phone.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.isEmpty) return '';
    if (digits.length == 10) return '91$digits';
    return digits;
  }

  /// Offline WhatsApp share intent URI (`https://wa.me/<phone>?text=...`).
  static Uri buildWhatsAppUri({
    required String phone,
    required String message,
  }) {
    final normalized = normalizePhoneForWhatsApp(phone);
    final encoded = Uri.encodeComponent(message);
    if (normalized.isEmpty) {
      return Uri.parse('https://wa.me/?text=$encoded');
    }
    return Uri.parse('https://wa.me/$normalized?text=$encoded');
  }

  /// Offline SMS intent URI (`sms:<phone>?body=...`).
  static Uri buildSmsUri({
    required String phone,
    required String message,
  }) {
    final cleanPhone = phone.replaceAll(RegExp(r'[^0-9+]'), '');
    return Uri(
      scheme: 'sms',
      path: cleanPhone,
      queryParameters: {'body': message},
    );
  }

  /// Offline Email intent URI (`mailto:<email>?subject=...&body=...`).
  static Uri buildMailtoUri({
    required String email,
    required String subject,
    required String message,
  }) {
    return Uri(
      scheme: 'mailto',
      path: email.trim(),
      queryParameters: {
        'subject': subject,
        'body': message,
      },
    );
  }

  /// Renders a custom template with placeholders `{name}`, `{balance}`, `{due_date}`, `{upi_link}`, `{business}`.
  static String renderCustomTemplate({
    required String template,
    required BusinessProfile business,
    required PartySummary partySummary,
  }) {
    final amountStr = partySummary.netBalance.abs().format(
          symbol: business.currencySymbol,
          indianGrouping: business.indianNumbering,
        );
    final dueStr = partySummary.oldestUnpaidDueDate != null
        ? DateHelpers.shortDate.format(partySummary.oldestUnpaidDueDate!)
        : DateHelpers.shortDate.format(DateTime.now());
    final upiLink =
        buildUpiDeepLink(business: business, partySummary: partySummary) ??
            business.upiId;
    return template
        .replaceAll('{name}', partySummary.party.name)
        .replaceAll('{balance}', amountStr)
        .replaceAll('{due_date}', dueStr)
        .replaceAll('{upi_link}', upiLink)
        .replaceAll('{business}', business.businessName);
  }

  static String buildReminderMessage({
    required BusinessProfile business,
    required PartySummary partySummary,
    ReminderLanguage language = ReminderLanguage.english,
    bool hinglish = false,
  }) {
    final lang = hinglish ? ReminderLanguage.hinglish : language;
    final party = partySummary.party;
    final amountStr = partySummary.netBalance.abs().format(
          symbol: business.currencySymbol,
          indianGrouping: business.indianNumbering,
        );
    final dateStr = DateHelpers.shortDate.format(DateTime.now());
    final dueDate = partySummary.oldestUnpaidDueDate;
    final dueSuffixEn = dueDate != null
        ? ' (Due ${partySummary.hasOverdue ? 'since' : 'on'} ${DateHelpers.shortDate.format(dueDate)})'
        : '';
    final dueSuffixHi = dueDate != null
        ? ' (देय तिथि: ${DateHelpers.shortDate.format(dueDate)})'
        : '';
    final dueSuffixHing = dueDate != null
        ? ' (Due date: ${DateHelpers.shortDate.format(dueDate)})'
        : '';

    final upiLink = buildUpiDeepLink(business: business, partySummary: partySummary);
    final upiLine = business.upiId.isNotEmpty
        ? '\nUPI ID: ${business.upiId}${upiLink != null ? "\nPay via UPI: $upiLink" : ""}'
        : '';
    final phoneLine =
        business.phone.isNotEmpty ? '\nContact: ${business.phone}' : '';

    if (lang == ReminderLanguage.hindi) {
      if (partySummary.isReceivable) {
        return 'नमस्ते ${party.name} जी,\n\n'
            '${business.businessName} के खाते में $dateStr तक आपका $amountStr बकाया है$dueSuffixHi।\n'
            'कृपया शीघ्र भुगतान करें।$upiLine$phoneLine\n\n'
            'धन्यवाद,\n${business.businessName}';
      }
      return 'नमस्ते ${party.name} जी,\n\n'
          '${business.businessName} के खाते में $dateStr तक आपका $amountStr क्रेडिट शेष है।$phoneLine\n\n'
          'धन्यवाद,\n${business.businessName}';
    }

    if (lang == ReminderLanguage.hinglish) {
      if (partySummary.isReceivable) {
        return 'Namaste ${party.name} ji,\n\n'
            'Aapka ${business.businessName} ke khate mein $dateStr tak $amountStr balance pending hai$dueSuffixHing.\n'
            'Kripya jald payment kar dein.$upiLine$phoneLine\n\n'
            'Dhanyavaad,\n${business.businessName}';
      }
      return 'Namaste ${party.name} ji,\n\n'
          '${business.businessName} ke khate mein $dateStr tak aapka $amountStr credit balance hai.$phoneLine\n\n'
          'Dhanyavaad,\n${business.businessName}';
    }

    if (partySummary.isReceivable) {
      return 'Dear ${party.name},\n\n'
          'Friendly payment reminder from ${business.businessName}.\n'
          'Your outstanding balance as of $dateStr is $amountStr$dueSuffixEn.\n'
          'Kindly settle at your earliest convenience.$upiLine$phoneLine\n\n'
          'Thank you,\n${business.businessName}';
    } else if (partySummary.isPayable) {
      return 'Dear ${party.name},\n\n'
          'Account balance update from ${business.businessName} as of $dateStr:\n'
          'Current payable balance in your favour: $amountStr.$phoneLine\n\n'
          'Regards,\n${business.businessName}';
    }

    return 'Dear ${party.name},\n\n'
        'Your ledger account with ${business.businessName} is fully settled (${business.currencySymbol}0.00) as of $dateStr.\n\n'
        'Thank you for your business!';
  }
}
