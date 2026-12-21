import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/utils/date_helpers.dart';
import '../theme/app_theme.dart';

/// The frame of a sheet: a title, a close button and scrolling content.
class SheetBody extends StatelessWidget {
  final String title;
  final String? subtitle;
  final List<Widget> children;

  const SheetBody({super.key, required this.title, this.subtitle, required this.children});

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(22, 18, 22, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text(title, style: text.headlineSmall)),
              IconButton(
                tooltip: 'Close',
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(LucideIcons.x, size: 18),
              ),
            ],
          ),
          if (subtitle != null) Text(subtitle!, style: text.bodySmall),
          const SizedBox(height: 14),
          ...children,
        ],
      ),
    );
  }
}

/// A coloured note inside a sheet.
class SheetNote extends StatelessWidget {
  final String text;
  final IconData icon;
  final bool warning;

  const SheetNote(this.text, {super.key, this.icon = LucideIcons.info, this.warning = false});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: warning ? c.warningSoft : c.surfaceSubtle,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 16, color: warning ? c.warning : c.inkSecondary),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: TextStyle(fontSize: 12.5, height: 1.4, color: c.inkPrimary),
            ),
          ),
        ],
      ),
    );
  }
}

/// A date that opens the calendar. With [onCleared] it can also be emptied.
class DateButton extends StatelessWidget {
  final String label;
  final DateTime? date;
  final ValueChanged<DateTime> onPicked;
  final VoidCallback? onCleared;
  final DateTime? first;
  final DateTime? last;

  const DateButton({
    super.key,
    required this.label,
    required this.date,
    required this.onPicked,
    this.onCleared,
    this.first,
    this.last,
  });

  @override
  Widget build(BuildContext context) {
    final date = this.date;
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: () async {
        final from = first ?? DateTime(2000);
        final to = last ?? DateTime(DateTime.now().year + 20);
        var initial = date ?? DateTime.now();
        if (initial.isBefore(from)) initial = from;
        if (initial.isAfter(to)) initial = to;
        final picked = await showDatePicker(
          context: context,
          initialDate: initial,
          firstDate: from,
          lastDate: to,
        );
        if (picked != null) onPicked(picked);
      },
      child: InputDecorator(
        isEmpty: date == null,
        decoration: InputDecoration(
          labelText: label,
          suffixIcon: date != null && onCleared != null
              ? IconButton(
                  tooltip: 'Clear date',
                  onPressed: onCleared,
                  icon: const Icon(LucideIcons.x, size: 15),
                )
              : const Icon(LucideIcons.calendar, size: 16),
        ),
        child: date == null
            ? null
            : Text(
                DateHelpers.shortDate.format(date),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
      ),
    );
  }
}

/// Asks before something that matters. True only when the user agreed.
Future<bool> confirmAction(
  BuildContext context, {
  required String title,
  required String message,
  required String action,
  bool danger = false,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (dCtx) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dCtx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: danger
                ? FilledButton.styleFrom(backgroundColor: dCtx.colors.debit)
                : null,
            onPressed: () => Navigator.pop(dCtx, true),
            child: Text(action),
          ),
        ],
      ),
    ) ??
    false;

/// Fields that most people never need, folded away under a title.
class MoreOptions extends StatelessWidget {
  final String title;
  final bool initiallyOpen;
  final List<Widget> children;

  const MoreOptions({
    super.key,
    this.title = 'More options',
    this.initiallyOpen = false,
    required this.children,
  });

  @override
  Widget build(BuildContext context) => Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          title: Text(title, style: Theme.of(context).textTheme.titleSmall),
          initiallyExpanded: initiallyOpen,
          maintainState: true,
          tilePadding: EdgeInsets.zero,
          childrenPadding: const EdgeInsets.only(top: 6, bottom: 8),
          expandedCrossAxisAlignment: CrossAxisAlignment.start,
          children: children,
        ),
      );
}

/// Asks for one line of text. Null when it was cancelled.
Future<String?> askForText(
  BuildContext context, {
  required String title,
  required String label,
  String start = '',
  String action = 'Save',
}) =>
    showDialog<String>(
      context: context,
      builder: (_) => _TextDialog(title: title, label: label, start: start, action: action),
    );

class _TextDialog extends StatefulWidget {
  final String title, label, start, action;
  const _TextDialog({required this.title, required this.label, required this.start, required this.action});

  @override
  State<_TextDialog> createState() => _TextDialogState();
}

class _TextDialogState extends State<_TextDialog> {
  late final _text = TextEditingController(text: widget.start);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.title),
        content: TextField(
          controller: _text,
          autofocus: true,
          textCapitalization: TextCapitalization.sentences,
          decoration: InputDecoration(labelText: widget.label),
          onSubmitted: (v) => Navigator.pop(context, v.trim()),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, _text.text.trim()), child: Text(widget.action)),
        ],
      );
}
