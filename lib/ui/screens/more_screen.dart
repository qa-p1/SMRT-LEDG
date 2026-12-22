import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/models/app_part.dart';
import '../../core/state/ledger_controller.dart';
import '../app_section.dart';
import '../sheets/recurring_bill_sheet.dart';
import '../sheets/recurring_sheets.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';
import '../widgets/page_frame.dart';
import 'approvals_screen.dart';
import 'bill_settings_screen.dart';
import 'cheques_screen.dart';
import 'collect_today_screen.dart';
import 'staff_screen.dart';

/// What does not fit in the bar at the bottom of a phone.
class MoreScreen extends StatelessWidget {
  final ValueChanged<AppSection> onOpen;
  const MoreScreen({super.key, required this.onOpen});

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final c = context.colors;
    Widget row(IconData icon, String title, String about, VoidCallback onTap) => ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 14),
          leading: Icon(icon, size: 20, color: c.brand),
          title: Text(title),
          subtitle: Text(about),
          trailing: const Icon(LucideIcons.chevronRight, size: 16),
          onTap: onTap,
        );
    void sheet(Widget s) => showSmrtSheet<void>(context: context, builder: (_) => s);
    Widget group(List<Widget> rows) => rows.isEmpty ? const SizedBox.shrink() : Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: SmrtSurface(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(children: rows),
          ),
        );

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 40),
      children: [
        group([
          if (isSectionOpen(ctrl, AppSection.counter))
            row(LucideIcons.store, 'Counter', 'Sell quickly over the counter, count the cash',
                () => onOpen(AppSection.counter)),
          if (ctrl.shows(AppPart.items)) row(LucideIcons.package, 'Items and stock', 'Prices, what is left, godowns, labels',
              () => onOpen(AppSection.items)),
        ]),
        group([
          if (showsStaff(ctrl))
            row(LucideIcons.idCard, 'Staff and pay', 'Attendance, advances, payslips, PF and ESI',
                () => openPage<void>(context, const StaffScreen())),
          if (isSectionOpen(ctrl, AppSection.books))
            row(LucideIcons.bookOpenCheck, 'Accounts', 'Bank statements, assets, loans, month end, journal',
                () => onOpen(AppSection.books)),
          row(LucideIcons.chartColumn, 'Reports', 'Day book, sales, who owes what, profit, your own',
              () => onOpen(AppSection.reports)),
          if (showsTax(ctrl))
            row(LucideIcons.landmark, ctrl.gstEnabled ? 'GST returns' : 'TDS and TCS',
                ctrl.gstEnabled ? 'GSTR-1, GSTR-3B, GSTR-2B, TDS and TCS' : 'Tax kept back or collected',
                () => onOpen(AppSection.tax)),
        ]),
        group([
          if (ctrl.canViewBalances)
            row(LucideIcons.handCoins, 'Collect today', 'Who to call or visit',
                () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const CollectTodayScreen()))),
          row(LucideIcons.banknote, 'Cheques', 'To deposit, at the bank, returned',
              () => openPage<void>(context, const ChequesScreen())),
          if (ctrl.shows(AppPart.bills)) row(LucideIcons.repeat, 'Recurring bills', 'Rent, subscriptions, contracts',
              () => sheet(const RecurringBillsSheet())),
          row(LucideIcons.calendarSync, 'Recurring entries and templates', 'Daily milk, monthly expenses',
              () => sheet(const RecurringAndTemplatesSheet())),
        ]),
        if (!ctrl.canUseBooks && (ctrl.canApprove || ctrl.pendingExpenses(onlyWaiting: false).isNotEmpty))
          group([
            row(LucideIcons.badgeCheck, 'Approvals', 'Expenses that wait for a yes',
                () => openPage<void>(context, const ApprovalsScreen())),
          ]),
        group([
          if (ctrl.canManageSettings)
            row(LucideIcons.printer, 'Bills and GST', 'Paper, numbers, rates, extra fields',
                () => openPage<void>(context, const BillSettingsScreen())),
          row(LucideIcons.settings, 'Settings', 'Your file, backup, people, security',
              () => onOpen(AppSection.settings)),
        ]),
      ],
    );
  }
}

bool showsStaff(LedgerController ctrl) => ctrl.canUseBooks && ctrl.shows(AppPart.staff);

/// Whether the profile in use has this part of the app at all.
bool isSectionOpen(LedgerController ctrl, AppSection s) => switch (s) {
      AppSection.tax => showsTax(ctrl),
      AppSection.bills => ctrl.shows(AppPart.bills),
      AppSection.items => ctrl.shows(AppPart.items),
      AppSection.counter => ctrl.canCreate && ctrl.shows(AppPart.counter),
      AppSection.books => ctrl.canUseBooks && ctrl.shows(AppPart.accounts),
      _ => true,
    };

/// TDS and TCS also exist without GST, but only an accountant looks for them there.
bool showsTax(LedgerController ctrl) =>
    ctrl.canViewBusinessTotals && (ctrl.gstEnabled || ctrl.accountingMode.name == 'accountant');
