import 'dart:convert';

import '../constants/accounting_constants.dart';
import 'money.dart';
import 'report_table.dart';

/// What a report is made of. Each has its own fields.
enum ReportSource {
  sales('Sales', 'Bills to customers. Returns and credit notes count as less.'),
  purchases('Purchases', 'Bills from suppliers. Returns and debit notes count as less.'),
  itemsSold('Items sold', 'Each line of the bills to customers.'),
  itemsBought('Items bought', 'Each line of the bills from suppliers.'),
  entries('Entries', 'Everything that was entered, one line each.'),
  accounts('Accounts', 'What each entry did to each account. For expenses and income.');

  final String label;
  final String about;
  const ReportSource(this.label, this.about);

  /// What a plain list of it shows, when nothing else was chosen.
  List<ReportField> get usualColumns => ReportPresets._pick(switch (this) {
        sales || purchases => 'day number type party total unpaid',
        itemsSold || itemsBought => 'day number party item quantity unit rate total',
        entries => 'day number type party category note amount',
        accounts => 'day number account party note debit credit',
      });

  bool get isBills => this == sales || this == purchases;
  bool get isItems => this == itemsSold || this == itemsBought;

  List<ReportField> get fields => [
        for (final f in ReportField.values)
          if (f.on.contains(switch (this) {
            sales || purchases => 'b',
            itemsSold || itemsBought => 'i',
            entries => 'e',
            accounts => 'a',
          }))
            f,
      ];
}

/// [on]: b = bills, i = lines of bills, e = entries, a = lines on accounts.
enum ReportField {
  day('Date', ColumnKind.date, 'biea'),
  month('Month', ColumnKind.text, 'biea', byTime: true),
  quarter('Quarter', ColumnKind.text, 'biea', byTime: true),
  year('Financial year', ColumnKind.text, 'biea', byTime: true),
  weekday('Day of the week', ColumnKind.text, 'bie', byTime: true),
  number('Number', ColumnKind.text, 'biea'),
  type('Kind', ColumnKind.text, 'biea'),
  party('Party', ColumnKind.text, 'biea', flex: 1.6),
  gstin('GSTIN', ColumnKind.text, 'bi', flex: 1.4),
  area('Area or route', ColumnKind.text, 'bie'),
  partyGroup('Party group', ColumnKind.text, 'bie'),
  item('Item', ColumnKind.text, 'i', flex: 1.6),
  itemCategory('Item category', ColumnKind.text, 'i'),
  hsn('HSN or SAC', ColumnKind.text, 'i'),
  account('Account', ColumnKind.text, 'ea', flex: 1.5),
  group('Account group', ColumnKind.text, 'a'),
  subGroup('Sub-group', ColumnKind.text, 'a'),
  category('Category', ColumnKind.text, 'ea', flex: 1.3),
  mode('Paid by', ColumnKind.text, 'be'),
  reference('Reference', ColumnKind.text, 'e'),
  note('Note', ColumnKind.text, 'ea', flex: 1.6),
  status('Status', ColumnKind.text, 'b'),
  due('Due', ColumnKind.date, 'b'),
  staff('Entered by', ColumnKind.text, 'biea'),
  branch('Branch', ColumnKind.text, 'biea'),
  centre('Cost centre', ColumnKind.text, 'biea'),
  tags('Tags', ColumnKind.text, 'biea'),
  quantity('Quantity', ColumnKind.quantity, 'i', isSum: true),
  unit('Unit', ColumnKind.text, 'i', flex: 0.6),
  rate('Rate', ColumnKind.money, 'i'),
  discount('Discount', ColumnKind.money, 'bi', isSum: true),
  taxable('Before tax', ColumnKind.money, 'bi', isSum: true),
  gstRate('GST %', ColumnKind.percent, 'i'),
  cgst('CGST', ColumnKind.money, 'b', isSum: true),
  sgst('SGST', ColumnKind.money, 'b', isSum: true),
  igst('IGST', ColumnKind.money, 'b', isSum: true),
  cess('Cess', ColumnKind.money, 'b', isSum: true),
  tax('Tax', ColumnKind.money, 'bi', isSum: true),
  total('Total', ColumnKind.money, 'bi', isSum: true),
  paid('Paid', ColumnKind.money, 'b', isSum: true),
  unpaid('Unpaid', ColumnKind.money, 'b', isSum: true),
  amount('Amount', ColumnKind.money, 'e', isSum: true),
  moneyIn('Money in', ColumnKind.money, 'e', isSum: true),
  moneyOut('Money out', ColumnKind.money, 'e', isSum: true),
  debit('Debit', ColumnKind.money, 'a', isSum: true),
  credit('Credit', ColumnKind.money, 'a', isSum: true),
  net('Net', ColumnKind.money, 'a', isSum: true);

  final String label;
  final ColumnKind kind;
  final String on;
  final bool isSum;

