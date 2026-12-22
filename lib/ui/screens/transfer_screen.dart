import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/models/import_data.dart';
import '../../core/state/ledger_controller.dart';
import '../../core/utils/date_helpers.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';
import '../widgets/page_frame.dart';
import '../widgets/sheet_parts.dart';
import 'import_screen.dart';

/// A file somebody chose to import.
class ChosenFile {
  final String name;
  final Uint8List bytes;
  const ChosenFile(this.name, this.bytes);

  String get hash => sha256.convert(bytes).toString();
}

/// Books in from another app, and out for other programs.
class TransferScreen extends StatelessWidget {
  const TransferScreen({super.key});

  /// Replaceable in tests.
  static Future<ChosenFile?> Function() pick = _pick;

  static Future<ChosenFile?> _pick() async {
    // Any type: iPhones know .xml and .csv under names that differ from app to app.
    final file = await FilePicker.pickFile(type: FileType.any);
    return file == null ? null : ChosenFile(file.name, await file.readAsBytes());
  }

  static Future<void> startImport(BuildContext context) => runWithFeedback(context, () async {
        final file = await pick();
        if (file == null || !context.mounted) return;
        final first = ImportInput.read(file);
        await openPage<void>(context, ImportScreen(first));
      });

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final c = context.colors;
    final text = Theme.of(context).textTheme;
    final past = ctrl.canImport ? ctrl.imports : const <ImportBatch>[];
    Widget card(String title, String body, List<Widget> buttons) => Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: SmrtSurface(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: text.titleMedium),
                const SizedBox(height: 4),
                Text(body),
                const SizedBox(height: 12),
                Wrap(spacing: 10, runSpacing: 10, children: buttons),
              ],
            ),
          ),
        );

    return PageFrame(
      title: 'Import and export',
      children: [
        if (ctrl.canImport) ...[
          card(
            'Bring your books in',
            'From Khatabook, OkCredit, Vyapar, myBillBook or any other app: export a report as Excel or CSV there and open it here. '
                'From Tally: export "All Masters", and "Day Book" for the entries, as XML. You see everything before it is saved, and can undo it later.',
            [
              FilledButton.icon(
                onPressed: () => startImport(context),
                icon: const Icon(LucideIcons.fileUp, size: 16),
                label: const Text('Choose a file'),
              ),
            ],
          ),
          if (past.isNotEmpty) ...[
            Text('Imported so far', style: text.titleSmall),
            const SizedBox(height: 6),
            SmrtSurface(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(
                children: [
                  for (final b in past)
                    ListTile(
                      contentPadding: const EdgeInsets.only(left: 14, right: 6),
                      title: Text(b.fileName.isEmpty ? 'From ${b.source}' : b.fileName, maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: Text('${DateHelpers.dateTime.format(b.at)} · ${b.summary}'),
                      trailing: b.undoneAt != null
                          ? Padding(
                              padding: const EdgeInsets.only(right: 10),
                              child: Text('Undone', style: TextStyle(color: c.inkMuted)),
                            )
                          : TextButton(onPressed: () => undoImport(context, b), child: const Text('Undo')),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 14),
          ],
        ],
        if (ctrl.canExport) ...[
          if (ctrl.isOwner)
            card(
              'Take everything out',
              'All entries, bills, items and pictures as tables that open in Excel, and as JSON. In a ZIP with a password you choose. '
                  'With this you never depend on this app.',
              [
                OutlinedButton.icon(
                  onPressed: () => showDialog<void>(context: context, builder: (_) => const _ZipPasswordDialog()),
                  icon: const Icon(LucideIcons.folderArchive, size: 16),
                  label: const Text('Export everything'),
                ),
              ],
            ),
          if (ctrl.canSeeProfitReports) const _TallyCard(),
        ],
      ],
    );
  }
}

/// Asks, then takes an import back. True when it was undone.
Future<bool> undoImport(BuildContext context, ImportBatch b) async {
  final ctrl = LedgerScope.of(context);
  final yes = await confirmAction(
    context,
    title: 'Undo this import?',
    message: 'Takes back ${b.summary}. The entries go to the Recycle Bin. '
        'Parties, accounts and items that you have used for something else since then stay.',
    action: 'Undo it',
    danger: true,
  );
  if (!yes || !context.mounted) return false;
  return runWithFeedback(context, () => ctrl.undoImport(b.id), success: 'The import is undone.');
}

class _TallyCard extends StatefulWidget {
  const _TallyCard();

  @override
  State<_TallyCard> createState() => _TallyCardState();
}

class _TallyCardState extends State<_TallyCard> {
  DateTime? _from;
  DateTime _to = DateTime.now();

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final fy = DateHelpers.financialYearForDate(DateTime.now(), startMonth: ctrl.profile.fyStartMonth);
    final from = _from ?? DateHelpers.financialYearBounds(fy, startMonth: ctrl.profile.fyStartMonth).$1;
    return SmrtSurface(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('For Tally', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 4),
          const Text(
            'Ledgers with opening balances, items, and every entry as a voucher, for "Import" in TallyPrime. '
            'Bills come with totals and tax, without their goods.',
          ),
          const SizedBox(height: 12),
          FieldRow(children: [
            DateButton(label: 'From', date: from, last: _to, onPicked: (d) => setState(() => _from = d)),
            DateButton(label: 'To', date: _to, first: from, last: DateTime.now(), onPicked: (d) => setState(() => _to = d)),
          ]),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: () => runWithFeedback(context, () => ctrl.exportTally(from, _to)),
            icon: const Icon(LucideIcons.fileCode, size: 16),
            label: const Text('Export for Tally'),
          ),
        ],
      ),
    );
  }
}

class _ZipPasswordDialog extends StatefulWidget {
  const _ZipPasswordDialog();

  @override
  State<_ZipPasswordDialog> createState() => _ZipPasswordDialogState();
}

class _ZipPasswordDialogState extends State<_ZipPasswordDialog> {
  final _one = TextEditingController();
  final _two = TextEditingController();
  bool _show = false;
  bool _busy = false;

  @override
  void dispose() {
    _one.dispose();
    _two.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final long = _one.text.length >= 8, same = _one.text == _two.text;
    return AlertDialog(
      title: const Text('Password for the ZIP'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Whoever has this password can read everything in it. It can differ from the password of your file. If Windows cannot open the ZIP by itself, use a program such as 7-Zip.'),
            const SizedBox(height: 14),
            TextField(
              controller: _one,
              obscureText: !_show,
              autofocus: true,
              autocorrect: false,
              enableSuggestions: false,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: 'Password',
                helperText: 'At least 8 characters',
                suffixIcon: IconButton(
                  tooltip: _show ? 'Hide' : 'Show',
                  onPressed: () => setState(() => _show = !_show),
                  icon: Icon(_show ? LucideIcons.eyeOff : LucideIcons.eye, size: 16),
                ),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _two,
              obscureText: !_show,
              autocorrect: false,
              enableSuggestions: false,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(labelText: 'Once more', errorText: _two.text.isEmpty || same ? null : 'Not the same'),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          onPressed: !long || !same || _busy
              ? null
              : () async {
                  setState(() => _busy = true);
                  final navigator = Navigator.of(context);
                  final ok = await runWithFeedback(context, () => ctrl.exportOpenZip(_one.text));
                  if (ok) {
                    navigator.pop();
                  } else if (mounted) {
                    setState(() => _busy = false);
                  }
                },
          child: Text(_busy ? 'Packing…' : 'Export'),
        ),
      ],
    );
  }
}
