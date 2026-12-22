import 'package:flutter/material.dart';

import '../../core/models/app_part.dart';
import '../../core/state/ledger_controller.dart';
import '../widgets/common_widgets.dart';
import '../widgets/sheet_parts.dart';

/// Hides what this business does not need, and shows what it does.
class AppPartsSheet extends StatelessWidget {
  const AppPartsSheet({super.key});

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    return SheetBody(
      title: 'Parts of the app',
      subtitle: 'What you hide keeps everything that is in it. It counts for everybody who uses this file.',
      children: [
        for (final p in AppPart.values)
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            title: Text(p.label),
            subtitle: Text(p.needs.every(ctrl.shows) ? p.about : 'Needs ${p.needs.map((n) => n.label).join(' and ')}'),
            value: ctrl.shows(p),
            onChanged: p.needs.every(ctrl.shows) ? (v) => runWithFeedback(context, () => ctrl.setShown(p, v)) : null,
          ),
      ],
    );
  }
}