  /// Sorted by when it was, not by its name.
  final bool byTime;
  final double flex;
  const ReportField(this.label, this.kind, this.on, {this.isSum = false, this.byTime = false, this.flex = 1});

  /// Means nothing to a business without GST.
  bool get isGst =>
      const {gstin, hsn, gstRate, taxable, cgst, sgst, igst, cess, tax}.contains(this);

  bool get canGroup => !isSum && this != rate && this != note && this != reference;
  bool get isAmount => kind != ColumnKind.text && kind != ColumnKind.date;
}

enum FilterRule {
  contains('contains'),
  isExactly('is'),
  isNot('is not'),
  atLeast('at least'),
  atMost('at most');

  final String label;
  const FilterRule(this.label);
}

class ReportFilter {
  final ReportField field;
  final FilterRule rule;
  final String value;
  const ReportFilter(this.field, this.rule, this.value);

  static List<FilterRule> rulesFor(ReportField f) => f.isAmount
      ? const [FilterRule.atLeast, FilterRule.atMost, FilterRule.isExactly]
      : const [FilterRule.isExactly, FilterRule.contains, FilterRule.isNot];

  String get text => '${field.label} ${rule.label} ${value.isEmpty ? 'empty' : value}';

  bool matches(Object? cell) {
    final want = value.trim();
    if (field.isAmount) {
      final int? have = switch (cell) {
        final Money m => m.paise,
        final QtyMilli q => q.milli,
        final RateBps r => r.bps,
        _ => null,
      };
      final int? limit = switch (field.kind) {
        ColumnKind.money => Money.tryParse(want)?.paise,
        ColumnKind.quantity => QtyMilli.tryParse(want)?.milli,
        _ => RateBps.tryParse(want)?.bps,
      };
      if (have == null || limit == null) return true;
      return switch (rule) {
        FilterRule.atLeast => have >= limit,
        FilterRule.atMost => have <= limit,
        _ => have == limit,
      };
    }
    final have = ReportTable.text(cell).toLowerCase();
    final parts = field == ReportField.tags ? have.split(',').map((t) => t.trim()).toList() : [have];
    final w = want.toLowerCase();
    return switch (rule) {
      FilterRule.contains => have.contains(w),
      FilterRule.isNot => !parts.contains(w),
      _ => parts.contains(w),
    };
  }

  Map<String, Object?> toJson() => {'field': field.name, 'rule': rule.name, 'value': value};
}

/// A report the person put together, or one that comes with the app.
class ReportSpec {
  /// Set for a saved one.
  final String id;
  final String title;
  final ReportSource source;
  final List<ReportField> columns;

  /// One line per value of these. Empty: every record.
  final List<ReportField> groupBy;
  final List<ReportFilter> filters;
  final ReportField? sortBy;
  final bool descending;

  /// The name of the period it opens with, such as "month".
  final String period;

  const ReportSpec({
    this.id = '',
    required this.title,
    required this.source,
    required this.columns,
    this.groupBy = const [],
    this.filters = const [],
    this.sortBy,
    this.descending = false,
    this.period = 'month',
  });

  ReportSpec copyWith({
    String? id,
    String? title,
    ReportSource? source,
    List<ReportField>? columns,
    List<ReportField>? groupBy,
    List<ReportFilter>? filters,
    ReportField? Function()? sortBy,
    bool? descending,
    String? period,
  }) =>
      ReportSpec(
        id: id ?? this.id,
        title: title ?? this.title,
        source: source ?? this.source,
        columns: columns ?? this.columns,
        groupBy: groupBy ?? this.groupBy,
        filters: filters ?? this.filters,
        sortBy: sortBy == null ? this.sortBy : sortBy(),
        descending: descending ?? this.descending,
        period: period ?? this.period,
      );

  /// The same for a business without GST, or null when nothing is left of it.
  ReportSpec? get withoutGst {
    if (groupBy.any((f) => f.isGst)) return null;
    return copyWith(columns: [for (final f in columns) if (!f.isGst) f]);
  }

  String toJson() => jsonEncode({
        'source': source.name,
        'columns': [for (final f in columns) f.name],
        'groupBy': [for (final f in groupBy) f.name],
        'filters': [for (final f in filters) f.toJson()],
        'sortBy': sortBy?.name,
        'descending': descending,
        'period': period,
      });

  /// Leaves out what this version of the app does not know.
  factory ReportSpec.fromJson(String id, String title, String json) {
    final m = jsonDecode(json) as Map<String, Object?>;
    final source = ReportSource.values.where((s) => s.name == m['source']).firstOrNull ?? ReportSource.entries;
    ReportField? field(Object? name) => source.fields.where((f) => f.name == name).firstOrNull;
    List<ReportField> fields(String key) => [for (final n in (m[key] as List? ?? const [])) ?field(n)];
    final columns = fields('columns');
    return ReportSpec(
      id: id,
      title: title,
      source: source,
      columns: columns.isEmpty ? source.usualColumns : columns,
      groupBy: fields('groupBy'),
      filters: [
        for (final f in (m['filters'] as List? ?? const []).cast<Map<String, Object?>>())
          if (field(f['field']) case final known?)
            ReportFilter(
              known,
              FilterRule.values.firstWhere((r) => r.name == f['rule'], orElse: () => FilterRule.isExactly),
              '${f['value']}',
            ),
      ],
      sortBy: field(m['sortBy']),
      descending: m['descending'] == true,
      period: '${m['period'] ?? 'month'}',
    );
  }
}

