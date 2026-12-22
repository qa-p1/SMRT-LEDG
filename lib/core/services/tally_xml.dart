import 'dart:convert';
import 'dart:typed_data';

import 'package:xml/xml.dart';

import '../constants/accounting_constants.dart';
import '../constants/indian_states.dart';
import '../models/import_data.dart';
import '../models/item.dart';
import '../models/money.dart';
import 'item_import.dart';
import 'table_import.dart';

/// Where a ledger of Tally belongs, from the group it is in.
enum _Place { customer, supplier, cash, bank, stock, assets, liabilities, equity, income, expenses }

/// Reads what TallyPrime and Tally.ERP 9 export as XML: masters, vouchers, or both.
///
/// The layout is from Tally's own pages (help.tallysolutions.com/sample-xml and /xml-integration). In
/// Tally's files an amount below zero is on the debit side.
class TallyReader {
  static bool looksLikeTally(Uint8List bytes) =>
      decode(bytes.length > 4096 ? Uint8List.sublistView(bytes, 0, 4096) : bytes).toUpperCase().contains('<ENVELOPE');

  /// Tally writes UTF-16 or plain text, depending on its settings.
  static String decode(Uint8List b) {
    String utf16(int from, Endian e) {
      final d = ByteData.sublistView(b);
      return String.fromCharCodes([for (var i = from; i + 1 < b.length; i += 2) d.getUint16(i, e)]);
    }

    if (b.length > 1 && b[0] == 0xFF && b[1] == 0xFE) return utf16(2, Endian.little);
    if (b.length > 1 && b[0] == 0xFE && b[1] == 0xFF) return utf16(2, Endian.big);
    if (b.length > 3 && b[0] == 0x3C && b[1] == 0) return utf16(0, Endian.little);
    final mark = b.length > 2 && b[0] == 0xEF && b[1] == 0xBB && b[2] == 0xBF;
    final text = utf8.decode(mark ? Uint8List.sublistView(b, 3) : b, allowMalformed: true);
    return text.contains('\uFFFD') ? latin1.decode(b) : text;
  }

  /// Several files can be given: Tally exports masters and vouchers one after the other.
  static ImportData read(List<Uint8List> files) {
    final r = TallyReader._();
    for (final f in files) {
      r._collect(decode(f));
    }
    return r._make();
  }

  TallyReader._();

  final _groups = <String, ({String parent, bool? revenue, bool? debit})>{};
  final _types = <String, String>{};
  final _ledgers = <String, XmlElement>{};
  final _items = <String, XmlElement>{};
  final _vouchers = <XmlElement>[];

  void _collect(String text) {
    if (!text.toUpperCase().contains('<ENVELOPE')) throw const FormatException('This is not a file from Tally.');
    // Tally writes characters that XML does not allow, such as &#4; before "Not Applicable".
    final clean = text
        .replaceAllMapped(RegExp('&#(x?)([0-9a-fA-F]+);'), (m) {
          final code = int.tryParse(m[2]!, radix: m[1]!.isEmpty ? 10 : 16) ?? 0;
          return code < 32 && code != 9 && code != 10 && code != 13 ? '' : m[0]!;
        })
        .replaceAll(RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F]'), '')
        .replaceAll(RegExp(r'&(?!(#x?[0-9a-fA-F]+|[a-zA-Z]+);)'), '&amp;');
    // One message at a time, so that a year of vouchers does not have to fit in memory as a tree.
    var found = false;
    for (final m in RegExp('<TALLYMESSAGE[^>]*>(.*?)</TALLYMESSAGE>', dotAll: true, caseSensitive: false).allMatches(clean)) {
      found = true;
      final XmlDocumentFragment part;
      try {
        part = XmlDocumentFragment.parse(m[1]!);
      } on XmlException {
        throw const FormatException('This Tally file is damaged. Export it again.');
      }
      for (final e in part.childElements) {
        final name = _nameOf(e);
        switch (e.localName.toUpperCase()) {
          case 'GROUP':
            _groups[name.toLowerCase()] = (parent: _text(e, 'PARENT'), revenue: _flag(e, 'ISREVENUE'), debit: _flag(e, 'ISDEEMEDPOSITIVE'));
          case 'VOUCHERTYPE':
            _types[name.toLowerCase()] = _text(e, 'PARENT');
          case 'LEDGER':
            if (name.isNotEmpty) _ledgers[name.toLowerCase()] = e;
          case 'STOCKITEM':
            if (name.isNotEmpty) _items[name.toLowerCase()] = e;
          case 'VOUCHER':
            _vouchers.add(e);
        }
      }
    }
    if (!found) {
      throw const FormatException('There is nothing to import in this Tally file. Export "All Masters" or "Day Book" as XML.');
    }
  }

