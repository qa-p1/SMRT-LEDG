import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/models/custom_field.dart';
import '../../core/state/ledger_controller.dart';
import '../widgets/common_widgets.dart';
import '../widgets/keys.dart';
import '../widgets/sheet_parts.dart';

/// The fields the person made up for parties and items.
class CustomFieldsSheet extends StatelessWidget {
  const CustomFieldsSheet({super.key});

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    void edit(CustomField f) => showSmrtSheet<void>(context: context, builder: (_) => _FieldForm(f));
    return SheetBody(
      title: 'Your own fields',
      subtitle: 'For what the app does not ask, such as a drug licence, a birthday or a rack number. Extra fields of bills are under "Bills and GST".',
      children: [
        for (final r in RecordKind.values) ...[
          Row(
            children: [
              Expanded(child: Text(r.label, style: Theme.of(context).textTheme.titleSmall)),
              TextButton.icon(
                onPressed: () => edit(CustomField(record: r, name: '')),
                icon: const Icon(LucideIcons.plus, size: 15),
                label: const Text('Add'),
              ),
            ],
          ),
          for (final f in ctrl.customFields(r, includeArchived: true))
            ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: Text(f.name),
              subtitle: Text([f.kind.label, if (f.isOnPaper) 'on bills', if (f.isArchived) 'hidden'].join(' · ')),
              trailing: const Icon(LucideIcons.chevronRight, size: 16),
              onTap: () => edit(f),
            ),
          const SizedBox(height: 10),
        ],
      ],
    );
  }
}

class _FieldForm extends StatefulWidget {
  final CustomField field;
  const _FieldForm(this.field);

  @override
  State<_FieldForm> createState() => _FieldFormState();
}

class _FieldFormState extends State<_FieldForm> {
  late final _name = TextEditingController(text: widget.field.name);
  late final _choices = TextEditingController(text: widget.field.choices.join('\n'));
  late FieldKind _kind = widget.field.kind;
  late bool _paper = widget.field.isOnPaper, _hidden = widget.field.isArchived;

  @override
  void dispose() {
    _name.dispose();
    _choices.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final f = widget.field;
    final ok = await runWithFeedback(
      context,
      () => LedgerScope.of(context).saveCustomField(CustomField(
        id: f.id, record: f.record, name: _name.text, kind: _kind, choices: _choices.text.split('\n'), isOnPaper: _paper, isArchived: _hidden, //
      )),
      success: '${_name.text.trim()} saved.',
    );
    if (ok && mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final isNew = widget.field.id.isEmpty;
    return SaveKeys(
      onSave: _save,
      child: SheetBody(
        title: isNew ? 'New field' : widget.field.name,
        subtitle: widget.field.record.label,
        children: [
          TextField(controller: _name, autofocus: isNew, textCapitalization: TextCapitalization.sentences, decoration: const InputDecoration(labelText: 'Name')),
          const SizedBox(height: 10),
          DropdownButtonFormField<FieldKind>(
            initialValue: _kind,
            decoration: const InputDecoration(labelText: 'Kind'),
            items: [for (final k in FieldKind.values) DropdownMenuItem(value: k, child: Text(k.label))],
            onChanged: (k) => setState(() => _kind = k!),
          ),
          if (_kind == FieldKind.choice) ...[
            const SizedBox(height: 10),
            TextField(controller: _choices, minLines: 3, maxLines: 6, decoration: const InputDecoration(labelText: 'Choices, one on each line', alignLabelWithHint: true)),
          ],
          if (widget.field.record == RecordKind.party)
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: const Text('Print it on their bills'),
              value: _paper,
              onChanged: (v) => setState(() => _paper = v),
            ),
          if (!isNew)
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: const Text('Hide it'),
              subtitle: const Text('What is typed in it stays in the file.'),
              value: _hidden,
              onChanged: (v) => setState(() => _hidden = v),
            ),
          const SizedBox(height: 14),
          SizedBox(width: double.infinity, child: FilledButton(onPressed: _save, child: const Text('Save'))),
        ],
      ),
    );
  }
}