/// The registers and summaries that come with the app. Each can be opened, changed and saved as
/// one's own.
abstract final class ReportPresets {
  static const _f = ReportField.values;
  static List<ReportField> _pick(String names) => [for (final n in names.split(' ')) _f.byName(n)];

  static ReportSpec _spec(String title, ReportSource s, String columns, {String group = '', List<ReportFilter> filters = const [], ReportField? sort, bool desc = false}) =>
      ReportSpec(
        title: title, source: s, columns: _pick(columns), groupBy: group.isEmpty ? const [] : _pick(group),
        filters: filters, sortBy: sort, descending: desc, //
      );

  static const _bill = 'day number party taxable tax total unpaid';
  static const _sum = 'taxable tax total';

  static final List<ReportSpec> sales = [
    _spec('Sales register', ReportSource.sales, 'day number type party gstin taxable cgst sgst igst cess total unpaid status'),
    _spec('Sales by item', ReportSource.itemsSold, 'quantity unit $_sum', group: 'item', sort: ReportField.total, desc: true),
    _spec('Sales by party', ReportSource.sales, '$_sum unpaid', group: 'party', sort: ReportField.total, desc: true),
    _spec('Sales by month', ReportSource.sales, '$_sum unpaid', group: 'month'),
    _spec('Sales by staff', ReportSource.sales, _sum, group: 'staff', sort: ReportField.total, desc: true),
    _spec('Sales by area', ReportSource.sales, '$_sum unpaid', group: 'area', sort: ReportField.total, desc: true),
    _spec('Sales by HSN', ReportSource.itemsSold, 'quantity unit $_sum', group: 'hsn gstRate'),
    _spec('Sales by GST rate', ReportSource.itemsSold, _sum, group: 'gstRate'),
    _spec('Sales by item category', ReportSource.itemsSold, _sum, group: 'itemCategory', sort: ReportField.total, desc: true),
    _spec('Unpaid bills', ReportSource.sales, 'day number party due total paid unpaid', filters: const [ReportFilter(ReportField.unpaid, FilterRule.atLeast, '0.01')]),
    _spec('Discounts on bills', ReportSource.sales, 'day number party staff discount total', filters: const [ReportFilter(ReportField.discount, FilterRule.atLeast, '0.01')]),
  ];

  static final List<ReportSpec> purchases = [
    _spec('Purchase register', ReportSource.purchases, 'day number type party gstin taxable cgst sgst igst cess total unpaid status'),
    _spec('Purchases by item', ReportSource.itemsBought, 'quantity unit $_sum', group: 'item', sort: ReportField.total, desc: true),
    _spec('Purchases by supplier', ReportSource.purchases, '$_sum unpaid', group: 'party', sort: ReportField.total, desc: true),
    _spec('Purchases by month', ReportSource.purchases, '$_sum unpaid', group: 'month'),
    _spec('Bills to pay', ReportSource.purchases, _bill, filters: const [ReportFilter(ReportField.unpaid, FilterRule.atLeast, '0.01')]),
  ];

  static const _expense = ReportFilter(ReportField.group, FilterRule.isExactly, 'Expenses');
  static final List<ReportSpec> expenses = [
    _spec('Expenses by account', ReportSource.accounts, 'net', group: 'account', filters: const [_expense], sort: ReportField.net, desc: true),
    _spec('Expenses by category', ReportSource.accounts, 'net', group: 'category', filters: const [_expense], sort: ReportField.net, desc: true),
    _spec('Expenses by month', ReportSource.accounts, 'net', group: 'month account', filters: const [_expense]),
    _spec('Expenses by cost centre', ReportSource.accounts, 'net', group: 'centre account', filters: const [_expense]),
    _spec('Every expense', ReportSource.accounts, 'day number account category party note net', filters: const [_expense]),
    _spec('Discounts given and received', ReportSource.accounts, 'day number account party note debit credit', filters: const [ReportFilter(ReportField.account, FilterRule.contains, 'discount')]),
  ];

  static final ReportSpec dayBook =
      _spec('Day book', ReportSource.entries, 'day number type party category note amount moneyIn moneyOut');
}

extension FilterChoices on ReportField {
  /// Fields with a short list of values, known without looking.
  List<String>? get fixedValues => switch (this) {
        ReportField.group => [for (final g in AccountGroup.values) g.label],
        ReportField.mode => [for (final m in PaymentMode.values) m.label],
        _ => null,
      };
}