  static Iterable<XmlElement> _all(XmlElement e, String tag) =>
      e.childElements.where((c) => c.localName.toUpperCase() == tag);

  static String _text(XmlElement e, String tag) => (_all(e, tag).firstOrNull?.innerText ?? '').trim();

  static bool? _flag(XmlElement e, String tag) => switch (_text(e, tag).toLowerCase()) { 'yes' => true, 'no' => false, _ => null };

  static String _nameOf(XmlElement e) {
    final attr = e.attributes.where((a) => a.localName.toUpperCase() == 'NAME').firstOrNull?.value.trim() ?? '';
    if (attr.isNotEmpty) return attr;
    final own = _text(e, 'NAME');
    if (own.isNotEmpty) return own;
    for (final list in [..._all(e, 'NAME.LIST'), for (final l in _all(e, 'LANGUAGENAME.LIST')) ..._all(l, 'NAME.LIST')]) {
      if (_text(list, 'NAME').isNotEmpty) return _text(list, 'NAME');
    }
    return '';
  }

  /// "-12250.00", or "$ 100.00 @ ₹ 83.00/$ = -₹ 8300.00" for a foreign currency: the last part counts.
  static Money _money(String raw) {
    final s = raw.split('=').last;
    final m = Money.tryParse(s.replaceAll(RegExp(r'[^0-9.]'), ''));
    return m == null ? Money.zero : (s.contains('-') ? -m : m);
  }

  /// " 25 nos" or "2 Box = 24 nos": the first number.
  static QtyMilli _quantity(String raw) {
    final n = RegExp(r'-?\d[\d,]*(\.\d+)?').firstMatch(raw)?[0]?.replaceAll(',', '');
    if (n == null) return QtyMilli.zero;
    // Tally keeps more decimals than the app.
    final d = double.parse(n);
    return QtyMilli((d * 1000).round());
  }

