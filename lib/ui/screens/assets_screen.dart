import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/models/books.dart';
import '../../core/models/money.dart';
import '../../core/models/report_table.dart';
import '../../core/services/schedules.dart';
import '../../core/state/ledger_controller.dart';
import '../../core/utils/date_helpers.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';
import '../widgets/form_fields.dart';
import '../widgets/page_frame.dart';
import '../widgets/party_picker.dart';
import '../widgets/report_view.dart';
import '../widgets/sheet_parts.dart';

/// Kinds of assets and the yearly rates many businesses use for income tax. They are only suggestions
/// and can be typed over.
const _kinds = [
  ('Computers', 4000), ('Machinery', 1500), ('Vehicles', 1500), ('Furniture', 1000), ('Building', 1000),
  ('Software', 4000), ('Phones and equipment', 1500), ('Other', 1500), //
];

/// The fixed asset register.
class AssetsScreen extends StatelessWidget {
  const AssetsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final c = context.colors;
    final all = ctrl.assets;
    final here = [for (final a in all) if (!a.isSold) a];
    final removed = ctrl.getRemoved('asset');
    void add() => openPage<void>(context, const AssetFormScreen());
    final table = ReportTable(
      title: 'Asset register',
      about: 'As on ${DateHelpers.shortDate.format(DateTime.now())}',
      columns: const [
        ReportColumn('Asset', flex: 1.6), ReportColumn('Kind'), ReportColumn('Bought', kind: ColumnKind.date),
        ReportColumn('Cost', kind: ColumnKind.money), ReportColumn('Rate', kind: ColumnKind.percent),
        ReportColumn('Written off', kind: ColumnKind.money), ReportColumn('Value now', kind: ColumnKind.money),
        ReportColumn('Sold', kind: ColumnKind.date), ReportColumn('Serial no.'), ReportColumn('Where'), //
      ],
      rows: [
        for (final a in all)
          [a.name, a.kind, a.boughtOn, a.cost, a.rate, a.writtenOff, a.bookValue, a.soldOn, a.serialNo, a.place],
      ],
      totals: [
        'In use', null, null, here.fold<Money>(Money.zero, (t, a) => t + a.cost), null,
        here.fold<Money>(Money.zero, (t, a) => t + a.writtenOff),
        here.fold<Money>(Money.zero, (t, a) => t + a.bookValue), null, null, null, //
      ],
    );
    return PageFrame(
      title: 'Assets',
      actions: [
        if (all.isNotEmpty) ReportExportButton(table),
        if (ctrl.canCreate)
          IconButton(tooltip: 'Add an asset', onPressed: add, icon: const Icon(LucideIcons.plus, size: 19)),
      ],
      children: [
        if (all.isEmpty)
          EmptyStateView(
            icon: LucideIcons.truck,
            title: 'No assets yet',
            description: 'Add things you use for years, such as a van or a computer. The app works out what they lose '
                'each year and what they are still worth.',
            actionLabel: ctrl.canCreate ? 'Add an asset' : null,
            onAction: add,
          )
        else ...[
          Row(
            children: [
              Expanded(
                child: MetricCard(
                  label: 'Worth now',
                  value: ctrl.formatBalance(here.fold(Money.zero, (t, a) => t + a.bookValue)),
                  icon: LucideIcons.truck,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: MetricCard(
                  label: 'Written off',
                  value: ctrl.formatBalance(here.fold(Money.zero, (t, a) => t + a.writtenOff)),
                  icon: LucideIcons.trendingDown,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          SmrtSurface(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              children: [
                for (final a in all)
                  ListTile(
                    title: Text(a.name),
                    subtitle: Text([
                      if (a.kind.isNotEmpty) a.kind,
                      a.isSold
                          ? 'Left on ${DateHelpers.shortDate.format(a.soldOn!)}'
                          : 'Bought ${DateHelpers.shortDate.format(a.boughtOn)} for ${ctrl.formatMoney(a.cost)}',
                    ].join(' · ')),
                    trailing: Text(
                      a.isSold ? 'Sold' : ctrl.formatMoney(a.bookValue),
                      style: SmrtTheme.numeric(size: 14, color: a.isSold ? c.inkMuted : c.inkPrimary),
                    ),
                    onTap: () => openPage<void>(context, AssetScreen(a.id)),
                  ),
              ],
            ),
          ),
        ],
        RemovedList(kind: 'asset', removed: removed),
      ],
    );
  }
}

/// Removed assets, loans or costs, to bring back.
class RemovedList extends StatelessWidget {
  final String kind;
  final List<({String madeFor, String name})> removed;
  const RemovedList({super.key, required this.kind, required this.removed});

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    if (removed.isEmpty) return const SizedBox.shrink();
    return MoreOptions(
      title: 'Removed (${removed.length})',
      children: [
        for (final r in removed)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(r.name),
            trailing: !ctrl.canDelete
                ? null
                : TextButton(
                    onPressed: () => runWithFeedback(
                      context,
                      () => ctrl.setMadeForRemoved(r.madeFor, removed: false),
                      success: '${r.name} is back with its entries.',
                    ),
                    child: const Text('Bring back'),
                  ),
          ),
      ],
    );
  }
}

/// Removes an asset, a loan or a cost with its entries, after asking.
Future<bool> removeMadeFor(BuildContext context, String madeFor, String name) async {
  final ctrl = LedgerScope.of(context);
  final yes = await confirmAction(
    context,
    title: 'Remove $name?',
    message: 'All entries made for it leave the books too. You can bring it back from the same page.',
    action: 'Remove',
    danger: true,
  );
  if (!yes || !context.mounted) return false;
  return runWithFeedback(context, () => ctrl.setMadeForRemoved(madeFor, removed: true), success: '$name removed.');
}

/// One asset: its value, what it loses each year, and selling it.
class AssetScreen extends StatelessWidget {
  final String id;
  const AssetScreen(this.id, {super.key});

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final a = ctrl.assets.where((x) => x.id == id).firstOrNull;
    if (a == null) return const PageFrame(title: 'Asset', children: [SizedBox.shrink()]);
    final now = DateTime.now();
    final fy = ctrl.profile.fyStartMonth;
    final endOfYear = DateTime(now.month >= fy ? now.year + 1 : now.year, fy, 0);
    final years = Schedules.depreciation(a, a.soldOn ?? DateTime(endOfYear.year + 4, endOfYear.month, endOfYear.day), fyStartMonth: fy);
    final due = ctrl.depreciationDue(a, now);
    return PageFrame(
      title: a.name,
      subtitle: a.kind.isEmpty ? null : a.kind,
      actions: [
        if (ctrl.canEdit)
          IconButton(
            tooltip: 'Change',
            onPressed: () => openPage<void>(context, AssetFormScreen(existing: a)),
            icon: const Icon(LucideIcons.pencil, size: 17),
          ),
        if (ctrl.canDelete)
          IconButton(
            tooltip: 'Remove',
            onPressed: () async {
              if (await removeMadeFor(context, 'asset:$id', a.name) && context.mounted) Navigator.of(context).pop();
            },
            icon: const Icon(LucideIcons.trash2, size: 17),
          ),
      ],
      children: [
        SmrtSurface(
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              AmountRow(a.isSold ? 'It is not in the books any more' : 'Value now', ctrl.formatMoney(a.bookValue), strong: true),
              AmountRow('Cost', ctrl.formatMoney(a.cost)),
              AmountRow('Written off', ctrl.formatMoney(a.writtenOff)),
              if (a.scrap.isPositive) AmountRow('Never below', ctrl.formatMoney(a.scrap)),
              AmountRow('Each year', '${a.rate.format()} ${a.method == DepreciationMethod.wdv ? 'on what is left (WDV)' : 'of the cost (SLM)'}'),
              AmountRow('Bought', DateHelpers.shortDate.format(a.boughtOn)),
              if (a.usedFrom != a.boughtOn) AmountRow('Used from', DateHelpers.shortDate.format(a.usedFrom)),
              if (a.isSold) AmountRow('Sold ${DateHelpers.shortDate.format(a.soldOn!)}', ctrl.formatMoney(a.soldFor)),
              if (a.serialNo.isNotEmpty) AmountRow('Serial number', a.serialNo),
              if (a.place.isNotEmpty) AmountRow('Where', a.place),
            ],
          ),
        ),
        if (a.notes.isNotEmpty) ...[const SizedBox(height: 10), Text(a.notes)],
        const SizedBox(height: 14),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (due.isPositive && ctrl.canCreate)
              OutlinedButton(
                onPressed: () => runWithFeedback(
                  context,
                  () => ctrl.postDepreciation(now, assetId: id),
                  success: 'Written off until today.',
                ),
                child: Text('Write off ${ctrl.formatMoney(due)} until today'),
              ),
            if (!a.isSold && ctrl.canCreate)
              OutlinedButton(
                onPressed: () => showSmrtSheet<void>(context: context, builder: (_) => _SellSheet(a)),
                child: const Text('Sold or thrown away'),
              ),
            if (a.isSold && ctrl.canDelete)
              OutlinedButton(
                onPressed: () => runWithFeedback(context, () => ctrl.undoAssetSale(id), success: '${a.name} is there again.'),
                child: const Text('Undo the sale'),
              ),
          ],
        ),
        const SizedBox(height: 18),
        const SectionHeader(title: 'Year by year', subtitle: 'Finished years are posted from Month end.'),
        const SizedBox(height: 10),
        ReportTableView(ReportTable(
          title: 'Depreciation',
          columns: const [
            ReportColumn('Until', kind: ColumnKind.date), ReportColumn('At the start', kind: ColumnKind.money),
            ReportColumn('Loses', kind: ColumnKind.money), ReportColumn('At the end', kind: ColumnKind.money), //
          ],
          rows: [for (final y in years) [DateTime(y.to.year, y.to.month, y.to.day), y.opening, y.charge, y.closing]],
        )),
      ],
    );
  }
}

