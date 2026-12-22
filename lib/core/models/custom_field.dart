enum FieldKind {
  text('Text'),
  number('Number'),
  date('Date'),
  yesNo('Yes or no'),
  choice('One of a list');

  final String label;
  const FieldKind(this.label);
  static FieldKind of(Object? name) => values.where((k) => k.name == name).firstOrNull ?? text;
}

/// What a field the person made up belongs to. Fields of bills are in the bill settings.
enum RecordKind {
  party('Parties'),
  item('Items');

  final String label;
  const RecordKind(this.label);
}

/// A field the person made up, such as the drug licence of a customer.
class CustomField {
  final String id;
  final RecordKind record;
  final String name;
  final FieldKind kind;
  final List<String> choices;

  /// Printed with the customer on their bills.
  final bool isOnPaper;
  final bool isArchived;
  const CustomField({
    this.id = '',
    required this.record,
    required this.name,
    this.kind = FieldKind.text,
    this.choices = const [],
    this.isOnPaper = false,
    this.isArchived = false,
  });
}
