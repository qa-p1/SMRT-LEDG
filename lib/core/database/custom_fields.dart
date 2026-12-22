part of 'ledger_database.dart';

/// Fields the person made up for parties and items (§4 Phase 7).
extension CustomFields on LedgerDatabase {
  List<CustomField> getCustomFields({RecordKind? record, bool includeArchived = false}) => [
        for (final r in db.select('SELECT * FROM custom_fields ORDER BY position, created_at;'))
          if (includeArchived || r['is_archived'] == 0)
            if (record == null || r['record_kind'] == record.name)
              CustomField(
                id: r['id'] as String,
                record: RecordKind.values.byName(r['record_kind'] as String),
                name: r['name'] as String,
                kind: FieldKind.of(r['field_kind']),
                choices: [for (final c in (r['choices'] as String).split('\n')) if (c.isNotEmpty) c],
                isOnPaper: r['on_paper'] == 1,
                isArchived: r['is_archived'] == 1,
              ),
      ];

  /// What kind a field is cannot change once something is typed in it.
  String saveCustomField(CustomField f) => _runInTransaction(() {
        final name = f.name.trim();
        if (name.isEmpty) throw const FinancialIntegrityException('Enter the name of the field.');
        final all = getCustomFields(record: f.record, includeArchived: true);
        if (all.any((x) => x.id != f.id && x.name.toLowerCase() == name.toLowerCase())) {
          throw FinancialIntegrityException('There is a field "$name" already.');
        }
        final choices = {for (final c in f.choices) if (c.trim().isNotEmpty) c.trim()};
        if (f.kind == FieldKind.choice && choices.length < 2) throw const FinancialIntegrityException('Type at least two choices.');
        final old = all.where((x) => x.id == f.id).firstOrNull;
        if (old != null && old.kind != f.kind && db.select('SELECT 1 FROM custom_values WHERE field_id = ? LIMIT 1;', [f.id]).isNotEmpty) {
          throw FinancialIntegrityException('"${old.name}" is already filled in, so it stays a ${old.kind.label.toLowerCase()} field. Add a new field instead.');
        }
        final id = old == null ? newUuid() : f.id;
        final row = <String, Object?>{
          'name': name, 'field_kind': f.kind.name, 'choices': choices.join('\n'), 'on_paper': f.isOnPaper ? 1 : 0, 'is_archived': f.isArchived ? 1 : 0, //
        };
        old == null
            ? _insertRow('custom_fields', {'id': id, 'record_kind': f.record.name, ...row, 'position': all.length, 'created_at': clock().toIso8601String()})
            : _updateRow('custom_fields', id, row);
        recordAuditEvent(eventType: 'FIELD_SAVED', summary: '${old == null ? 'Added' : 'Changed'} the field "$name"');
        return id;
      });

  /// Field id to value.
  Map<String, String> getCustomValues(String recordId) =>
      {for (final r in db.select('SELECT field_id, value FROM custom_values WHERE record_id = ?;', [recordId])) r['field_id'] as String: r['value'] as String};

  void setCustomValues(String recordId, Map<String, String> values) => _runInTransaction(() {
        final before = getCustomValues(recordId);
        final fields = {for (final f in getCustomFields(includeArchived: true)) f.id: f};
        for (final MapEntry(key: field, :value) in values.entries) {
          final f = fields[field], old = before[field] ?? '';
          if (f == null || old == value.trim()) continue;
          recordAuditEvent(
            eventType: 'FIELD_FILLED',
            summary: old.isEmpty ? '${f.name}: ${value.trim()}' : '${f.name}: $old, now ${value.trim().isEmpty ? 'empty' : value.trim()}',
            entityType: f.record.name,
            entityId: recordId,
          );
          value.trim().isEmpty
              ? db.execute('DELETE FROM custom_values WHERE field_id = ? AND record_id = ?;', [field, recordId])
              : db.execute(
                  'INSERT INTO custom_values (field_id, record_id, value) VALUES (?1, ?2, ?3) ON CONFLICT(field_id, record_id) DO UPDATE SET value = ?3;',
                  [field, recordId, value.trim()],
                );
        }
      });
}
