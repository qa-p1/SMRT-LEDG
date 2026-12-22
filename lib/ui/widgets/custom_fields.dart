import 'package:flutter/material.dart';

import '../../core/models/custom_field.dart';
import '../../core/state/ledger_controller.dart';
import '../../core/utils/date_helpers.dart';
import 'page_frame.dart';
import 'sheet_parts.dart';

/// What is typed in the fields the person made up, while a form is open.
class CustomFieldDraft {
  final String? recordId;
  CustomFieldDraft(this.recordId);

  Map<String, String>? _before;
  final Map<String, String> values = {};
  final Map<String, TextEditingController> _text = {};

  void _start(LedgerController ctrl) {
    if (_before != null) return;
    _before = recordId == null ? const {} : ctrl.customValues(recordId!);
    values.addAll(_before!);
  }

  TextEditingController textOf(String field) => _text.putIfAbsent(field, () => TextEditingController(text: values[field] ?? ''));

  /// What is different from what was saved.
  Map<String, String> get changed => {for (final e in values.entries) if ((_before?[e.key] ?? '') != e.value.trim()) e.key: e.value};

  void dispose() {
    for (final c in _text.values) {
      c.dispose();
    }
  }
}

class CustomFieldInputs extends StatefulWidget {
  final RecordKind record;
  final CustomFieldDraft draft;
  final VoidCallback? onChanged;
  const CustomFieldInputs({super.key, required this.record, required this.draft, this.onChanged});

  @override
  State<CustomFieldInputs> createState() => _CustomFieldInputsState();
}

class _CustomFieldInputsState extends State<CustomFieldInputs> {
  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final fields = ctrl.customFields(widget.record);
    if (fields.isEmpty) return const SizedBox.shrink();
    final d = widget.draft.._start(ctrl);
    void set(String id, String? v) {
      setState(() => d.values[id] = v ?? '');
      widget.onChanged?.call();
    }

    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: FieldRow(
        minWidth: 200,
        children: [
          for (final f in fields)
            switch (f.kind) {
              FieldKind.text || FieldKind.number => TextField(
                  controller: d.textOf(f.id),
                  keyboardType: f.kind == FieldKind.number ? const TextInputType.numberWithOptions(decimal: true, signed: true) : null,
                  onChanged: (v) => set(f.id, v),
                  decoration: InputDecoration(labelText: f.name),
                ),
              FieldKind.date => DateButton(
                  label: f.name,
                  date: DateTime.tryParse(d.values[f.id] ?? ''),
                  onPicked: (v) => set(f.id, DateHelpers.isoDate.format(v)),
                  onCleared: () => set(f.id, null),
                ),
              FieldKind.yesNo || FieldKind.choice => DropdownButtonFormField<String>(
                  key: ValueKey('${f.id}${d.values[f.id]}'),
                  initialValue: (d.values[f.id] ?? '').isEmpty ? null : d.values[f.id],
                  isExpanded: true,
                  decoration: InputDecoration(labelText: f.name),
                  items: [
                    const DropdownMenuItem(value: '', child: Text('Not chosen')),
                    // A choice that was taken off the list later stays on the records that have it.
                    for (final c in {...f.kind == FieldKind.yesNo ? const ['Yes', 'No'] : f.choices, if ((d.values[f.id] ?? '').isNotEmpty) d.values[f.id]!})
                      DropdownMenuItem(value: c, child: Text(c, overflow: TextOverflow.ellipsis)),
                  ],
                  onChanged: (v) => set(f.id, v),
                ),
            },
        ],
      ),
    );
  }
}

