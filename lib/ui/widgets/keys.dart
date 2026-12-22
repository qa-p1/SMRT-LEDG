import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../commands.dart';
import '../theme/app_theme.dart';
import 'sheet_parts.dart';

/// Keys that work while this page is in front, whatever on it has the cursor.
class KeyBindings extends StatefulWidget {
  final Map<ShortcutActivator, VoidCallback> keys;
  final Widget child;
  const KeyBindings({super.key, required this.keys, required this.child});

  @override
  State<KeyBindings> createState() => _KeyBindingsState();
}

class _KeyBindingsState extends State<KeyBindings> {
  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    super.dispose();
  }

  bool _onKey(KeyEvent e) {
    if (e is! KeyDownEvent || !mounted || !(ModalRoute.of(context)?.isCurrent ?? true)) return false;
    for (final MapEntry(key: activator, value: action) in widget.keys.entries) {
      if (activator.accepts(e, HardwareKeyboard.instance)) {
        action();
        return true;
      }
    }
    return false;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Ctrl+Enter or Ctrl+S (Command on a Mac) saves the form that is open.
class SaveKeys extends StatelessWidget {
  /// Null while it cannot be saved.
  final VoidCallback? onSave;
  final Widget child;
  const SaveKeys({super.key, required this.onSave, required this.child});

  @override
  Widget build(BuildContext context) {
    final p = Theme.of(context).platform;
    final save = onSave;
    return KeyBindings(
      keys: save == null
          ? const {}
          : {
              ShortcutsSheet.save.activator(p): save,
              const AppKeys(LogicalKeyboardKey.keyS, main: true).activator(p): save,
            },
      child: child,
    );
  }
}

class ShortcutList extends StatelessWidget {
  final List<(String what, String keys)> rows;
  const ShortcutList(this.rows, {super.key});

  @override
  Widget build(BuildContext context) => SheetBody(
        title: 'Keyboard shortcuts',
        children: [
          for (final (what, keys) in rows)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Row(children: [Expanded(child: Text(what)), const SizedBox(width: 12), KeyCap(keys)]),
            ),
        ],
      );
}

class KeyCap extends StatelessWidget {
  final String keys;
  const KeyCap(this.keys, {super.key});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: c.surfaceSubtle,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: c.border),
      ),
      child: Text(keys, style: SmrtTheme.mono(size: 11, color: c.inkSecondary)),
    );
  }
}