  static DateTime? _day(String s) {
    final m = RegExp(r'^(\d{4})(\d{2})(\d{2})$').firstMatch(s.trim());
    return m == null ? null : DateTime(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!));
  }

  static const _known = <String, (_Place, String)>{
    'sundry debtors': (_Place.customer, ''),
    'sundry creditors': (_Place.supplier, ''),
    'cash-in-hand': (_Place.cash, ''),
    'bank accounts': (_Place.bank, ''),
    'bank od a/c': (_Place.bank, ''),
    'bank occ a/c': (_Place.bank, ''),
    'stock-in-hand': (_Place.stock, 'Current Assets'),
    'current assets': (_Place.assets, 'Current Assets'),
    'deposits (asset)': (_Place.assets, 'Current Assets'),
    'loans & advances (asset)': (_Place.assets, 'Current Assets'),
    'fixed assets': (_Place.assets, 'Fixed Assets'),
    'investments': (_Place.assets, 'Investments'),
    'misc. expenses (asset)': (_Place.assets, 'Current Assets'),
    'branch / divisions': (_Place.liabilities, 'Branches'),
    'current liabilities': (_Place.liabilities, 'Current Liabilities'),
    'duties & taxes': (_Place.liabilities, 'Duties & Taxes'),
    'provisions': (_Place.liabilities, 'Current Liabilities'),
    'loans (liability)': (_Place.liabilities, 'Loans'),
    'secured loans': (_Place.liabilities, 'Loans'),
    'unsecured loans': (_Place.liabilities, 'Loans'),
    'suspense a/c': (_Place.liabilities, 'Suspense'),
    'capital account': (_Place.equity, 'Capital'),
    'reserves & surplus': (_Place.equity, 'Capital'),
    'retained earnings': (_Place.equity, 'Capital'),
    'sales accounts': (_Place.income, 'Direct Income'),
    'direct incomes': (_Place.income, 'Direct Income'),
    'income (direct)': (_Place.income, 'Direct Income'),
    'indirect incomes': (_Place.income, 'Indirect Income'),
    'income (indirect)': (_Place.income, 'Indirect Income'),
    'purchase accounts': (_Place.expenses, 'Direct Expenses'),
    'direct expenses': (_Place.expenses, 'Direct Expenses'),
    'expenses (direct)': (_Place.expenses, 'Direct Expenses'),
    'indirect expenses': (_Place.expenses, 'Indirect Expenses'),
    'expenses (indirect)': (_Place.expenses, 'Indirect Expenses'),
  };

  /// Follows the groups up to one that every company has.
  (_Place, String)? _placeOf(String group) {
    var g = group.toLowerCase();
    for (var i = 0; i < 30 && g.isNotEmpty; i++) {
      if (_known[g] case final place?) return place;
      final up = _groups[g];
      if (up == null) return null;
      final parent = up.parent.toLowerCase();
      if ((parent.isEmpty || parent.endsWith('primary')) && up.revenue != null) {
        final debit = up.debit ?? false;
        return up.revenue!
            ? (debit ? (_Place.expenses, 'Indirect Expenses') : (_Place.income, 'Indirect Income'))
            : (debit ? (_Place.assets, 'Current Assets') : (_Place.liabilities, 'Current Liabilities'));
      }
      g = parent;
    }
    return null;
  }

  static const _baseTypes = ['sales', 'purchase', 'payment', 'receipt', 'contra', 'journal', 'credit note', 'debit note'];

  /// "GST Sales" is a sale because its voucher type is under Sales. Null: orders, delivery notes,
  /// stock journals, payroll and memos, which post nothing the app could take over.
  String? _baseType(String raw) {
    var t = raw.toLowerCase().trim();
    for (var i = 0; i < 10; i++) {
      if (_baseTypes.contains(t)) return t;
      final up = _types[t]?.toLowerCase() ?? '';
      if (up.isEmpty || up == t) break;
      t = up;
    }
    if (t.contains(RegExp('order|note in|note out|delivery|receipt note|rejection|stock|physical|memo|reversing|attendance|material|job work'))) {
      return null;
    }
    return _baseTypes.where((b) => t.contains(b)).firstOrNull;
  }

  ImportData _make() {
    final parties = <ImportParty>[];
    final accounts = <ImportAccount>[];
    final problems = <String>[];
    final notes = <String>[];
    final hasStock = _items.values.any((e) => _quantity(_text(e, 'OPENINGBALANCE')).milli > 0);

    for (final e in _ledgers.values) {
      final name = _nameOf(e);
      final group = _text(e, 'PARENT');
      // Below zero is debit in Tally. Here above zero is.
      final opening = -_money(_text(e, 'OPENINGBALANCE'));
      if (name.toLowerCase() == 'profit & loss a/c') {
        accounts.add(ImportAccount(name, AccountGroup.equity, subGroup: 'Capital', opening: opening));
        continue;
      }
      final place = _placeOf(group);
      if (place == null) {
        problems.add('The ledger "$name" is in the group "$group", which is not in the file');
        continue;
      }
      switch (place.$1) {
        case _Place.customer || _Place.supplier:
          final gst = [
            _text(e, 'PARTYGSTIN'),
            _text(e, 'GSTREGISTRATIONNUMBER'),
            for (final d in _all(e, 'LEDGSTREGDETAILS.LIST')) _text(d, 'GSTIN'),
          ].map((s) => s.toUpperCase()).where((s) => s.isNotEmpty && GstinValidator.isValid(s)).lastOrNull;
          final mailing = _all(e, 'LEDMAILINGDETAILS.LIST').lastOrNull;
          String either(List<String> tags) => [
                for (final from in [?mailing, e])
                  for (final t in tags) _text(from, t),
              ].firstWhere((s) => s.isNotEmpty, orElse: () => '');
          parties.add(ImportParty(
            name,
            type: place.$1 == _Place.customer ? PartyType.customer : PartyType.supplier,
            phone: TableImport.cleanPhone(either(const ['LEDGERMOBILE', 'LEDGERPHONE'])),
            email: _text(e, 'EMAIL'),
            gstin: gst ?? '',
            address: [
              for (final from in [mailing ?? e])
                for (final l in _all(from, 'ADDRESS.LIST')) for (final a in _all(l, 'ADDRESS')) a.innerText.trim(),
            ].where((s) => s.isNotEmpty).join(', '),
            stateCode: gst?.substring(0, 2) ?? TableImport.stateCode(either(const ['STATE', 'LEDSTATENAME', 'PRIORSTATENAME'])),
            opening: opening,
          ));
        case _Place.cash || _Place.bank:
          accounts.add(ImportAccount(
            name,
            AccountGroup.assets,
            subGroup: 'Cash & Bank',
            moneyKind: place.$1 == _Place.cash ? AccountType.cash : AccountType.bank,
            opening: opening,
          ));
        case _Place.stock:
          // The value of the items is the stock. Both together would count it twice.
          if (hasStock && !opening.isZero) notes.add('The opening value of "$name" is left out, because the items bring their own.');
          accounts.add(ImportAccount(name, AccountGroup.assets, subGroup: place.$2, opening: hasStock ? Money.zero : opening));
        case _Place.assets || _Place.liabilities || _Place.equity || _Place.income || _Place.expenses:
          accounts.add(ImportAccount(name, AccountGroup.values.byName(place.$1.name), subGroup: place.$2, opening: opening));
      }
    }

    final items = [for (final e in _items.values) _itemOf(e)];
    final entries = <ImportEntry>[];
    final leftOut = <String, int>{};
    void leave(String why) => leftOut[why] = (leftOut[why] ?? 0) + 1;
    for (final e in _vouchers) {
      final attrType = e.attributes.where((a) => a.localName.toUpperCase() == 'VCHTYPE').firstOrNull?.value ?? '';
      final typeName = _text(e, 'VOUCHERTYPENAME').isEmpty ? attrType : _text(e, 'VOUCHERTYPENAME');
      final number = _text(e, 'VOUCHERNUMBER');
      final what = '$typeName${number.isEmpty ? '' : ' $number'}';
      if (_flag(e, 'ISCANCELLED') == true || _flag(e, 'ISDELETED') == true || _flag(e, 'ISOPTIONAL') == true) {
        leave('cancelled or optional');
        continue;
      }
      final base = _baseType(typeName);
      if (base == null) {
        leave(typeName);
        continue;
      }
      final date = _day(_text(e, 'DATE'));
      if (date == null) {
        problems.add('$what has no date');
        continue;
      }
      final voucher = _linesOf(e);
      if (voucher.lines.length < 2 || voucher.lines.fold(0, (t, l) => t + l.amount.paise) != 0) {
        problems.add('$what of ${date.day}-${date.month}-${date.year} does not add up to zero');
        continue;
      }
      entries.add(ImportEntry.withLines(
        date: date,
        type: switch (base) {
          'sales' => VoucherType.youGave,
          'purchase' => VoucherType.youGot,
          'payment' => VoucherType.cashOut,
          'receipt' => VoucherType.cashIn,
          'contra' => VoucherType.contra,
          'credit note' => VoucherType.creditNote,
          'debit note' => VoucherType.debitNote,
          _ => VoucherType.journal,
        },
        number: number.isEmpty ? _text(e, 'REFERENCE') : number,
        narration: ['$typeName${number.isEmpty ? '' : ' no. $number'}', _text(e, 'NARRATION')].where((s) => s.isNotEmpty).join(' · '),
        lines: voucher.lines,
        goods: voucher.goods,
      ));
    }
    for (final MapEntry(key: why, value: n) in leftOut.entries) {
      notes.add('$n × $why left out.');
    }
    if (leftOut.keys.any((k) => k.toLowerCase().contains(RegExp('stock|delivery|receipt note|rejection|physical')))) {
      notes.add('Delivery notes and stock journals are left out, so count the stock after the import.');
    }
    return ImportData(source: 'Tally', parties: parties, accounts: accounts, items: items, entries: entries, problems: problems, notes: notes);
  }

  ImportItem _itemOf(XmlElement e) {
    final unit = ItemImport.unitName(_text(e, 'BASEUNITS').contains('Not Applicable') ? '' : _text(e, 'BASEUNITS'));
    final q = _quantity(_text(e, 'OPENINGBALANCE'));
    final value = _money(_text(e, 'OPENINGVALUE')).abs();
    // The last of the dated GST details is the one in force.
    final gst = _all(e, 'GSTDETAILS.LIST').lastOrNull;
    final hsnDetails = _all(e, 'HSNDETAILS.LIST').lastOrNull;
    final hsn = [
      if (hsnDetails != null) _text(hsnDetails, 'HSNCODE'),
      if (gst != null) _text(gst, 'HSNCODE'),
      _text(e, 'HSNCODE'),
    ].firstWhere((s) => s.isNotEmpty, orElse: () => '');
    RateBps rate = RateBps.zero;
    if (gst != null) {
      for (final d in gst.descendantElements.where((d) => d.localName.toUpperCase() == 'RATEDETAILS.LIST')) {
        if (_text(d, 'GSTRATEDUTYHEAD').toLowerCase().contains(RegExp('integrated|igst'))) {
          rate = RateBps.tryParse(_text(d, 'GSTRATE')) ?? rate;
        }
      }
    }
    final perUnit = q.milli > 0 && value.isPositive
        ? Money.paise((BigInt.from(value.paise) * BigInt.from(1000) ~/ BigInt.from(q.milli)).toInt())
        : Money.zero;
    final category = _text(e, 'PARENT');
    return ImportItem(
      Item(
        name: _nameOf(e),
        unit: unit,
        hsn: hsn.replaceAll(RegExp(r'\s'), ''),
        isService: hsn.startsWith('99'),
        category: category.toLowerCase().endsWith('primary') ? '' : category,
        purchasePrice: perUnit,
        gstRate: rate,
      ),
      stock: q.milli > 0 ? q : null,
      stockValue: value.isPositive ? value : null,
    );
  }

  ({List<ImportLine> lines, List<ImportGoods> goods}) _linesOf(XmlElement voucher) {
    final lines = <ImportLine>[];
    final goods = <ImportGoods>[];
    void line(XmlElement from) {
      final name = _text(from, 'LEDGERNAME');
      final amount = -_money(_text(from, 'AMOUNT'));
      if (name.isNotEmpty && !amount.isZero) lines.add(ImportLine(name, amount));
    }

    void item(XmlElement from) {
      final name = _text(from, 'STOCKITEMNAME');
      final q = _quantity(_text(from, 'ACTUALQTY').isEmpty ? _text(from, 'BILLEDQTY') : _text(from, 'ACTUALQTY'));
      if (name.isEmpty || q.milli == 0) return;
      final comesIn = _flag(from, 'ISDEEMEDPOSITIVE') ?? _money(_text(from, 'AMOUNT')).isNegative;
      goods.add(ImportGoods(name, QtyMilli(comesIn ? q.milli.abs() : -q.milli.abs()), cost: comesIn ? _money(_text(from, 'AMOUNT')).abs() : null));
    }

    int left() => lines.fold(0, (t, l) => t + l.amount.paise);
    for (final e in voucher.childElements) {
      final tag = e.localName.toUpperCase();
      if (tag == 'ALLLEDGERENTRIES.LIST' || tag == 'LEDGERENTRIES.LIST') {
        line(e);
        _all(e, 'INVENTORYALLOCATIONS.LIST').forEach(item);
      }
    }
    final stock = [for (final e in voucher.childElements) if (const {'ALLINVENTORYENTRIES.LIST', 'INVENTORYENTRIES.LIST'}.contains(e.localName.toUpperCase())) e];
    for (final e in stock) {
      item(e);
      // On an invoice, sales and purchase accounts stand under the goods.
      if (left() != 0) _all(e, 'ACCOUNTINGALLOCATIONS.LIST').forEach(line);
    }
    // The same account several times is one line.
    final merged = <String, Money>{};
    for (final l in lines) {
      merged[l.ledger] = (merged[l.ledger] ?? Money.zero) + l.amount;
    }
    return (lines: [for (final m in merged.entries) if (!m.value.isZero) ImportLine(m.key, m.value)], goods: goods);
  }
}

