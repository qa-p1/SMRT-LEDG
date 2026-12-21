import 'package:flutter/material.dart';

import '../../core/models/ledger_entry.dart';
import '../../core/state/ledger_controller.dart';
import '../widgets/common_widgets.dart';
import '../widgets/form_fields.dart';
import '../widgets/sheet_parts.dart';

/// Words to find entries by, with the ones used before to tap.
class TagsField extends StatelessWidget {
  final TextEditingController controller;
  final VoidCallback onChanged;
  const TagsField(this.controller, {super.key, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final used = {for (final t in controller.text.split(',')) t.trim().toLowerCase()};
    final rest = [for (final t in LedgerScope.of(context).tags) if (!used.contains(t.toLowerCase())) t];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          controller: controller,
          onChanged: (_) => onChanged(),
          decoration: const InputDecoration(labelText: 'Tags', hintText: 'Diwali, exhibition'),
        ),
        if (rest.isNotEmpty) ...[
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              for (final t in rest.take(12))
                ActionChip(
                  label: Text(t),
                  onPressed: () {
                    controller.text = [if (controller.text.trim().isNotEmpty) controller.text.trim(), t].join(', ');
                    onChanged();
                  },
                ),
            ],
          ),
        ],
      ],
    );
  }
}

/// The cost centre and tags of an entry or a bill.
class MarksSheet extends StatefulWidget {
  final LedgerEntry entry;
  const MarksSheet(this.entry, {super.key});

  @override
  State<MarksSheet> createState() => _MarksSheetState();
}

class _MarksSheetState extends State<MarksSheet> {
  late final _tags = TextEditingController(text: widget.entry.tags);
  late String? _centre = widget.entry.costCentreId;

  @override
  void dispose() {
    _tags.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    return SheetBody(
      title: 'What it counts for',
      subtitle: 'To find it again and to group reports. Amounts stay as they are.',
      children: [
        if (ctrl.costCentres.isEmpty)
          const SheetNote('Add projects or shops under Accounts, Cost centres, to choose one here.')
        else
          CostCentreField(value: _centre, onChanged: (v) => setState(() => _centre = v)),
        const SizedBox(height: 12),
        TagsField(_tags, onChanged: () => setState(() {})),
        const SizedBox(height: 16),
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            onPressed: () async {
              final ok = await runWithFeedback(
                context,
                () => ctrl.setEntryMarks(widget.entry.id, costCentreId: _centre, tags: _tags.text),
                success: 'Saved.',
              );
              if (ok && context.mounted) Navigator.of(context).pop(true);
            },
            child: const Text('Save'),
          ),
        ),
      ],
    );
  }
}
