import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/constants/accounting_constants.dart';
import '../../core/device/phone_contacts.dart';
import '../../core/services/vcf_contact_parser.dart';
import '../../core/state/ledger_controller.dart';
import '../../core/storage/vault_file_store.dart';
import '../widgets/common_widgets.dart';
import '../widgets/sheet_parts.dart';

/// Adds parties from the phone's contacts, or from a contacts file (.vcf) on any device.
class ContactImportSheet extends StatefulWidget {
  final List<ParsedContact> contacts;
  const ContactImportSheet({super.key, this.contacts = const []});

  @override
  State<ContactImportSheet> createState() => _ContactImportSheetState();
}

class _ContactImportSheetState extends State<ContactImportSheet> {
  late List<ParsedContact> _found = widget.contacts;
  late final Set<ParsedContact> _chosen = {...widget.contacts};
  PartyType _type = PartyType.customer;
  bool _saving = false;

  void _show(List<ParsedContact> contacts) => setState(() {
        _found = contacts;
        _chosen
          ..clear()
          ..addAll(contacts);
      });

  Future<void> _fromPhone() => runWithFeedback(context, () async {
        final contacts = await PhoneContacts.pick();
        if (contacts != null && mounted) _show([..._found, ...contacts]);
      });

  Future<void> _fromFile() => runWithFeedback(context, () async {
        // Any type: iPhone and Android do not know .vcf as a type in every file picker.
        final file = await FilePicker.pickFile(type: FileType.any);
        if (file == null) return;
        final bytes = await file.readAsBytes();
        await VaultFileStore.discardPickedCopy(file.path);
        final contacts = VcfContactParser.parse(utf8.decode(bytes, allowMalformed: true));
        if (contacts.isEmpty) {
          throw const FormatException('No contacts were found in that file. Choose a .vcf file.');
        }
        if (mounted) _show(contacts);
      });

  Future<void> _import(LedgerController ctrl) async {
    setState(() => _saving = true);
    final ok = await runWithFeedback(context, () async {
      final r = await ctrl.importContacts(_chosen.toList(), defaultType: _type);
      final skipped = r.skipped == 0 ? '' : ' ${r.skipped} skipped: already in your khata.';
      return 'Added ${r.imported} ${r.imported == 1 ? 'party' : 'parties'}.$skipped';
    });
    if (!mounted) return;
    setState(() => _saving = false);
    if (ok) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final phone = PhoneContacts.supported;
    return SheetBody(
      title: 'Add from contacts',
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (phone)
              FilledButton.icon(
                onPressed: _fromPhone,
                icon: const Icon(LucideIcons.contact, size: 15),
                label: const Text('Choose from phone'),
              ),
            OutlinedButton.icon(
              onPressed: _fromFile,
              icon: const Icon(LucideIcons.fileUp, size: 15),
              label: const Text('Contacts file (.vcf)'),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (_found.isEmpty)
          SheetNote(
            phone
                ? 'The app sees only the contacts you choose, never your whole address book.'
                : 'On your phone, export or share contacts as a .vcf file and open it here.',
          )
        else ...[
          SizedBox(
            width: double.infinity,
            child: SegmentedButton<PartyType>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: PartyType.customer, label: Text('Customers')),
                ButtonSegment(value: PartyType.supplier, label: Text('Suppliers')),
                ButtonSegment(value: PartyType.both, label: Text('Both')),
              ],
              selected: {_type},
              onSelectionChanged: (s) => setState(() => _type = s.first),
            ),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(child: Text('${_chosen.length} of ${_found.length} chosen')),
              TextButton(
                onPressed: () => setState(
                  () => _chosen.length == _found.length ? _chosen.clear() : _chosen.addAll(_found),
                ),
                child: Text(_chosen.length == _found.length ? 'Choose none' : 'Choose all'),
              ),
            ],
          ),
          // Only the rows in view are built, however long the address book is.
          SizedBox(
            height: (_found.length * 64.0).clamp(64, 340),
            child: ListView.builder(
              itemCount: _found.length,
              itemBuilder: (context, i) {
                final contact = _found[i];
                return CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  value: _chosen.contains(contact),
                  title: Text(contact.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text(
                    contact.primaryPhone.isEmpty ? 'No phone number' : contact.primaryPhone,
                  ),
                  onChanged: (v) => setState(
                    () => v ?? false ? _chosen.add(contact) : _chosen.remove(contact),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: _saving || _chosen.isEmpty ? null : () => _import(ctrl),
              child: Text('Add ${_chosen.length}'),
            ),
          ),
        ],
      ],
    );
  }
}