/// A ledger as Tally is told about it. [opening] is above zero on the debit side.
class TallyLedger {
  final String name;
  final String group;
  final Money opening;
  final String phone;
  final String email;
  final String gstin;
  final String address;
  final String state;
  const TallyLedger(
    this.name,
    this.group, {
    this.opening = Money.zero,
    this.phone = '',
    this.email = '',
    this.gstin = '',
    this.address = '',
    this.state = '',
  });
}

class TallyItem {
  final String name;
  final String unit;
  final QtyMilli quantity;
  final Money value;
  const TallyItem(this.name, this.unit, this.quantity, this.value);
}

class TallyVoucher {
  final DateTime date;

  /// One of the voucher types every Tally company has.
  final String type;
  final String number;
  final String narration;
  final String party;

  /// Above zero on the debit side.
  final List<ImportLine> lines;
  const TallyVoucher({
    required this.date,
    required this.type,
    required this.number,
    required this.lines,
    this.narration = '',
    this.party = '',
  });
}

/// Writes files for "Import" in Tally: one with the masters and one with the vouchers.
abstract final class TallyWriter {
  /// Groups and ledgers share their names in Tally, and these are taken.
  static final _taken = {...TallyReader._known.keys, 'primary', 'profit & loss a/c'};

  /// Gives every ledger a name that nothing else has.
  static String uniqueName(String wanted, Set<String> used) {
    final base = wanted.trim().isEmpty ? 'No name' : wanted.trim().replaceAll(RegExp(r'\s+'), ' ');
    var name = _taken.contains(base.toLowerCase()) ? '$base (ledger)' : base;
    for (var n = 2; !used.add(name.toLowerCase()); n++) {
      name = '$base ($n)';
    }
    return name;
  }

