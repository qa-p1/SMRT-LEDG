import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../theme/app_theme.dart';
import 'keys.dart';
import 'sheet_parts.dart';

/// Opens a [PageFrame]: a full page on a phone, a large window in the middle on a wide screen.
/// Tapping beside the window does not close it, because these pages hold typing.
Future<T?> openPage<T>(BuildContext context, Widget page, {double maxWidth = 860}) {
  final size = MediaQuery.sizeOf(context);
  if (size.width < 720) {
    return Navigator.of(context).push<T>(MaterialPageRoute<T>(builder: (_) => page));
  }
  return showDialog<T>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => Dialog(
      backgroundColor: ctx.colors.canvas,
      surfaceTintColor: Colors.transparent,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: ctx.colors.border),
      ),
      insetPadding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth, maxHeight: size.height * 0.92),
        child: page,
      ),
    ),
  );
}

/// A page with a title, scrolling content and, optionally, a bar with the main buttons at the bottom.
class PageFrame extends StatelessWidget {
  final String title;
  final String? subtitle;
  final List<Widget> actions;
  final List<Widget> children;
  final Widget? bottom;

  /// Asked before the page closes while this is true.
  final bool hasUnsavedTyping;

  /// What Ctrl+Enter does. Null while there is nothing to save.
  final VoidCallback? onSave;

  const PageFrame({
    super.key,
    required this.title,
    this.subtitle,
    this.actions = const [],
    required this.children,
    this.bottom,
    this.hasUnsavedTyping = false,
    this.onSave,
  });

  Future<void> _close(BuildContext context) async {
    if (hasUnsavedTyping) {
      final leave = await confirmAction(
        context,
        title: 'Close without saving?',
        message: 'What you typed here will be lost.',
        action: 'Close',
        danger: true,
      );
      if (!leave || !context.mounted) return;
    }
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final text = Theme.of(context).textTheme;
    return PopScope(
      canPop: !hasUnsavedTyping,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_close(context));
      },
      child: KeyBindings(
        keys: {const SingleActivator(LogicalKeyboardKey.escape): () => unawaited(_close(context))},
        child: SaveKeys(
          onSave: onSave,
          child: Scaffold(
        backgroundColor: c.canvas,
        appBar: AppBar(
          backgroundColor: c.surface,
          surfaceTintColor: Colors.transparent,
          automaticallyImplyLeading: false,
          leading: IconButton(
            tooltip: 'Close',
            onPressed: () => unawaited(_close(context)),
            icon: const Icon(LucideIcons.x, size: 19),
          ),
          titleSpacing: 0,
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: text.titleMedium, maxLines: 1, overflow: TextOverflow.ellipsis),
              if (subtitle != null)
                Text(subtitle!, style: text.bodySmall, maxLines: 1, overflow: TextOverflow.ellipsis),
            ],
          ),
          actions: [...actions, const SizedBox(width: 6)],
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(1),
            child: Divider(height: 1, color: c.border),
          ),
        ),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          children: children,
        ),
        bottomNavigationBar: bottom == null
            ? null
            : Container(
                padding: EdgeInsets.fromLTRB(16, 10, 16, 10 + MediaQuery.paddingOf(context).bottom),
                decoration: BoxDecoration(
                  color: c.surface,
                  border: Border(top: BorderSide(color: c.border)),
                ),
                child: bottom,
              ),
          ),
        ),
      ),
    );
  }
}

/// A label with its value at the right, as in a list of totals.
class AmountRow extends StatelessWidget {
  final String label;
  final String value;
  final bool strong;
  final Color? color;

  const AmountRow(this.label, this.value, {super.key, this.strong = false, this.color});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: strong
                    ? Theme.of(context).textTheme.titleMedium
                    : TextStyle(fontSize: 13, color: context.colors.inkSecondary),
              ),
            ),
            const SizedBox(width: 10),
            Text(
              value,
              style: SmrtTheme.numeric(
                size: strong ? 18 : 13.5,
                weight: strong ? FontWeight.w700 : FontWeight.w600,
                color: color ?? (strong ? context.colors.brand : null),
              ),
            ),
          ],
        ),
      );
}

/// Two fields next to each other, or below each other when there is no room.
class FieldRow extends StatelessWidget {
  final List<Widget> children;
  final double minWidth;
  const FieldRow({super.key, required this.children, this.minWidth = 150});

  @override
  Widget build(BuildContext context) => children.isEmpty
      ? const SizedBox.shrink()
      : LayoutBuilder(
        builder: (context, box) {
          final perRow = (box.maxWidth / (minWidth + 10)).floor().clamp(1, children.length);
          final width = (box.maxWidth - 10 * (perRow - 1)) / perRow;
          return Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [for (final w in children) SizedBox(width: width.floorToDouble(), child: w)],
          );
        },
      );
}
