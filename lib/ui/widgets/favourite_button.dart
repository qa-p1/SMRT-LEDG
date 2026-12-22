import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/state/ledger_controller.dart';
import '../theme/app_theme.dart';
import 'common_widgets.dart';

/// The star that puts a party, an item or a report at the top of the search page.
class FavouriteButton extends StatelessWidget {
  /// "party:<id>", "item:<id>" or "report:<name>".
  final String record;
  const FavouriteButton(this.record, {super.key});

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    if (ctrl.isReadOnlySession) return const SizedBox.shrink();
    final on = ctrl.isFavourite(record);
    return IconButton(
      tooltip: on ? 'Not a favourite any more' : 'Make it a favourite',
      isSelected: on,
      onPressed: () => runWithFeedback(context, () => ctrl.setFavourite(record, !on)),
      icon: Icon(on ? Icons.star_rounded : LucideIcons.star, size: on ? 23 : 18, color: on ? context.colors.brass : null),
    );
  }
}
