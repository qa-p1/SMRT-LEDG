import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../core/constants/accounting_constants.dart';
import '../core/models/app_part.dart';
import '../core/state/ledger_controller.dart';
import 'app_section.dart';
import 'l10n/material.dart';
import 'report_menu.dart';
import 'screens/accounts_setup_screen.dart';
import 'screens/approvals_screen.dart';
import 'screens/assets_screen.dart';
import 'screens/attendance_screen.dart';
import 'screens/backups_screen.dart';
import 'screens/bank_screen.dart';
import 'screens/bill_editor_screen.dart';
import 'screens/bill_settings_screen.dart';
import 'screens/books_screen.dart';
import 'screens/cheques_screen.dart';
import 'screens/collect_today_screen.dart';
import 'screens/fast_entry_screen.dart';
import 'screens/health_screen.dart';
import 'screens/item_form_screen.dart';
import 'screens/journal_screen.dart';
import 'screens/loans_screen.dart';
import 'screens/month_end_screen.dart';
import 'screens/more_screen.dart';
import 'screens/staff_screen.dart';
import 'screens/transfer_screen.dart';
import 'sheets/app_parts_sheet.dart';
import 'sheets/custom_fields_sheet.dart';
import 'sheets/party_form_sheet.dart';
import 'sheets/payment_sheet.dart';
import 'sheets/profiles_and_branches_sheets.dart';
import 'sheets/quick_entry_sheet.dart';
import 'sheets/recurring_bill_sheet.dart';
import 'sheets/recurring_sheets.dart';
import 'widgets/bill_widgets.dart';
import 'widgets/common_widgets.dart';
import 'widgets/keys.dart';
import 'widgets/page_frame.dart';
import 'widgets/save_status_banner.dart';

/// Something the person can do or open by typing its name or pressing its keys.
class AppCommand {
  final String title;
  final IconData icon;

  /// Other words people use for it, for the search.
  final String words;
  final AppKeys? keys;
  final void Function(BuildContext context) run;
  const AppCommand(this.title, this.icon, this.run, {this.words = '', this.keys});

  bool matches(String text) {
    final all = '$title $words ${tr(title)}'.toLowerCase();
    return text.toLowerCase().split(RegExp(r'\s+')).every(all.contains);
  }
}

/// Keys on a computer. [main] is Ctrl, or Command on a Mac.
class AppKeys {
  final LogicalKeyboardKey key;
  final bool main;
  final bool shift;
  const AppKeys(this.key, {this.main = false, this.shift = false});

  static bool isApple(TargetPlatform p) => p == TargetPlatform.macOS || p == TargetPlatform.iOS;

  ShortcutActivator activator(TargetPlatform p) =>
      SingleActivator(key, control: main && !isApple(p), meta: main && isApple(p), shift: shift);

  String label(TargetPlatform p) => [
        if (main) isApple(p) ? '⌘' : 'Ctrl',
        if (shift) 'Shift',
        key.keyLabel.length == 1 ? key.keyLabel.toUpperCase() : key.keyLabel, //
      ].join(isApple(p) ? ' ' : '+');
}

