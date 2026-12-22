part of 'ledger_controller.dart';

/// Which parts of the app this business uses. The choice is in the file, for everybody.
extension AppParts on LedgerController {
  bool shows(AppPart part) => _isOn(part) && part.needs.every(_isOn);

  bool _isOn(AppPart part) {
    final chosen = _partsCache ??= switch (_ledgerDb?.getSetting('parts')) {
      final String s => (jsonDecode(s) as Map).cast<String, Object?>(),
      _ => const {},
    };
    return chosen[part.name] as bool? ?? part.isOnFromStart;
  }

  Future<void> setShown(AppPart part, bool shown) => _commitMutation(
        LedgerController._settings,
        (db) => db.setSetting('parts', jsonEncode({for (final p in AppPart.values) p.name: p == part ? shown : _isOn(p)})),
      );
}

/// Fields the person made up for parties and items.
extension CustomFieldActions on LedgerController {
  List<CustomField> customFields(RecordKind record, {bool includeArchived = false}) =>
      _reader(const Access())?.getCustomFields(record: record, includeArchived: includeArchived) ?? const [];

  Map<String, String> customValues(String recordId) => _reader(const Access())?.getCustomValues(recordId) ?? const {};

  /// The fields of a record that are filled in, with the values as people write them.
  List<(CustomField, String)> customTexts(RecordKind record, String recordId) {
    final fields = customFields(record);
    if (fields.isEmpty) return const [];
    final values = customValues(recordId);
    return [
      for (final f in fields)
        if (values[f.id] case final v?)
          (f, f.kind == FieldKind.date ? DateHelpers.shortDate.format(DateTime.tryParse(v) ?? DateTime(1970)) : v),
    ];
  }

  Future<String> saveCustomField(CustomField f) => _commitMutation(LedgerController._settings, (db) => db.saveCustomField(f));
}
