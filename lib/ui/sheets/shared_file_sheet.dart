import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/constants/accounting_constants.dart';
import '../../core/models/vault_entities.dart';
import '../../core/state/ledger_controller.dart';
import '../../core/utils/date_helpers.dart';
import '../widgets/attachments.dart';
import '../widgets/common_widgets.dart';
import '../widgets/sheet_parts.dart';
import 'quick_entry_sheet.dart';

/// A photo or a PDF that was shared to this app from another one: what to do with it.
class SharedFileSheet extends StatefulWidget {
  final NewAttachment file;
  const SharedFileSheet(this.file, {super.key});

  @override
  State<SharedFileSheet> createState() => _SharedFileSheetState();
}

class _SharedFileSheetState extends State<SharedFileSheet> {
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _add(VoucherType type) {
    final nav = Navigator.of(context);
    nav.pop();
    showSmrtSheet<void>(context: nav.context, builder: (_) => QuickEntrySheet(initialType: type, files: [widget.file]));
  }

  Future<void> _attach(LedgerController ctrl, String entryId, String name) async {
    final ok = await runWithFeedback(context, () => ctrl.addEntryAttachments(entryId, [widget.file]), success: 'Added to $name.');
    if (ok && mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final text = _search.text.trim();
    final entries = (text.isEmpty ? ctrl.recentEntries : ctrl.find(text).entries).take(8);
    return SheetBody(
      title: 'What is this for?',
      children: [
        AttachmentTile(fileName: widget.file.fileName, type: widget.file.type, bytes: widget.file.bytes),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton(onPressed: () => _add(VoucherType.cashOut), child: const Text('New expense')),
            OutlinedButton(onPressed: () => _add(VoucherType.youGave), child: const Text('You gave')),
            OutlinedButton(onPressed: () => _add(VoucherType.youGot), child: const Text('You got')),
          ],
        ),
        const SizedBox(height: 18),
        TextField(
          controller: _search,
          onChanged: (_) => setState(() {}),
          decoration: const InputDecoration(labelText: 'Or add it to an entry or bill', hintText: 'Name, amount or number', prefixIcon: Icon(LucideIcons.search, size: 17)),
        ),
        for (final e in entries)
          ListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: Text(e.partyName ?? (e.narration.isEmpty ? e.voucherType.label : e.narration), maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text('${e.voucherNo} · ${DateHelpers.shortDate.format(e.entryDate)}'),
            trailing: Text(ctrl.formatMoney(e.amount)),
            onTap: () => _attach(ctrl, e.id, e.voucherNo),
          ),
      ],
    );
  }
}