class _SellSheet extends StatefulWidget {
  final FixedAsset asset;
  const _SellSheet(this.asset);

  @override
  State<_SellSheet> createState() => _SellSheetState();
}

class _SellSheetState extends State<_SellSheet> {
  final _amount = TextEditingController();
  DateTime _on = DateTime.now();
  String _how = 'money';
  String? _account, _party;

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    _account ??= ctrl.accounts.firstOrNull?.id;
    final amount = moneyIn(_amount);
    return SheetBody(
      title: '${widget.asset.name} leaves',
      subtitle: 'It is written off until that day. What you get above or below its value is profit or loss.',
      children: [
        FieldRow(children: [
          DateButton(label: 'On', date: _on, last: DateTime.now(), onPicked: (d) => setState(() => _on = d)),
          AmountField(_amount, 'You got', helper: 'Empty if it was thrown away.', onChanged: (_) => setState(() {})),
        ]),
        if (amount.isPositive) ...[
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            initialValue: _how,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'How'),
            items: const [
              DropdownMenuItem(value: 'money', child: Text('Paid at once')),
              DropdownMenuItem(value: 'party', child: Text('On credit')),
              DropdownMenuItem(value: 'bill', child: Text('It is on a sale bill I made')),
            ],
            onChanged: (v) => setState(() => _how = v ?? _how),
          ),
          const SizedBox(height: 10),
          if (_how == 'money') MoneyAccountField(value: _account, label: 'Into', onChanged: (v) => setState(() => _account = v)),
          if (_how == 'party') PartyPickerField(partyId: _party, onChanged: (v) => setState(() => _party = v)),
          if (_how == 'bill') const SheetNote('Enter the amount before GST. It moves from Sales to the asset.'),
        ],
        const SizedBox(height: 16),
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            onPressed: _how == 'party' && _party == null && amount.isPositive
                ? null
                : () async {
                    final ok = await runWithFeedback(
                      context,
                      () => ctrl.sellAsset(
                        widget.asset.id,
                        on: _on,
                        amount: amount,
                        moneyAccountId: _how == 'money' ? _account : null,
                        partyId: _how == 'party' ? _party : null,
                        onSaleBill: _how == 'bill',
                      ),
                      success: '${widget.asset.name} left the books.',
                    );
                    if (ok && context.mounted) Navigator.of(context).pop();
                  },
            child: const Text('Save'),
          ),
        ),
      ],
    );
  }
}

