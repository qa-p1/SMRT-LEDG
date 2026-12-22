/// Indian States & Union Territories with official 2-digit GST State Codes.
class IndianState {
  final String code;
  final String name;
  final String shortCode;
  /// True for Union Territories without legislature where UTGST applies instead of SGST.
  final bool usesUtgst;

  const IndianState(
    this.code,
    this.name,
    this.shortCode, {
    this.usesUtgst = false,
  });

  String get displayLabel => '$code - $name';
}

const List<IndianState> kIndianStates = [
  IndianState('01', 'Jammu and Kashmir', 'JK'),
  IndianState('02', 'Himachal Pradesh', 'HP'),
  IndianState('03', 'Punjab', 'PB'),
  IndianState('04', 'Chandigarh', 'CH', usesUtgst: true),
  IndianState('05', 'Uttarakhand', 'UK'),
  IndianState('06', 'Haryana', 'HR'),
  IndianState('07', 'Delhi', 'DL'),
  IndianState('08', 'Rajasthan', 'RJ'),
  IndianState('09', 'Uttar Pradesh', 'UP'),
  IndianState('10', 'Bihar', 'BR'),
  IndianState('11', 'Sikkim', 'SK'),
  IndianState('12', 'Arunachal Pradesh', 'AR'),
  IndianState('13', 'Nagaland', 'NL'),
  IndianState('14', 'Manipur', 'MN'),
  IndianState('15', 'Mizoram', 'MZ'),
  IndianState('16', 'Tripura', 'TR'),
  IndianState('17', 'Meghalaya', 'ML'),
  IndianState('18', 'Assam', 'AS'),
  IndianState('19', 'West Bengal', 'WB'),
  IndianState('20', 'Jharkhand', 'JH'),
  IndianState('21', 'Odisha', 'OD'),
  IndianState('22', 'Chhattisgarh', 'CG'),
  IndianState('23', 'Madhya Pradesh', 'MP'),
  IndianState('24', 'Gujarat', 'GJ'),
  IndianState(
    '26',
    'Dadra and Nagar Haveli and Daman and Diu',
    'DN',
    usesUtgst: true,
  ),
  IndianState('27', 'Maharashtra', 'MH'),
  IndianState('29', 'Karnataka', 'KA'),
  IndianState('30', 'Goa', 'GA'),
  IndianState('31', 'Lakshadweep', 'LD', usesUtgst: true),
  IndianState('32', 'Kerala', 'KL'),
  IndianState('33', 'Tamil Nadu', 'TN'),
  IndianState('34', 'Puducherry', 'PY'),
  IndianState('35', 'Andaman and Nicobar Islands', 'AN', usesUtgst: true),
  IndianState('36', 'Telangana', 'TS'),
  IndianState('37', 'Andhra Pradesh', 'AP'),
  IndianState('38', 'Ladakh', 'LA', usesUtgst: true),
];

IndianState? findIndianStateByCode(String? code) {
  if (code == null || code.isEmpty) return null;
  final normalized = code.padLeft(2, '0');
  for (final state in kIndianStates) {
    if (state.code == normalized) return state;
  }
  return null;
}

/// Validates a 15-character Indian GSTIN (format: 22AAAAA0000A1Z5).
class GstinValidator {
  static final RegExp _gstinRegex = RegExp(
    r'^[0-3][0-9][A-Z]{5}[0-9]{4}[A-Z][1-9A-Z]Z[0-9A-Z]$',
  );

  static bool isValid(String input) {
    final clean = input.trim().toUpperCase();
    if (clean.isEmpty) return true;
    if (!_gstinRegex.hasMatch(clean)) return false;
    final stateCode = clean.substring(0, 2);
    return findIndianStateByCode(stateCode) != null;
  }

  /// Whether the last character fits the 14 before it, which a mistyped number does not.
  static bool checkDigitFits(String input) {
    const signs = '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ';
    final clean = input.trim().toUpperCase();
    if (clean.length != 15 || !_gstinRegex.hasMatch(clean)) return false;
    var sum = 0;
    for (var i = 0; i < 14; i++) {
      final n = signs.indexOf(clean[i]) * (i.isEven ? 1 : 2);
      sum += n ~/ 36 + n % 36;
    }
    return signs[(36 - sum % 36) % 36] == clean[14];
  }

  static String? extractStateCode(String input) {
    final clean = input.trim().toUpperCase();
    if (clean.length >= 2) {
      final code = clean.substring(0, 2);
      if (findIndianStateByCode(code) != null) return code;
    }
    return null;
  }

  static String? extractPan(String input) {
    final clean = input.trim().toUpperCase();
    if (clean.length >= 12) {
      return clean.substring(2, 12);
    }
    return null;
  }
}