  static String _esc(String s) => s
      .replaceAll(RegExp(r'[\x00-\x1F]'), ' ')
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;');

  static String _amount(Money debitIsPlus) => _plain(-debitIsPlus);
  static String _plain(Money m) => '${m.isNegative ? '-' : ''}${m.paise.abs() ~/ 100}.${'${m.paise.abs() % 100}'.padLeft(2, '0')}';
  static String _day(DateTime d) => '${d.year}${'${d.month}'.padLeft(2, '0')}${'${d.day}'.padLeft(2, '0')}';
  static String _qty(QtyMilli q) => q.format().replaceAll(',', '');

  static Uint8List _envelope(String company, String report, Iterable<String> messages) {
    final b = StringBuffer('<?xml version="1.0" encoding="UTF-8"?>\n<ENVELOPE>\n<HEADER><TALLYREQUEST>Import Data</TALLYREQUEST></HEADER>\n')
      ..write('<BODY><IMPORTDATA><REQUESTDESC><REPORTNAME>$report</REPORTNAME></REQUESTDESC><REQUESTDATA>\n');
    for (final m in messages) {
      b.write('<TALLYMESSAGE xmlns:UDF="TallyUDF">$m</TALLYMESSAGE>\n');
    }
    b.write('</REQUESTDATA></IMPORTDATA></BODY>\n</ENVELOPE>\n');
    return Uint8List.fromList(utf8.encode(b.toString()));
  }

