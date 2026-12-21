import '../models/business_profile.dart';
import '../models/party.dart';
import '../utils/date_helpers.dart';
import '../utils/indian_currency.dart';

class ReminderService {
  static String buildReminderMessage({
    required BusinessProfile business,
    required PartySummary partySummary,
    bool hinglish = false,
  }) {
    final party = partySummary.party;
    final amountStr = IndianCurrency.format(
      partySummary.netBalance.abs(),
      symbol: business.currencySymbol,
      indianGrouping: business.indianNumbering,
    );
    final dateStr = DateHelpers.shortDate.format(DateTime.now());
    final upiLine = business.upiId.isNotEmpty
        ? '\nUPI ID: ${business.upiId}'
        : '';
    final phoneLine = business.phone.isNotEmpty
        ? '\nContact: ${business.phone}'
        : '';

    if (hinglish) {
      if (partySummary.isReceivable) {
        return 'Namaste ${party.name} ji,\n\n'
            'Aapka ${business.businessName} ke khate mein $dateStr tak $amountStr balance pending hai.\n'
            'Kripya jald payment kar dein.$upiLine$phoneLine\n\n'
            'Dhanyavaad,\n${business.businessName}';
      } else {
        return 'Namaste ${party.name} ji,\n\n'
            '${business.businessName} ke khate mein $dateStr tak aapka $amountStr credit balance hai.$phoneLine\n\n'
            'Dhanyavaad,\n${business.businessName}';
      }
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
