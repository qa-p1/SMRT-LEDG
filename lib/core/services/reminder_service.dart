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
    final upiLink = buildUpiDeepLink(business: business, partySummary: partySummary);
    final upiLine = business.upiId.isNotEmpty
        ? '\nUPI ID: ${business.upiId}${upiLink != null ? "\nPay via UPI: $upiLink" : ""}'
        : '';
    final phoneLine =
        business.phone.isNotEmpty ? '\nContact: ${business.phone}' : '';

    if (lang == ReminderLanguage.hindi) {
      if (partySummary.isReceivable) {
        return 'नमस्ते ${party.name} जी,\n\n'
            '${business.businessName} के खाते में $dateStr तक आपका $amountStr बकाया है।\n'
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
            'Aapka ${business.businessName} ke khate mein $dateStr tak $amountStr balance pending hai.\n'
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
          'Your outstanding balance as of $dateStr is $amountStr (To Collect).\n'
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