  static Uint8List masters(String company, List<TallyLedger> ledgers, List<TallyItem> items) => _envelope(company, 'All Masters', [
        for (final l in ledgers)
          '<LEDGER NAME="${_esc(l.name)}" ACTION="Create"><NAME>${_esc(l.name)}</NAME><PARENT>${_esc(l.group)}</PARENT>'
              '<ISBILLWISEON>No</ISBILLWISEON>'
              '${l.opening.isZero ? '' : '<OPENINGBALANCE>${_amount(l.opening)}</OPENINGBALANCE>'}'
              '${l.address.isEmpty ? '' : '<ADDRESS.LIST TYPE="String"><ADDRESS>${_esc(l.address)}</ADDRESS></ADDRESS.LIST>'}'
              '${l.state.isEmpty ? '' : '<COUNTRYNAME>India</COUNTRYNAME><LEDSTATENAME>${_esc(l.state)}</LEDSTATENAME>'}'
              '${l.phone.isEmpty ? '' : '<LEDGERMOBILE>${_esc(l.phone)}</LEDGERMOBILE>'}'
              '${l.email.isEmpty ? '' : '<EMAIL>${_esc(l.email)}</EMAIL>'}'
              '${l.gstin.isEmpty ? '' : '<GSTREGISTRATIONTYPE>Regular</GSTREGISTRATIONTYPE><PARTYGSTIN>${_esc(l.gstin)}</PARTYGSTIN>'}'
              '</LEDGER>',
        for (final u in {for (final i in items) i.unit})
          '<UNIT NAME="${_esc(u)}" ACTION="Create"><NAME>${_esc(u)}</NAME><ISSIMPLEUNIT>Yes</ISSIMPLEUNIT><ORIGINALNAME>${_esc(u)}</ORIGINALNAME><DECIMALPLACES>3</DECIMALPLACES></UNIT>',
        for (final i in items)
          '<STOCKITEM NAME="${_esc(i.name)}" ACTION="Create"><NAME>${_esc(i.name)}</NAME><BASEUNITS>${_esc(i.unit)}</BASEUNITS>'
              '${i.quantity.milli <= 0 ? '' : '<OPENINGBALANCE>${_qty(i.quantity)} ${_esc(i.unit)}</OPENINGBALANCE><OPENINGVALUE>${_amount(i.value)}</OPENINGVALUE>'}'
              '</STOCKITEM>',
      ]);

