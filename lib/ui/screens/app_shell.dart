import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/constants/accounting_constants.dart';
import '../../core/models/app_part.dart';
import '../../core/state/ledger_controller.dart';
import '../sheets/profiles_and_branches_sheets.dart';
import '../sheets/quick_entry_sheet.dart';
import '../app_section.dart';
import '../commands.dart';
import '../theme/app_theme.dart';
import '../widgets/bill_widgets.dart';
import '../widgets/common_widgets.dart';
import '../widgets/keys.dart';
import '../widgets/page_frame.dart';
import '../widgets/save_status_banner.dart';
import 'bill_editor_screen.dart';
import 'bill_settings_screen.dart';
import 'bills_screen.dart';
import 'cashbook_screen.dart';
import 'counter_cart.dart';
import 'counter_screen.dart';
import 'find_screen.dart';
import 'gst_screen.dart';
import 'item_form_screen.dart';
import 'items_screen.dart';
import 'more_screen.dart';
import 'books_screen.dart';
import 'overview_screen.dart';
import 'parties_screen.dart';
import 'party_detail_screen.dart';
import 'reports_screen.dart';
import 'vault_settings_screen.dart';

/// Adaptive Cross-Platform Shell with live Save Status chip, Unsaved-to-Original banner,
/// v1→v2 Upgrade prompt, Conflict Resolution dialog, and Privacy Mode toggle (§3.3, §3.4).
class AppShell extends StatefulWidget {
  const AppShell({super.key});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  AppSection _section = AppSection.overview;
  String? _jumpPartyId;
  final _cart = CounterCart();

  @override
  void dispose() {
    _cart.dispose();
    super.dispose();
  }

  void _open(AppSection section) => setState(() => _section = section);

  /// On a wide screen everything is in the list at the side, so there is no "More".
  List<AppSection> _sectionsAtTheSide(LedgerController ctrl) => [
        for (final s in AppSection.values)
          if (s != AppSection.more && isSectionOpen(ctrl, s)) s,
      ];

  Future<void> _find() => FindScreen.open(context, onOpen: _open, onOpenParty: _openPartyFromOverview);

  Map<ShortcutActivator, VoidCallback> _keys(LedgerController ctrl) {
    final p = Theme.of(context).platform;
    return {
      ShortcutsSheet.find.activator(p): _find,
      const AppKeys(LogicalKeyboardKey.keyF, main: true).activator(p): _find,
      for (final c in appCommands(ctrl, onOpen: _open))
        // The counter has its own meaning for the F keys.
        if (c.keys case final k? when _section != AppSection.counter || k.main) k.activator(p): () => c.run(context),
    };
  }

  String _titleOf(AppSection s, LedgerController ctrl) =>
      s == AppSection.tax && !ctrl.gstEnabled ? 'TDS and TCS' : s.label;

