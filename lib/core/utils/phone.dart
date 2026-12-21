/// The digits of an Indian or international number, with the country code and without the trunk
/// prefix (the leading 0 people dial within India). A bare ten-digit number is taken as Indian.
String phoneDigits(String phone) {
  var digits = phone.replaceAll(RegExp(r'[^0-9]'), '');
  if (digits.startsWith('00')) {
    digits = digits.substring(2);
  } else if (digits.length == 11 && digits.startsWith('0')) {
    digits = digits.substring(1);
  }
  return digits.length == 10 ? '91$digits' : digits;
}

/// Two numbers are the same phone when their keys are equal. Empty when too short to tell.
String phoneKey(String phone) {
  final digits = phoneDigits(phone);
  return digits.length < 7 ? '' : digits;
}

/// The keys of every number in a comma-separated list.
Set<String> phoneKeys(String phones) =>
    phones.split(RegExp(r'[,;/]')).map(phoneKey).where((k) => k.isNotEmpty).toSet();
