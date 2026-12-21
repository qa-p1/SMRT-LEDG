import 'package:flutter/material.dart';

import '../../core/models/money.dart';
import '../../core/state/ledger_controller.dart';

/// An amount of money. [Money.tryParse] reads what was typed.
class AmountField extends StatelessWidget {
  final TextEditingController controller;
  final String label;
  final String? helper;
  final ValueChanged<String>? onChanged;
  final bool autofocus;
  const AmountField(this.controller, this.label, {super.key, this.helper, this.onChanged, this.autofocus = false});

  @override
  Widget build(BuildContext context) => TextField(
        controller: controller,
        autofocus: autofocus,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        onChanged: onChanged,
        decoration: InputDecoration(
          labelText: label,
          helperText: helper,
          helperMaxLines: 3,
          prefixText: '${LedgerScope.of(context).profile.currencySymbol} ',
        ),
      );
}

/// A whole number or a percentage.
class NumberField extends StatelessWidget {
  final TextEditingController controller;
  final String label;
  final String? suffix;
  final String? helper;
  final ValueChanged<String>? onChanged;
  const NumberField(this.controller, this.label, {super.key, this.suffix, this.helper, this.onChanged});

  @override
  Widget build(BuildContext context) => TextField(
        controller: controller,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        onChanged: onChanged,
        decoration: InputDecoration(labelText: label, suffixText: suffix, helperText: helper, helperMaxLines: 3),
      );
}

/// One of the cash and bank accounts.
class MoneyAccountField extends StatelessWidget {
  final String? value;
  final ValueChanged<String?> onChanged;
  final String label;

  /// Not offered, for example the account the money leaves.
  final String? except;
  const MoneyAccountField({super.key, required this.value, required this.onChanged, this.label = 'Account', this.except});

  @override
  Widget build(BuildContext context) {
    final accounts = [
      for (final a in LedgerScope.of(context).accounts)
        if (a.id != except) a,
    ];
    return DropdownButtonFormField<String>(
      key: ValueKey('$label$value$except'),
      initialValue: accounts.any((a) => a.id == value) ? value : null,
      isExpanded: true,
      decoration: InputDecoration(labelText: label),
      items: [
        for (final a in accounts) DropdownMenuItem(value: a.id, child: Text(a.name, overflow: TextOverflow.ellipsis)),
      ],
      onChanged: onChanged,
    );
  }
}

/// A kind of expense or income: the person's own and those that come with the app.
class CategoryField extends StatelessWidget {
  final String value;
  final ValueChanged<String> onChanged;
  final bool isIncome;
  const CategoryField({super.key, required this.value, required this.onChanged, this.isIncome = false});

  @override
  Widget build(BuildContext context) => DropdownButtonFormField<String>(
        key: ValueKey('$value$isIncome'),
        initialValue: value,
        isExpanded: true,
        menuMaxHeight: 400,
        decoration: const InputDecoration(labelText: 'Category'),
        items: [
          for (final cat in {value, 'General', ...LedgerScope.of(context).categoryNames(isIncome: isIncome)})
            DropdownMenuItem(value: cat, child: Text(cat, overflow: TextOverflow.ellipsis)),
        ],
        onChanged: (v) => onChanged(v ?? 'General'),
      );
}

/// The project, shop or person something counts for. Hidden until there is one.
class CostCentreField extends StatelessWidget {
  final String? value;
  final ValueChanged<String?> onChanged;
  const CostCentreField({super.key, required this.value, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final all = LedgerScope.of(context).costCentres;
    return DropdownButtonFormField<String?>(
      key: ValueKey('centre$value'),
      initialValue: all.any((c) => c.id == value) ? value : null,
      isExpanded: true,
      decoration: const InputDecoration(labelText: 'Cost centre'),
      items: [
        const DropdownMenuItem(value: null, child: Text('None')),
        for (final c in all) DropdownMenuItem(value: c.id, child: Text(c.name, overflow: TextOverflow.ellipsis)),
      ],
      onChanged: onChanged,
    );
  }
}

/// Any account of the books, for people who know their way around them.
class AnyAccountField extends StatelessWidget {
  final String? value;
  final ValueChanged<String?> onChanged;
  final String label;
  const AnyAccountField({super.key, required this.value, required this.onChanged, this.label = 'Account'});

  @override
  Widget build(BuildContext context) {
    final all = LedgerScope.of(context).chartOfAccounts;
    return DropdownButtonFormField<String>(
      key: ValueKey('$label$value'),
      initialValue: all.any((a) => a.id == value) ? value : null,
      isExpanded: true,
      menuMaxHeight: 400,
      decoration: InputDecoration(labelText: label),
      items: [
        for (final a in all)
          DropdownMenuItem(value: a.id, child: Text('${a.code} ${a.name}', overflow: TextOverflow.ellipsis)),
      ],
      onChanged: onChanged,
    );
  }
}

Money moneyIn(TextEditingController c) => Money.tryParse(c.text.trim()) ?? Money.zero;