  void _openPartyFromOverview(String partyId) {
    LedgerScope.of(context).noteOpenedRecord('party:$partyId');
    if (MediaQuery.sizeOf(context).width >= 860) {
      setState(() {
        _jumpPartyId = partyId;
        _section = AppSection.parties;
      });
    } else {
      Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => PartyDetailScreen(partyId: partyId)),
      );
    }
  }

  Widget _buildActiveScreen() => switch (_section) {
        AppSection.overview => OverviewScreen(onOpen: _open, onOpenParty: _openPartyFromOverview),
        AppSection.parties => PartiesScreen(initialSelectedPartyId: _jumpPartyId),
        AppSection.bills => const BillsScreen(),
        AppSection.counter => CounterScreen(cart: _cart),
        AppSection.items => const ItemsScreen(),
        AppSection.cashbook => const CashbookScreen(),
        AppSection.books => const BooksScreen(),
        AppSection.reports => ReportsScreen(onOpenTax: () => _open(AppSection.tax)),
        AppSection.tax => const GstScreen(),
        AppSection.settings => const VaultSettingsScreen(),
        AppSection.more => MoreScreen(onOpen: _open),
      };

  Widget _buildSaveStatusChip(BuildContext context, LedgerController ctrl) {
    final c = context.colors;
    switch (ctrl.saveStatus) {
      case VaultSaveStatus.saving:
        return StatusTag(
          label: 'Saving…',
          fg: c.brand,
          bg: c.brandSoft,
          icon: LucideIcons.loader,
        );
      case VaultSaveStatus.readOnly:
        return StatusTag(
          label: 'Read-Only',
          fg: c.warning,
          bg: c.warningSoft,
          icon: LucideIcons.eye,
        );
      case VaultSaveStatus.unsavedToOriginal:
        return StatusTag(
          label: 'Export Needed',
          fg: c.warning,
          bg: c.warningSoft,
          icon: LucideIcons.download,
        );
      case VaultSaveStatus.conflict:
        return StatusTag(
          label: 'Not saved',
          fg: c.debit,
          bg: c.debitSoft,
          icon: LucideIcons.triangleAlert,
        );
      case VaultSaveStatus.failed:
        return StatusTag(
          label: 'Not saved',
          fg: c.debit,
          bg: c.debitSoft,
          icon: LucideIcons.triangleAlert,
        );
      case VaultSaveStatus.saved:
        final at = ctrl.lastSavedAt;
        return StatusTag(
          label: at == null ? 'Saved' : 'Saved ${DateFormat.jm().format(at)}',
          fg: c.credit,
          bg: c.creditSoft,
          icon: LucideIcons.check,
        );
    }
  }

  @override
  Widget build(BuildContext context) => KeyBindings(keys: _keys(LedgerScope.of(context)), child: _build(context));

  Widget _build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final c = context.colors;
    final width = MediaQuery.sizeOf(context).width;
    final isDesktop = width >= 1080;
    final isTablet = width >= 720 && width < 1080;
    if (!isSectionOpen(ctrl, _section)) _section = AppSection.overview;
    if (width >= 720 && _section == AppSection.more) _section = AppSection.overview;
    final atTheSide = _sectionsAtTheSide(ctrl);

    if (isDesktop) {
      return Scaffold(
        backgroundColor: c.canvas,
        body: Row(
          children: [
            _buildDesktopSidebar(context, ctrl),
            VerticalDivider(width: 1, color: c.border),
            Expanded(
              child: Column(
                children: [
                  _buildTopBar(context, ctrl, showTitle: false),
                  const Divider(height: 1),
                  const SaveStatusBanners(),
                  Expanded(child: _buildActiveScreen()),
                ],
              ),
            ),
          ],
        ),
      );
    }

    if (isTablet) {
      return Scaffold(
        backgroundColor: c.canvas,
        body: Row(
          children: [
            NavigationRail(
              scrollable: true,
              backgroundColor: c.surface,
              indicatorColor: c.brandSoft,
              selectedIconTheme: IconThemeData(color: c.brand),
              selectedIndex: atTheSide.indexOf(_section),
              onDestinationSelected: (i) => _open(atTheSide[i]),
              labelType: NavigationRailLabelType.all,
              leading: const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: SmrtBrandMark(size: 38, borderRadius: 10),
              ),
              destinations: [
                for (final n in atTheSide)
                  NavigationRailDestination(icon: Icon(n.icon, size: 20), label: Text(_titleOf(n, ctrl))),
              ],
            ),
            VerticalDivider(width: 1, color: c.border),
            Expanded(
              child: Column(
                children: [
                  _buildTopBar(context, ctrl, showTitle: true),
                  const Divider(height: 1),
                  const SaveStatusBanners(),
                  Expanded(child: _buildActiveScreen()),
                ],
              ),
            ),
          ],
        ),
      );
    }

    // The back button of an Android phone goes up one step before it leaves the app.
    return PopScope(
      canPop: _section == AppSection.overview,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _open(_bottomIndex(ctrl) == 4 && _section != AppSection.more ? AppSection.more : AppSection.overview);
      },
      child: _buildPhone(context, ctrl),
    );
  }

  /// What is hidden is not in the bar. Reports take the place of bills.
  List<AppSection> _onPhone(LedgerController ctrl) => [
        for (final s in AppSection.onPhone) isSectionOpen(ctrl, s) ? s : AppSection.reports,
      ];

  int _bottomIndex(LedgerController ctrl) {
    final i = _onPhone(ctrl).indexOf(_section);
    return i < 0 ? AppSection.onPhone.length - 1 : i;
  }

  Widget _buildPhone(BuildContext context, LedgerController ctrl) {
    final c = context.colors;
    return Scaffold(
      backgroundColor: c.canvas,
      appBar: AppBar(
        backgroundColor: c.surface,
        surfaceTintColor: Colors.transparent,
        titleSpacing: 14,
        title: Row(
          children: [
            const SmrtBrandMark(size: 30, borderRadius: 8),
            const SizedBox(width: 10),
            Expanded(
              child: InkWell(
                onTap: () => QuickVaultSwitcherSheet.show(context),
                child: ConstrainedBox(constraints: const BoxConstraints(minHeight: 48), child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          ctrl.profile.businessName,
                          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      Icon(LucideIcons.chevronDown, size: 14, color: c.inkMuted),
                    ],
                  ),
                  Text(
                    switch (ctrl.saveStatus) {
                      VaultSaveStatus.saving => 'Saving…',
                      VaultSaveStatus.failed || VaultSaveStatus.conflict => 'Not saved',
                      VaultSaveStatus.unsavedToOriginal => 'Export needed',
                      VaultSaveStatus.readOnly => 'Read only',
                      VaultSaveStatus.saved => _titleOf(_section, ctrl),
                    },
                    style: TextStyle(
                      fontSize: 11,
                      color: switch (ctrl.saveStatus) {
                        VaultSaveStatus.failed || VaultSaveStatus.conflict => c.debit,
                        VaultSaveStatus.unsavedToOriginal => c.warning,
                        _ => c.inkMuted,
                      },
                    ),
                  ),
                ],
              ))),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Search',
            onPressed: _find,
            icon: Icon(LucideIcons.search, size: 18, color: c.inkSecondary),
          ),
          IconButton(
            tooltip: ctrl.privacyMode ? 'Show Amounts' : 'Privacy Mode',
            onPressed: ctrl.togglePrivacyMode,
            icon: Icon(
              ctrl.privacyMode ? LucideIcons.eyeOff : LucideIcons.eye,
              size: 18,
              color: ctrl.privacyMode ? c.brass : c.inkSecondary,
            ),
          ),
          if (ctrl.profiles.length > 1)
            IconButton(
              tooltip: 'Switch profile',
              onPressed: ctrl.leaveProfile,
              icon: Icon(LucideIcons.users, size: 18, color: c.inkSecondary),
            ),
          IconButton(
            tooltip: 'Lock',
            onPressed: () => lockWithCare(context),
            icon: Icon(LucideIcons.lock, size: 18, color: c.inkSecondary),
          ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Divider(height: 1, color: c.border),
        ),
      ),
      body: Column(
        children: [
          const SaveStatusBanners(),
          Expanded(child: _buildActiveScreen()),
        ],
      ),
      floatingActionButton: ctrl.canCreate && _section == AppSection.bills
          ? FloatingActionButton.extended(
              backgroundColor: c.brand,
              foregroundColor: c.brandOn,
              elevation: 2,
              onPressed: () => chooseAndMakeDocument(context),
              icon: const Icon(LucideIcons.plus, size: 18),
              label: const Text('Bill'),
            )
          : ctrl.canCreate && _section == AppSection.items
          ? FloatingActionButton.extended(
              backgroundColor: c.brand,
              foregroundColor: c.brandOn,
              elevation: 2,
              onPressed: () => openPage<String>(context, const ItemFormScreen()),
              icon: const Icon(LucideIcons.plus, size: 18),
              label: const Text('Item'),
            )
          : ctrl.canCreate && AppSection.onPhone.take(4).contains(_section)
          ? FloatingActionButton.extended(
              backgroundColor: c.brand,
              foregroundColor: c.brandOn,
              elevation: 2,
              onPressed: () => showSmrtSheet(
                context: context,
                builder: (_) => QuickEntrySheet(
                  initialType: _section == AppSection.cashbook
                      ? VoucherType.cashOut
                      : VoucherType.youGave,
                ),
              ),
              icon: const Icon(LucideIcons.plus, size: 18),
              label: const Text('Entry'),
            )
          : null,
      bottomNavigationBar: Container(
        decoration: BoxDecoration(
          color: c.surface,
          border: Border(top: BorderSide(color: c.border)),
        ),
        child: MediaQuery.withClampedTextScaling(maxScaleFactor: 1.15, child: NavigationBar(
          height: 64,
          backgroundColor: c.surface,
          indicatorColor: c.brandSoft,
          selectedIndex: _bottomIndex(ctrl),
          onDestinationSelected: (i) => _open(_onPhone(ctrl)[i]),
          labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
          destinations: [
            for (final n in _onPhone(ctrl))
              NavigationDestination(
                icon: Icon(n.icon, size: 20, color: c.inkSecondary),
                selectedIcon: Icon(n.icon, size: 20, color: c.brand),
                label: n.label,
              ),
          ],
        )),
      ),
    );
  }

  Widget _buildDesktopSidebar(BuildContext context, LedgerController ctrl) {
    final c = context.colors;
    return Container(
      width: 256,
      color: c.surface,
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const SmrtBrandMark(size: 38, borderRadius: 10),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'SMRT Ledger',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.3,
                      ),
                    ),
                    Text(
                      'Private and offline',
                      style: SmrtTheme.mono(size: 10, color: c.inkMuted),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),

          if (ctrl.canCreate) SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: () => showSmrtSheet(
                context: context,
                builder: (_) => const QuickEntrySheet(),
              ),
              icon: const Icon(LucideIcons.plus, size: 17),
              label: const Text('New Ledger Entry'),
            ),
          ),
          const SizedBox(height: 18),

          Expanded(
            child: ListView(
              padding: EdgeInsets.zero,
              children: [
          ..._sectionsAtTheSide(ctrl).map((item) {
            final active = _section == item;
            return Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Material(
                color: active ? c.brandSoft : Colors.transparent,
                borderRadius: BorderRadius.circular(10),
                child: InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: () => _open(item),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 11,
                    ),
                    child: Row(
                      children: [
                        Icon(
                          item.icon,
                          size: 18,
                          color: active ? c.brand : c.inkSecondary,
                        ),
                        const SizedBox(width: 11),
                        Text(
                          _titleOf(item, ctrl),
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight:
                                active ? FontWeight.w700 : FontWeight.w500,
                            color: active ? c.brand : c.inkPrimary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          }),
              ],
            ),
          ),
          const SizedBox(height: 10),
          SmrtSurface(
            color: c.surfaceElevated,
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(LucideIcons.lockKeyhole, size: 14, color: c.credit),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        ctrl.activeVaultRef?.fileName ?? 'vault.smrtledg',
                        style: SmrtTheme.mono(size: 11, color: c.inkPrimary),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                _buildSaveStatusChip(context, ctrl),
                if (ctrl.profiles.length > 1) ...[
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Using now: ${ctrl.activeProfile?.name ?? ""}',
                          style: Theme.of(context).textTheme.bodySmall,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      IconButton(
                        tooltip: 'Switch profile',
                        onPressed: ctrl.leaveProfile,
                        icon: Icon(LucideIcons.users, size: 16, color: c.inkSecondary),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                    ),
                    onPressed: () => lockWithCare(context),
                    icon: const Icon(LucideIcons.lock, size: 14),
                    label: const Text('Lock'),
                  ),
                ),
                const SizedBox(height: 6),
                SizedBox(
                  width: double.infinity,
                  child: TextButton.icon(
                    onPressed: () => QuickVaultSwitcherSheet.show(context),
                    icon: const Icon(LucideIcons.arrowLeftRight, size: 14),
                    label: const Text('Switch business'),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTopBar(
    BuildContext context,
    LedgerController ctrl, {
    required bool showTitle,
  }) {
    final c = context.colors;
    return Container(
      height: 58,
      color: c.surface,
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Row(
        children: [
          if (showTitle)
            IconButton(
              tooltip: 'Switch business',
              onPressed: () => QuickVaultSwitcherSheet.show(context),
              icon: Icon(LucideIcons.arrowLeftRight, size: 17, color: c.inkSecondary),
            ),
          Expanded(
            child: Row(
              children: [
                Flexible(
                  child: Text(
                    showTitle
                        ? '${ctrl.profile.businessName} · ${_titleOf(_section, ctrl)}'
                        : _titleOf(_section, ctrl),
                    style: Theme.of(context).textTheme.titleMedium,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 12),
                _buildSaveStatusChip(context, ctrl),
                const SizedBox(width: 12),
              ],
            ),
          ),
          SearchButton(onTap: _find),
          const SizedBox(width: 10),
          StatusTag(
            label: ctrl.accountingMode.label,
            fg: c.inkSecondary,
            bg: c.surfaceSubtle,
          ),
          const SizedBox(width: 8),
          GstModePill(
            enabled: ctrl.gstEnabled,
            onTap: ctrl.canManageSettings
                ? () => switchGst(context, ctrl, on: !ctrl.gstEnabled)
                : null,
          ),
          const SizedBox(width: 8),
          if (ctrl.canCreate && ctrl.shows(AppPart.bills)) OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            ),
            onPressed: () => openBillEditor(context),
            icon: const Icon(LucideIcons.filePlus, size: 15),
            label: const Text('New bill'),
          ),
          const SizedBox(width: 6),
          IconButton(
            tooltip: ctrl.privacyMode ? 'Show Amounts' : 'Privacy Mode (Hide Amounts)',
            onPressed: ctrl.togglePrivacyMode,
            icon: Icon(
              ctrl.privacyMode ? LucideIcons.eyeOff : LucideIcons.eye,
              size: 18,
              color: ctrl.privacyMode ? c.brass : c.inkSecondary,
            ),
          ),
          IconButton(
            tooltip: 'Toggle Light / Dark Theme',
            onPressed: () => ctrl.setThemeMode(
              Theme.of(context).brightness == Brightness.dark
                  ? ThemeMode.light
                  : ThemeMode.dark,
            ),
            icon: Icon(
              Theme.of(context).brightness == Brightness.dark
                  ? LucideIcons.sun
                  : LucideIcons.moon,
              size: 18,
              color: c.inkSecondary,
            ),
          ),
        ],
      ),
    );
  }
}

/// Looks like a search box and opens the search.
class SearchButton extends StatelessWidget {
  final VoidCallback onTap;
  const SearchButton({super.key, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    if (MediaQuery.sizeOf(context).width < 1080) {
      return IconButton(tooltip: 'Search', onPressed: onTap, icon: Icon(LucideIcons.search, size: 18, color: c.inkSecondary));
    }
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      child: Container(
        height: 36,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(border: Border.all(color: c.border), borderRadius: BorderRadius.circular(10), color: c.surfaceSubtle),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(LucideIcons.search, size: 15, color: c.inkMuted),
            const SizedBox(width: 8),
            Text('Search', style: TextStyle(fontSize: 13, color: c.inkSecondary)),
            const SizedBox(width: 18),
            KeyCap(ShortcutsSheet.find.label(Theme.of(context).platform)),
          ],
        ),
      ),
    );
  }
}