  static Uint8List vouchers(String company, List<TallyVoucher> all) => _envelope(company, 'Vouchers', [
        for (final v in all)
          '<VOUCHER VCHTYPE="${v.type}" ACTION="Create" OBJVIEW="Accounting Voucher View"><DATE>${_day(v.date)}</DATE>'
              '<EFFECTIVEDATE>${_day(v.date)}</EFFECTIVEDATE><NARRATION>${_esc(v.narration)}</NARRATION>'
              '<VOUCHERTYPENAME>${v.type}</VOUCHERTYPENAME><VOUCHERNUMBER>${_esc(v.number)}</VOUCHERNUMBER><REFERENCE>${_esc(v.number)}</REFERENCE>'
              '${v.party.isEmpty ? '' : '<PARTYLEDGERNAME>${_esc(v.party)}</PARTYLEDGERNAME>'}'
              '<PERSISTEDVIEW>Accounting Voucher View</PERSISTEDVIEW><ISINVOICE>No</ISINVOICE>'
              '${[
            for (final l in v.lines)
              '<ALLLEDGERENTRIES.LIST><LEDGERNAME>${_esc(l.ledger)}</LEDGERNAME>'
                  '<ISDEEMEDPOSITIVE>${l.amount.isPositive ? 'Yes' : 'No'}</ISDEEMEDPOSITIVE><AMOUNT>${_amount(l.amount)}</AMOUNT></ALLLEDGERENTRIES.LIST>',
          ].join()}</VOUCHER>',
      ]);
}