/// Everything that can be done from anywhere, as far as the profile in use may do it. The keys for
/// entries are the ones of Tally: F4 to F9.
List<AppCommand> appCommands(LedgerController ctrl, {required void Function(AppSection) onOpen}) {
  void sheet(BuildContext context, Widget w) => showSmrtSheet<void>(context: context, builder: (_) => w);
  void page(BuildContext context, Widget w, [double width = 1000]) => openPage<void>(context, w, maxWidth: width);
  AppCommand entry(String title, IconData icon, VoucherType t, String words, [LogicalKeyboardKey? key]) =>
      AppCommand(title, icon, (c) => sheet(c, QuickEntrySheet(initialType: t)), words: words, keys: key == null ? null : AppKeys(key));
  const digits = [
    LogicalKeyboardKey.digit1, LogicalKeyboardKey.digit2, LogicalKeyboardKey.digit3, LogicalKeyboardKey.digit4,
    LogicalKeyboardKey.digit5, LogicalKeyboardKey.digit6, LogicalKeyboardKey.digit7, LogicalKeyboardKey.digit8,
    LogicalKeyboardKey.digit9, LogicalKeyboardKey.digit0, //
  ];
  final sections = [
    for (final s in AppSection.values)
      if (s != AppSection.more && isSectionOpen(ctrl, s)) s,
  ];

  return [
    if (ctrl.canCreate) ...[
      entry('You gave', LucideIcons.arrowUpRight, VoucherType.youGave, 'new entry credit udhaar lent goods party', LogicalKeyboardKey.f7),
      entry('You got', LucideIcons.arrowDownLeft, VoucherType.youGot, 'new entry received receipt payment party', LogicalKeyboardKey.f6),
      entry('Expense', LucideIcons.wallet, VoucherType.cashOut, 'new entry cash out payment spent cost kharcha', LogicalKeyboardKey.f5),
      entry('Other income', LucideIcons.badgeIndianRupee, VoucherType.cashIn, 'new entry cash in received'),
      entry('Move money', LucideIcons.arrowLeftRight, VoucherType.contra, 'new entry transfer contra bank deposit withdraw', LogicalKeyboardKey.f4),
      AppCommand('Many entries, quickly', LucideIcons.table2, (c) => page(c, const FastEntryScreen(), 1100),
          words: 'fast voucher entry keyboard table rows tally', keys: const AppKeys(LogicalKeyboardKey.keyE, main: true)),
      if (ctrl.shows(AppPart.bills)) for (final (type, name, about, icon) in kDocumentKinds)
        AppCommand(
          name,
          icon,
          (c) => openBillEditor(c, type: type),
          words: 'new make $about invoice',
          keys: switch (type) {
            VoucherType.saleInvoice => const AppKeys(LogicalKeyboardKey.f8),
            VoucherType.purchaseBill => const AppKeys(LogicalKeyboardKey.f9),
            _ => null,
          },
        ),
      AppCommand('Receive a payment', LucideIcons.handCoins, (c) => sheet(c, const PaymentSheet(received: true)), words: 'money in customer paid bill settle'),
      AppCommand('Pay a supplier', LucideIcons.banknoteArrowUp, (c) => sheet(c, const PaymentSheet(received: false)), words: 'money out paid bill settle'),
      AppCommand('New party', LucideIcons.userPlus, (c) => sheet(c, const PartyFormSheet()), words: 'add customer supplier'),
      if (ctrl.shows(AppPart.items)) AppCommand('New item', LucideIcons.packagePlus, (c) => page(c, const ItemFormScreen(), 860), words: 'add product service goods'),
    ],
    for (final (i, s) in sections.indexed)
      AppCommand(
        s == AppSection.tax && !ctrl.gstEnabled ? 'TDS and TCS' : s.label,
        s.icon,
        (_) => onOpen(s),
        words: 'open go to ${switch (s) {
          AppSection.overview => 'home dashboard',
          AppSection.parties => 'customers suppliers khata',
          AppSection.bills => 'invoices quotes orders',
          AppSection.counter => 'pos sell shop till',
          AppSection.items => 'products stock inventory',
          AppSection.cashbook => 'cash bank',
          AppSection.tax => 'gst gstr',
          AppSection.settings => 'password backup security language',
          _ => '',
        }}',
        keys: i < digits.length ? AppKeys(digits[i], main: true) : null,
      ),
    if (ctrl.canViewBalances) AppCommand('Collect today', LucideIcons.handCoins, (c) => page(c, const CollectTodayScreen()), words: 'remind overdue call visit'),
    AppCommand('Cheques', LucideIcons.banknote, (c) => page(c, const ChequesScreen()), words: 'deposit returned bounced'),
    if (ctrl.shows(AppPart.bills)) AppCommand('Recurring bills', LucideIcons.repeat, (c) => sheet(c, const RecurringBillsSheet()), words: 'subscription rent'),
    AppCommand('Recurring entries and templates', LucideIcons.calendarSync, (c) => sheet(c, const RecurringAndTemplatesSheet()), words: 'daily milk'),
    if (showsStaff(ctrl)) ...[
      AppCommand('Staff and pay', LucideIcons.idCard, (c) => page(c, const StaffScreen()), words: 'employees salary advance worker'),
      AppCommand('Attendance', LucideIcons.calendarCheck, (c) => page(c, const AttendanceScreen()), words: 'staff present absent leave haziri'),
      AppCommand('Payslips', LucideIcons.receiptIndianRupee, (c) => page(c, const PayMonthScreen()), words: 'staff salary pf esi payroll'),
    ],
    if (isSectionOpen(ctrl, AppSection.books)) ...[
      AppCommand('Bank statements', LucideIcons.landmark, (c) => page(c, const BankScreen()), words: 'reconcile match import'),
      AppCommand('Assets', LucideIcons.truck, (c) => page(c, const AssetsScreen()), words: 'depreciation machine van'),
      AppCommand('Loans', LucideIcons.handCoins, (c) => page(c, const LoansScreen()), words: 'emi instalment interest'),
      AppCommand('Month end', LucideIcons.calendarClock, (c) => page(c, const MonthEndScreen()), words: 'prepaid accrued depreciation'),
      AppCommand('Journal entries', LucideIcons.squarePen, (c) => page(c, const JournalScreen()), words: 'voucher contra several lines'),
      AppCommand('Chart of accounts', LucideIcons.listTree, (c) => page(c, const ChartOfAccountsScreen()), words: 'ledger capital drawings partner'),
      AppCommand('Categories', LucideIcons.tags, (c) => page(c, const CategoriesScreen()), words: 'kinds of expense income'),
      AppCommand('Cost centres', LucideIcons.folderKanban, (c) => page(c, const CostCentresScreen()), words: 'project shop'),
      AppCommand('Small suppliers', LucideIcons.clockAlert, openMsmeBills, words: 'msme 45 days'),
    ],
    if (ctrl.canApprove) AppCommand('Approvals', LucideIcons.badgeCheck, (c) => page(c, const ApprovalsScreen()), words: 'expenses wait yes'),
    for (final (group, icon, links) in reportMenu(ctrl, onOpenTax: () => onOpen(AppSection.tax)))
      for (final r in links) AppCommand(r.title, icon, r.open, words: 'report $group'),
    if (ctrl.canManageSettings)
      AppCommand('Parts of the app', LucideIcons.layoutGrid, (c) => sheet(c, const AppPartsSheet()), words: 'hide show module inventory payroll staff counter'),
    if (ctrl.canManageSettings)
      AppCommand('Your own fields', LucideIcons.textCursorInput, (c) => sheet(c, const CustomFieldsSheet()), words: 'custom extra details licence'),
    if (ctrl.canManageSettings)
      AppCommand('Bills and GST settings', LucideIcons.printer, (c) => page(c, const BillSettingsScreen()), words: 'paper numbers rates printer logo signature'),
    if (ctrl.isOwner) AppCommand('Backups', LucideIcons.archiveRestore, (c) => page(c, const BackupsScreen(), 760), words: 'restore copy'),
    if (ctrl.canImport || ctrl.canExport)
      AppCommand('Import and export', LucideIcons.arrowDownUp, (c) => page(c, const TransferScreen(), 760), words: 'tally khatabook vyapar excel csv zip'),
    if (ctrl.isOwner) AppCommand('Health check', LucideIcons.heartPulse, (c) => page(c, const HealthScreen(), 760), words: 'repair problems balance'),
    AppCommand(ctrl.privacyMode ? 'Show amounts' : 'Hide amounts', ctrl.privacyMode ? LucideIcons.eye : LucideIcons.eyeOff,
        (_) => ctrl.togglePrivacyMode(), words: 'privacy', keys: const AppKeys(LogicalKeyboardKey.keyH, main: true, shift: true)),
    AppCommand('Light or dark', LucideIcons.sunMoon,
        (c) => ctrl.setThemeMode(Theme.of(c).brightness == Brightness.dark ? ThemeMode.light : ThemeMode.dark), words: 'theme night'),
    AppCommand('Switch business', LucideIcons.building2, QuickVaultSwitcherSheet.show, words: 'open another file company'),
    AppCommand('Lock', LucideIcons.lock, lockWithCare, words: 'close file exit', keys: const AppKeys(LogicalKeyboardKey.keyL, main: true, shift: true)),
    AppCommand('Keyboard shortcuts', LucideIcons.keyboard, (c) => sheet(c, ShortcutsSheet(ctrl)), words: 'keys help',
        keys: const AppKeys(LogicalKeyboardKey.f1)),
  ];
}

/// The keys that work, so that nobody has to know them by heart.
class ShortcutsSheet extends StatelessWidget {
  final LedgerController ctrl;
  const ShortcutsSheet(this.ctrl, {super.key});

  static const find = AppKeys(LogicalKeyboardKey.keyK, main: true);
  static const save = AppKeys(LogicalKeyboardKey.enter, main: true);

  @override
  Widget build(BuildContext context) {
    final p = Theme.of(context).platform;
    return ShortcutList([
      ('Search and do anything', find.label(p)),
      ('Save what you are typing', save.label(p)),
      ('Close', 'Esc'),
      for (final c in appCommands(ctrl, onOpen: (_) {}))
        if (c.keys case final k? when k.key != LogicalKeyboardKey.f1) (c.title, k.label(p)),
    ]);
  }
}
