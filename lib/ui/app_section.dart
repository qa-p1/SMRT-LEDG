import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

/// The main parts of the app. A phone shows the first four at the bottom and the rest under "More".
enum AppSection {
  overview('Overview', LucideIcons.layoutDashboard),
  parties('Parties', LucideIcons.users),
  bills('Bills', LucideIcons.receiptText),
  counter('Counter', LucideIcons.store),
  items('Items', LucideIcons.package),
  cashbook('Cashbook', LucideIcons.wallet),
  books('Accounts', LucideIcons.bookOpenCheck),
  reports('Reports', LucideIcons.chartColumn),
  tax('GST returns', LucideIcons.landmark),
  settings('Settings', LucideIcons.settings),
  more('More', LucideIcons.menu);

  final String label;
  final IconData icon;
  const AppSection(this.label, this.icon);

  static const onPhone = [overview, parties, bills, cashbook, more];
}