/// Adds or changes an asset.
class AssetFormScreen extends StatefulWidget {
  final FixedAsset? existing;
  const AssetFormScreen({super.key, this.existing});

  @override
  State<AssetFormScreen> createState() => _AssetFormScreenState();
}

class _AssetFormScreenState extends State<AssetFormScreen> {
  FixedAsset? get _old => widget.existing;
  late final _name = TextEditingController(text: _old?.name ?? '');
  late final _cost = TextEditingController(text: _old?.cost.toInputString() ?? '');
  late final _rate = TextEditingController(text: _old?.rate.format(showPercentSign: false) ?? '40');
  late final _scrap = TextEditingController(text: _old == null || _old!.scrap.isZero ? '' : _old!.scrap.toInputString());
  late final _before = TextEditingController();
  late final _serial = TextEditingController(text: _old?.serialNo ?? '');
  late final _place = TextEditingController(text: _old?.place ?? '');
  late final _notes = TextEditingController(text: _old?.notes ?? '');
  late String _kind = _old?.kind ?? _kinds.first.$1;
  late DepreciationMethod _method = _old?.method ?? DepreciationMethod.wdv;
  late bool _half = _old?.halfYearRule ?? true;
  late DateTime _bought = _old?.boughtOn ?? DateTime.now();
  DateTime? _usedFrom;
  AssetSource _source = AssetSource.paid;
  DateTime? _openingOn;
  String? _account, _party;
  bool _onCredit = false, _saving = false;

  @override
  void dispose() {
    for (final t in [_name, _cost, _rate, _scrap, _before, _serial, _place, _notes]) {
      t.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    _account ??= ctrl.accounts.firstOrNull?.id;
    final isNew = _old == null;
    final fy = ctrl.profile.fyStartMonth, now = DateTime.now();
    _openingOn ??= DateTime(now.month >= fy ? now.year : now.year - 1, fy, 0);
    const gap = SizedBox(height: 12);

    Future<void> save() async {
      setState(() => _saving = true);
      final opening = _source == AssetSource.opening && isNew;
      final ok = await runWithFeedback(
        context,
        () => ctrl.saveAsset(
          FixedAsset(
            id: _old?.id ?? '',
            name: _name.text,
            kind: _kind,
            accountId: _old?.accountId ?? '',
            boughtOn: _bought,
            usedFrom: _old?.usedFrom ?? _usedFrom ?? _bought,
            cost: _old?.cost ?? moneyIn(_cost),
            scrap: moneyIn(_scrap),
            method: _method,
            rate: RateBps.tryParse(_rate.text.trim()) ?? RateBps.zero,
            halfYearRule: _half,
            openingWrittenOff: opening ? moneyIn(_before) : (_old?.openingWrittenOff ?? Money.zero),
            openingOn: opening ? _openingOn : _old?.openingOn,
            serialNo: _serial.text,
            place: _place.text,
            notes: _notes.text,
          ),
          source: _source,
          moneyAccountId: _onCredit ? null : _account,
          partyId: _onCredit ? _party : null,
        ),
        success: '${_name.text.trim()} saved.',
      );
      if (!context.mounted) return;
      ok ? Navigator.of(context).pop() : setState(() => _saving = false);
    }

    return PageFrame(
      title: isNew ? 'New asset' : 'Change ${_old!.name}',
      bottom: FilledButton(onPressed: _saving ? null : save, child: Text(_saving ? 'Saving…' : 'Save')),
      children: [
        TextField(
          controller: _name,
          autofocus: isNew,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(labelText: 'Name *', hintText: 'For example: Tata Ace MH12 AB 1234'),
        ),
        gap,
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final (k, bps) in _kinds)
              ChoiceChip(
                label: Text(k),
                selected: _kind == k,
                onSelected: (_) => setState(() {
                  _kind = k;
                  if (isNew) _rate.text = RateBps(bps).format(showPercentSign: false);
                }),
              ),
          ],
        ),
        if (isNew) ...[
          gap,
          DropdownButtonFormField<AssetSource>(
            initialValue: _source,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Where it comes from'),
            items: [for (final s in AssetSource.values) DropdownMenuItem(value: s, child: Text(s.label))],
            onChanged: (s) => setState(() => _source = s ?? _source),
          ),
          gap,
          FieldRow(children: [
            AmountField(_cost, 'Cost *', helper: _source == AssetSource.bill ? 'Before GST, as on the bill.' : null),
            DateButton(label: 'Bought on', date: _bought, last: now, onPicked: (d) => setState(() => _bought = d)),
            DateButton(
              label: 'Used from',
              date: _usedFrom ?? _bought,
              first: _bought,
              onPicked: (d) => setState(() => _usedFrom = d),
            ),
          ]),
          if (_source == AssetSource.opening) ...[
            gap,
            FieldRow(children: [
              AmountField(_before, 'Written off already'),
              DateButton(label: 'Until', date: _openingOn, last: now, onPicked: (d) => setState(() => _openingOn = d)),
            ]),
          ],
          if (_source == AssetSource.paid) ...[
            gap,
            FieldRow(minWidth: 200, children: [
              DropdownButtonFormField<bool>(
                initialValue: _onCredit,
                decoration: const InputDecoration(labelText: 'Paid'),
                items: const [
                  DropdownMenuItem(value: false, child: Text('At once')),
                  DropdownMenuItem(value: true, child: Text('Later, to a supplier')),
                ],
                onChanged: (v) => setState(() => _onCredit = v ?? false),
              ),
              _onCredit
                  ? PartyPickerField(partyId: _party, label: 'Supplier *', onChanged: (v) => setState(() => _party = v))
                  : MoneyAccountField(value: _account, label: 'From', onChanged: (v) => setState(() => _account = v)),
            ]),
          ],
        ],
        const SizedBox(height: 18),
        Text('What it loses each year', style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: 8),
        FieldRow(minWidth: 200, children: [
          NumberField(_rate, 'Rate per year', suffix: '%'),
          DropdownButtonFormField<DepreciationMethod>(
            initialValue: _method,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Worked out'),
            items: [
              for (final m in DepreciationMethod.values)
                DropdownMenuItem(value: m, child: Text(m.label, overflow: TextOverflow.ellipsis)),
            ],
            onChanged: (m) => setState(() => _method = m ?? _method),
          ),
          AmountField(_scrap, 'Never below', helper: 'What it should still fetch at the end.'),
        ]),
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          value: _half,
          onChanged: (v) => setState(() => _half = v),
          title: const Text('Half the rate if used for less than 180 days in the first year'),
          subtitle: const Text('As for income tax. Otherwise it is counted by days.'),
        ),
        const SheetNote('The rates are suggestions from the income-tax table. Check them with your accountant.'),
        MoreOptions(children: [
          FieldRow(children: [
            TextField(controller: _serial, decoration: const InputDecoration(labelText: 'Serial number')),
            TextField(controller: _place, decoration: const InputDecoration(labelText: 'Where it is')),
          ]),
          gap,
          TextField(controller: _notes, maxLines: 3, minLines: 1, decoration: const InputDecoration(labelText: 'Notes')),
        ]),
      ],
    );
  }
}
